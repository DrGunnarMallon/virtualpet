import Foundation
import CoreGraphics
import ImageIO

/// Why a sheet couldn't be used (shown to the user).
struct SheetError: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
    static func invalid(_ m: String) -> SheetError { SheetError(message: m) }
    static let unreadable = SheetError(message: "not an image this app can read")
}

struct RGB: CustomStringConvertible {
    var r: Int, g: Int, b: Int
    var description: String { "Color [A=255, R=\(r), G=\(g), B=\(b)]" }
}

/// A sprite sheet read from disk and cleaned up: grid detected automatically, background removed,
/// stray pixels dropped, and per-frame bounds / per-row baselines measured.
/// Works for single-cat sheets (one cat per cell) and pair sheets (two cats per cell).
final class SheetData {
    let path: String
    let width: Int, height: Int
    /// The cleaned sheet (straight alpha), used for drawing.
    private(set) var image: CGImage!
    var rows = 0, cols = 0
    var cellW = 0.0, cellH = 0.0       // source pixels (may be fractional)
    var frames: [Int] = []             // frames in each row (trailing empty cells dropped)
    var bbox: [[IRect]] = []           // opaque bounds per cell, relative to the cell's top-left
    var top: [Int] = [], baseline: [Int] = []  // per row: highest / lowest opaque pixel (+1), relative to the cell top

    /// RGBA, straight (not premultiplied) alpha, rows top to bottom.
    let px: UnsafeMutablePointer<UInt8>
    let stride: Int

    private init(path: String, width: Int, height: Int) {
        self.path = path
        self.width = width
        self.height = height
        stride = width * 4
        px = .allocate(capacity: stride * height)
        px.initialize(repeating: 0, count: stride * height)
    }

    deinit { px.deallocate() }

    func cellX(_ c: Int) -> Int { ri(Double(c) * cellW) }
    func cellY(_ r: Int) -> Int { ri(Double(r) * cellH) }
    func cellWi(_ c: Int) -> Int { cellX(c + 1) - cellX(c) }
    func cellHi(_ r: Int) -> Int { cellY(r + 1) - cellY(r) }
    func has(_ row: Int, _ col: Int = 0) -> Bool { row >= 0 && row < rows && col < frames[row] }

    /// Tallest row content (baseline to top), source pixels.
    var maxRowHeight: Int {
        var m = 1
        for r in 0..<rows { m = max(m, baseline[r] - top[r]) }
        return m
    }

    @inline(__always) func alphaAt(_ x: Int, _ y: Int) -> UInt8 { px[y * stride + x * 4 + 3] }

    // =====================================================================
    static func load(_ path: String, pair: Bool) throws -> SheetData {
        let url = URL(fileURLWithPath: path)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0,
              let raw = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw SheetError.unreadable }
        if raw.width < 64 || raw.height < 64 { throw SheetError.invalid("the image is too small to be a sprite sheet") }
        let s = SheetData(path: path, width: raw.width, height: raw.height)
        guard let ctx = CGContext(data: s.px, width: s.width, height: s.height, bitsPerComponent: 8, bytesPerRow: s.stride,
                                  space: Scaler.colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        else { throw SheetError.unreadable }
        ctx.clear(CGRect(x: 0, y: 0, width: s.width, height: s.height))
        ctx.interpolationQuality = .none
        ctx.draw(raw, in: CGRect(x: 0, y: 0, width: s.width, height: s.height))
        s.unpremultiply()
        s.keyOutBackground()
        try s.detectGrid(pair)
        s.cleanCells(pair)
        try s.measure()
        s.makeImage()
        return s
    }

    private func unpremultiply() {
        let n = width * height
        for p in 0..<n {
            let i = p * 4
            let a = Int(px[i + 3])
            if a == 0 || a == 255 { continue }
            px[i] = UInt8(min(255, (Int(px[i]) * 255 + a / 2) / a))
            px[i + 1] = UInt8(min(255, (Int(px[i + 1]) * 255 + a / 2) / a))
            px[i + 2] = UInt8(min(255, (Int(px[i + 2]) * 255 + a / 2) / a))
        }
    }

    private func makeImage() {
        let data = Data(bytes: px, count: stride * height)
        guard let provider = CGDataProvider(data: data as CFData) else { return }
        image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
                        space: Scaler.colorSpace,
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Sheets without transparency: treat the corner colour as background. Then drop near-invisible noise.
    private func keyOutBackground() {
        let w = width, h = height
        var opaque = 0
        for p in 0..<(w * h) where px[p * 4 + 3] == 255 { opaque += 1 }
        if opaque > w * h * 97 / 100 {
            let r0 = Int(px[0]), g0 = Int(px[1]), b0 = Int(px[2])   // top-left corner colour
            for p in 0..<(w * h) {
                let i = p * 4
                let diff = abs(Int(px[i]) - r0) + abs(Int(px[i + 1]) - g0) + abs(Int(px[i + 2]) - b0)
                if diff < 36 { px[i + 3] = 0 }
            }
        }
        for p in 0..<(w * h) {
            let i = p * 4
            if px[i + 3] < 24 { px[i] = 0; px[i + 1] = 0; px[i + 2] = 0; px[i + 3] = 0 }
        }
    }

    // ---------------------------------------------------------------------
    // Grid detection: the largest number of equal lanes whose boundaries run through empty space.
    // ---------------------------------------------------------------------
    private func detectGrid(_ pair: Bool) throws {
        let w = width, h = height
        var colInk = [Int](repeating: 0, count: w)
        var rowInk = [Int](repeating: 0, count: h)
        for y in 0..<h {
            for x in 0..<w where px[y * stride + x * 4 + 3] > 0 { colInk[x] += 1; rowInk[y] += 1 }
        }
        let rowOptions = SheetData.lanes(rowInk, w)
        let colOptions = SheetData.lanes(colInk, h)
        if rowOptions.isEmpty || colOptions.isEmpty { throw SheetError.invalid("couldn't find a grid of frames") }

        rows = rowOptions[0]
        cellH = Double(h) / Double(rows)
        // pick the column count whose cell shape fits: about square for one cat, wider for two
        let lo = pair ? 1.15 : 0.6, hi = pair ? 2.4 : 1.7
        cols = -1
        for c in colOptions {
            let aspect = Double(w) / Double(c) / cellH
            if aspect >= lo && aspect <= hi { cols = c; break }
        }
        if cols < 0 { cols = colOptions[0] }
        cellW = Double(w) / Double(cols)
    }

    /// Candidate lane counts, largest first, whose boundaries cross (almost) no ink and whose lanes mostly hold something.
    private static func lanes(_ ink: [Int], _ across: Int) -> [Int] {
        var res: [Int] = []
        let len = ink.count
        let tol = max(1, across / 150)
        var n = len / 20
        while n >= 1 {
            defer { n -= 1 }
            let size = Double(len) / Double(n)
            var ok = true
            var k = 1
            while k < n && ok {
                let b = ri(Double(k) * size)
                var m = Int.max
                var x = max(0, b - 1)
                while x <= min(len - 1, b + 1) { m = min(m, ink[x]); x += 1 }
                if m > tol { ok = false }
                k += 1
            }
            if !ok { continue }
            var filled = 0
            for k in 0..<n {
                let a = ri(Double(k) * size), z = ri(Double(k + 1) * size)
                var sum = 0
                for x in Swift.stride(from: a, to: z, by: 1) { sum += ink[x] }
                if sum > across / 50 { filled += 1 }
            }
            if filled * 10 >= n * 6 { res.append(n) }
        }
        return res
    }

    // ---------------------------------------------------------------------
    // Per cell: keep the cat (or two cats), drop specks.
    // ---------------------------------------------------------------------
    private func cleanCells(_ pair: Bool) {
        for r in 0..<rows {
            for c in 0..<cols {
                let x0 = cellX(c), y0 = cellY(r), cw = cellWi(c), ch = cellHi(r)
                if cw <= 0 || ch <= 0 { continue }
                var label = [Int32](repeating: 0, count: cw * ch)
                var sizes = [0]
                var stack: [Int] = []
                for y in 0..<ch {
                    for x in 0..<cw {
                        let li = y * cw + x
                        if label[li] != 0 || alphaAt(x0 + x, y0 + y) == 0 { continue }
                        let id = Int32(sizes.count)
                        var size = 0
                        label[li] = id
                        stack.append(li)
                        while let p = stack.popLast() {
                            size += 1
                            let px0 = p % cw, py0 = p / cw
                            for dy in -1...1 {
                                for dx in -1...1 {
                                    let nx = px0 + dx, ny = py0 + dy
                                    if nx < 0 || ny < 0 || nx >= cw || ny >= ch { continue }
                                    let ni = ny * cw + nx
                                    if label[ni] == 0 && alphaAt(x0 + nx, y0 + ny) > 0 { label[ni] = id; stack.append(ni) }
                                }
                            }
                        }
                        sizes.append(size)
                    }
                }
                let biggest = sizes.max() ?? 0
                let keep = max(12, Int(Double(biggest) * (pair ? 0.06 : 0.02)))
                for y in 0..<ch {
                    for x in 0..<cw {
                        let id = Int(label[y * cw + x])
                        if id != 0 && sizes[id] < keep {
                            let i = (y0 + y) * stride + (x0 + x) * 4
                            px[i] = 0; px[i + 1] = 0; px[i + 2] = 0; px[i + 3] = 0
                        }
                    }
                }
            }
        }
    }

    private func measure() throws {
        bbox = [[IRect]](repeating: [IRect](repeating: .empty, count: cols), count: rows)
        frames = [Int](repeating: 0, count: rows)
        top = [Int](repeating: 0, count: rows)
        baseline = [Int](repeating: 0, count: rows)
        for r in 0..<rows {
            var tp = Int.max, bottom = 0
            for c in 0..<cols {
                let x0 = cellX(c), y0 = cellY(r), cw = cellWi(c), ch = cellHi(r)
                var bx0 = cw, by0 = ch, bx1 = -1, by1 = -1
                for y in 0..<max(0, ch) {
                    for x in 0..<max(0, cw) where alphaAt(x0 + x, y0 + y) > 40 {
                        if x < bx0 { bx0 = x }
                        if x > bx1 { bx1 = x }
                        if y < by0 { by0 = y }
                        if y > by1 { by1 = y }
                    }
                }
                if bx1 < 0 { bbox[r][c] = .empty; continue }
                bbox[r][c] = IRect.ltrb(bx0, by0, bx1 + 1, by1 + 1)
                frames[r] = c + 1
                tp = min(tp, by0)
                bottom = max(bottom, by1 + 1)
            }
            top[r] = tp == Int.max ? 0 : tp
            baseline[r] = max(bottom, top[r] + 1)
        }
        if frames[0] == 0 { throw SheetError.invalid("the first row is empty") }
    }

    // =====================================================================
    // Analysis helpers
    // =====================================================================
    /// Alpha-weighted mean colour of a region (absolute source coordinates).
    func meanColor(_ r: IRect) -> RGB {
        var sr = 0.0, sg = 0.0, sb = 0.0, sa = 0.0
        for y in Swift.stride(from: r.top, to: r.bottom, by: 1) {
            for x in Swift.stride(from: r.left, to: r.right, by: 1) {
                let i = y * stride + x * 4
                let a = Double(px[i + 3]) / 255.0
                sr += Double(px[i]) * a; sg += Double(px[i + 1]) * a; sb += Double(px[i + 2]) * a; sa += a
            }
        }
        if sa < 1 { return RGB(r: 128, g: 128, b: 128) }
        return RGB(r: Int(sr / sa), g: Int(sg / sa), b: Int(sb / sa))
    }

    /// A small, size-normalised silhouette of a region, for comparing poses and facing.
    func silhouette(_ r: IRect, _ mirror: Bool) -> [Float] {
        let n = 24
        var sig = [Float](repeating: 0, count: n * n)
        if r.width <= 0 || r.height <= 0 { return sig }
        for y in r.top..<r.bottom {
            for x in r.left..<r.right {
                if alphaAt(x, y) < 40 { continue }
                var sx = (x - r.left) * n / r.width
                let sy = (y - r.top) * n / r.height
                if mirror { sx = n - 1 - sx }
                sig[sy * n + sx] += 1
            }
        }
        let mx = sig.max() ?? 0
        if mx > 0 { for i in sig.indices { sig[i] /= mx } }
        return sig
    }

    /// Average number of separate pieces in the rows just above the feet: about 1 for a sitting or lying
    /// cat (one solid shape), 2 or more for a standing one (legs with gaps between them).
    func legs(_ r: IRect) -> Double {
        let y0 = r.top + Int(Double(r.height) * 0.72), y1 = r.top + Int(Double(r.height) * 0.94)
        if y1 <= y0 { return 1 }
        var total = 0.0
        for y in y0..<y1 {
            var runs = 0, lastEnd = r.left - 10
            var x = r.left
            while x < r.right {
                if alphaAt(x, y) <= 40 { x += 1; continue }
                let s = x
                while x < r.right && alphaAt(x, y) > 40 { x += 1 }
                if s - lastEnd >= 2 { runs += 1 }   // gaps of a single pixel don't count
                lastEnd = x
            }
            total += Double(runs)
        }
        return total / Double(y1 - y0)
    }

    static func similarity(_ a: [Float], _ b: [Float]) -> Double {
        var mn = 0.0, mx = 0.0
        for i in a.indices { mn += Double(min(a[i], b[i])); mx += Double(max(a[i], b[i])) }
        return mx > 0 ? mn / mx : 0
    }

    /// Absolute source rectangle of a frame's opaque bounds.
    func frameRect(_ row: Int, _ col: Int) -> IRect {
        bbox[row][col].offset(cellX(col), cellY(row))
    }

    /// Splits a two-cat frame into the left and right cat: at the widest empty gap, or the thinnest column
    /// if they touch. Returns absolute source rectangles.
    func splitPair(_ row: Int, _ col: Int) -> (left: IRect, right: IRect) {
        let x0 = cellX(col), y0 = cellY(row), cw = cellWi(col), ch = cellHi(row)
        var ink = [Int](repeating: 0, count: max(1, cw))
        for y in 0..<max(0, ch) {
            for x in 0..<max(0, cw) where alphaAt(x0 + x, y0 + y) > 60 { ink[x] += 1 }
        }
        var a = 0, z = cw - 1
        while a < cw - 1 && ink[a] == 0 { a += 1 }
        while z > 0 && ink[z] == 0 { z -= 1 }
        var split = -1, best = 0
        var x = a
        while x <= z {
            if ink[x] != 0 { x += 1; continue }
            let s = x
            while x <= z && ink[x] == 0 { x += 1 }
            if x - s > best { best = x - s; split = (s + x) / 2 }
        }
        if split < 0 {
            let lo = a + (z - a) * 3 / 10, hi = a + (z - a) * 7 / 10
            var mn = Int.max
            var xx = lo
            while xx <= hi { if ink[xx] < mn { mn = ink[xx]; split = xx }; xx += 1 }
            if split < 0 { split = (a + z) / 2 }
        }
        return (bounds(x0 + a, y0, x0 + split, y0 + ch), bounds(x0 + split, y0, x0 + z + 1, y0 + ch))
    }

    private func bounds(_ l: Int, _ t: Int, _ r: Int, _ b: Int) -> IRect {
        var bx0 = r, by0 = b, bx1 = l - 1, by1 = t - 1
        for y in Swift.stride(from: t, to: b, by: 1) {
            for x in Swift.stride(from: l, to: r, by: 1) where alphaAt(x, y) > 40 {
                if x < bx0 { bx0 = x }
                if x > bx1 { bx1 = x }
                if y < by0 { by0 = y }
                if y > by1 { by1 = y }
            }
        }
        return bx1 < bx0 ? IRect.ltrb(l, t, max(l + 1, r), b) : IRect.ltrb(bx0, by0, bx1 + 1, by1 + 1)
    }
}
