import Foundation
import CoreGraphics

/// A frame cache that, when full, drops the half used longest ago (so frames in use are never re-rendered).
struct FrameCache {
    let limit: Int
    private var items: [Int: (frame: Frame?, used: Int)] = [:]
    private var clock = 0

    init(limit: Int) { self.limit = limit }

    mutating func get(_ key: Int, _ make: () -> Frame?) -> Frame? {
        clock += 1
        if let e = items[key] { items[key] = (e.frame, clock); return e.frame }
        if items.count >= limit {
            let cut = items.values.map(\.used).sorted()[items.count / 2]
            items = items.filter { $0.value.used >= cut }
        }
        let f = make()
        items[key] = (f, clock)
        return f
    }

    mutating func removeAll() { items.removeAll() }
}

/// Rows of a single-cat sprite sheet.
enum Anim {
    static let idle = 0, walk = 1, run = 2, sitDown = 3, sleep = 4, jump = 5, play = 6, stretch = 7,
               turn = 8, climb = 9, scratch = 10, eat = 11
}

/// Scales sheet cells crisply: pixel art is enlarged with hard pixels first, then smoothed to the exact size.
enum Scaler {
    /// Sheets are read (and their colours compared) in sRGB.
    static let colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// Frames and the cat windows' pictures are made in the display's colour space, so nothing has to be
    /// converted every time a picture goes on screen (set by the app; sRGB until then).
    static var displaySpace: CGColorSpace = colorSpace

    /// A transparent premultiplied bitmap in the display's colour space (rows top to bottom in memory).
    static func context(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: max(1, w), height: max(1, h), bitsPerComponent: 8, bytesPerRow: 0,
                  space: displaySpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    /// Draws a cell of the sheet into a new outW x outH frame, scaled by s, its top edge at dstY (all in output pixels).
    static func render(sheet: CGImage, src: IRect, dstY: Double, s: Double, outW: Int, outH: Int, mirror: Bool) -> Frame? {
        let w = max(1, outW), h = max(1, outH), bpr = w * 4
        guard let buf = NSMutableData(length: bpr * h),
              let ctx = CGContext(data: buf.mutableBytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bpr,
                                  space: displaySpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        if src.w > 0 && src.h > 0,
           let crop = sheet.cropping(to: CGRect(x: src.x, y: src.y, width: src.w, height: src.h)) {
            // edges rounded like the Windows version
            let l = 0.0, t = rnd(dstY), r = rnd(Double(src.w) * s), b = rnd(dstY + Double(src.h) * s)
            if mirror { ctx.translateBy(x: CGFloat(w), y: 0); ctx.scaleBy(x: -1, y: 1) }
            var img = crop
            if s > 1.25 {
                let k = Int(ceil(s))
                if let big = context(src.w * k, src.h * k) {
                    big.interpolationQuality = .none
                    big.draw(crop, in: CGRect(x: 0, y: 0, width: src.w * k, height: src.h * k))
                    if let bi = big.makeImage() { img = bi }
                }
            }
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: l, y: Double(h) - b, width: r - l, height: b - t))
        }
        return Frame(buffer: buf, width: w, height: h, bytesPerRow: bpr)
    }
}

/// A finished, scaled sprite frame: an image for the screen plus its pixels (for clicks on visible pixels only).
/// The image shares the pixel buffer, so a frame costs its memory once.
final class Frame {
    let image: CGImage
    let width: Int, height: Int   // pixels
    private let buffer: NSMutableData
    private let bytesPerRow: Int

    init?(buffer: NSMutableData, width: Int, height: Int, bytesPerRow: Int) {
        guard let provider = CGDataProvider(data: buffer),
              let img = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
                                space: Scaler.displaySpace,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        self.buffer = buffer
        self.image = img
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
    }

    /// Opacity (0-255) of a pixel; 0 outside the frame.
    func alpha(_ x: Int, _ y: Int) -> Int {
        if x < 0 || y < 0 || x >= width || y >= height { return 0 }
        return Int(buffer.bytes.load(fromByteOffset: y * bytesPerRow + x * 4 + 3, as: UInt8.self))
    }
}

/// One cat's frames, read from its sheet: every cat is normalised to the same body height, frames are
/// scaled on demand (and cached), each row is aligned on its own baseline so the feet stay put.
///
/// Sizes are in points; frame bitmaps are made at `pixelScale` pixels per point (2 on Retina screens).
final class Sprites {
    /// Height of the sitting cat (idle frame 0) at unit scale.
    static let targetHeight = 138.0
    /// Nominal cat size at unit scale (used for speeds, distances and physics).
    static let nominalW = 176.0, nominalH = 160.0
    static let padSrc = 2

    let d: SheetData
    private var cache = FrameCache(limit: 160)   // (Retina frames are 4x the size of the Windows ones)
    private let srcH: Int

    let norm: Double
    /// Does the turn-around row start facing right (and end facing left)?
    private(set) var turnStartsRight = true

    private(set) var scale = 1.0     // source pixels -> points
    private(set) var w = 16          // nominal size, points
    private(set) var h = 16
    private(set) var frameW = 8      // frame size, points
    private(set) var frameH = 8
    private(set) var pixelScale = 2

    init(_ data: SheetData, unit: Double, pixelScale: Int) {
        d = data
        norm = Sprites.targetHeight / Double(max(8, d.bbox[Anim.idle][0].height))
        srcH = d.maxRowHeight + Sprites.padSrc * 2
        if has(Anim.turn) && has(Anim.walk) {
            let turn = d.silhouette(d.frameRect(Anim.turn, 0), false)
            let wr = d.frameRect(Anim.walk, 0)
            turnStartsRight = SheetData.similarity(turn, d.silhouette(wr, false)) >= SheetData.similarity(turn, d.silhouette(wr, true))
        }
        build(unit: unit, pixelScale: pixelScale)
    }

    func build(unit: Double, pixelScale ps: Int) {
        cache.removeAll()
        pixelScale = max(1, ps)
        scale = norm * unit
        w = max(16, ri(Sprites.nominalW * unit))
        h = max(16, ri(Sprites.nominalH * unit))
        frameW = max(8, ri(d.cellW * scale))
        frameH = max(8, ri(Double(srcH) * scale))
    }

    func has(_ row: Int) -> Bool { d.has(row, 0) }
    func frames(_ row: Int) -> Int { row >= 0 && row < d.rows ? d.frames[row] : 0 }

    private func fix(_ row: inout Int, _ col: inout Int) {
        if !has(row) { row = Anim.idle; col = 0 }
        if col >= d.frames[row] { col = d.frames[row] - 1 }
        if col < 0 { col = 0 }
    }

    /// Scaled frame (facing left = mirrored). Cached. Its size is frameW x frameH points.
    func get(_ row: Int, _ col: Int, _ faceLeft: Bool) -> Frame? {
        var row = row, col = col
        fix(&row, &col)
        let key = ((row * d.cols) + col) * 2 + (faceLeft ? 1 : 0)
        return cache.get(key) {
        let src = IRect(x: d.cellX(col), y: d.cellY(row), w: d.cellWi(col), h: d.cellHi(row))
        let oy = Double(srcH - Sprites.padSrc - d.baseline[row])
        let s = scale * Double(pixelScale)
        let b = Scaler.render(sheet: d.image, src: src, dstY: oy * s, s: s,
                              outW: frameW * pixelScale, outH: frameH * pixelScale, mirror: faceLeft)
        return b
        }
    }

    /// Opaque bounds of a frame in points, relative to the frame's top-left.
    func bounds(_ row: Int, _ col: Int, _ faceLeft: Bool) -> IRect {
        var row = row, col = col
        fix(&row, &col)
        let b = d.bbox[row][col]
        let oy = Double(srcH - Sprites.padSrc - d.baseline[row])
        var l = Double(b.left) * scale, r = Double(b.right) * scale
        if faceLeft { let t = Double(frameW) - r; r = Double(frameW) - l; l = t }
        let top = ti((oy + Double(b.top)) * scale), bottom = ti(((oy + Double(b.bottom)) * scale).rounded(.up))
        return IRect.ltrb(ti(l), top, ti(r.rounded(.up)), bottom)
    }

    var padBottomScaled: Int { ri(Double(Sprites.padSrc) * scale) }

    /// A square picture of the sitting cat (for the menu bar icon), size x size pixels.
    func makeIcon(size: Int) -> CGImage? {
        guard let ctx = Scaler.context(size, size), let img = d.image else { return nil }
        let bb = d.frameRect(Anim.idle, 0)
        let side = max(bb.width, bb.height)
        let sx = bb.left + bb.width / 2 - side / 2, sy = bb.top + bb.height / 2 - side / 2
        let k = Double(size) / Double(max(1, side))
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: -Double(sx) * k, y: Double(size) - Double(d.height - sy) * k,
                                 width: Double(d.width) * k, height: Double(d.height) * k))
        return ctx.makeImage()
    }
}

/// Frame sequences for rows of any length (cached, so the same request gives the same array).
enum Seq {
    private static var cache: [String: [Int]] = [:]

    private static func get(_ key: String, _ make: () -> [Int]) -> [Int] {
        if let s = cache[key] { return s }
        var s = make()
        if s.isEmpty { s = [0] }
        cache[key] = s
        return s
    }

    static func all(_ n: Int) -> [Int] { spans(n, 0, 1) }
    static func rev(_ n: Int) -> [Int] { get("rev\(n)") { Array(all(n).reversed()) } }

    static func pingPong(_ n: Int) -> [Int] {
        get("pp\(n)") {
            var l: [Int] = []
            for i in Swift.stride(from: 0, to: n, by: 1) { l.append(i) }
            for i in Swift.stride(from: n - 2, through: 1, by: -1) { l.append(i) }
            return l
        }
    }

    /// Concatenated ranges [a, b) given as fractions of the row (pairs of numbers).
    static func spans(_ n: Int, _ f: Double...) -> [Int] {
        let key = "sp\(n):" + f.map { "\($0)" }.joined(separator: ",")
        return get(key) {
            var l: [Int] = []
            var i = 0
            while i + 1 < f.count {
                let a = max(0, min(n - 1, ri(f[i] * Double(n))))
                let b = max(a + 1, min(n, ri(f[i + 1] * Double(n))))
                for k in a..<b { l.append(k) }
                i += 2
            }
            return l
        }
    }

    /// Frame index at a fraction of the row.
    static func at(_ n: Int, _ f: Double) -> Int { max(0, min(n - 1, ri(f * Double(n)))) }
}
