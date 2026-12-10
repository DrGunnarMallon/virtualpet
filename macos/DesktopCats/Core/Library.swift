import Foundation
import CoreGraphics

/// A cat found in the cats folder: its name (from the file name), its sheet and a bit of personality.
final class CatKind {
    let key: String, name: String, path: String
    let sheet: SheetData
    let color: RGB           // average colour of the sitting cat, to recognise it in two-cat sheets
    let norm: Double         // the sheet's normalising scale (see Sprites.norm)
    /// Multiplies the energy-level setting: above 1 is more playful, below 1 is lazier.
    let pep: Double
    let stamp: String

    init(name: String, path: String, sheet: SheetData, stamp: String) {
        self.key = name.lowercased()
        self.name = name
        self.path = path
        self.sheet = sheet
        self.stamp = stamp
        color = sheet.meanColor(sheet.frameRect(Anim.idle, 0))
        norm = Sprites.targetHeight / Double(max(8, sheet.bbox[Anim.idle][0].height))
        // a stable personality from the name: 0.85 (lazy) .. 1.2 (playful); the same as on Windows
        var h: UInt32 = 2166136261
        for ch in key.utf16 { h ^= UInt32(ch); h = h &* 16777619 }
        pep = 0.85 + Double(h % 1000) / 1000.0 * 0.35
    }

    /// Height of a pose's first frame after normalising (unit scale).
    func poseHeight(_ row: Int) -> Double { Double(sheet.bbox[row][0].height) * norm }
}

enum DuoType: Int, CaseIterable, CustomStringConvertible {
    case chase, play, fight, greet, groom, stare
    var description: String { ["Chase", "Play", "Fight", "Greet", "Groom", "Stare"][rawValue] }
}

/// One row of a two-cat sheet, analysed: who is where, poses, timing.
final class DuoClip {
    let pair: PairSheet   // the cycle is broken by PairSheet.dispose()
    let row: Int, n: Int
    let type: DuoType
    /// Keys of the cats drawn on the left and right (unmirrored).
    let leftKey: String, rightKey: String
    /// Poses of the left / right cat at the start and end of the clip (unmirrored).
    var startL = Posture.standing, startR = Posture.standing, endL = Posture.standing, endR = Posture.standing
    var seq: [Int] = [0]
    var fps = 8.0
    /// Chase only: direction of travel when unmirrored (-1 left, +1 right).
    var dir = 0

    init(pair: PairSheet, row: Int, n: Int, type: DuoType, leftKey: String, rightKey: String) {
        self.pair = pair; self.row = row; self.n = n; self.type = type; self.leftKey = leftKey; self.rightKey = rightKey
    }
}

/// A two-cat interaction sheet ("Maple + Snow.png"). Rows are, in order: chase, chase, play, fight, greet,
/// groom, groom, stare. Which cat is on which side, their poses and the chase direction are worked out from
/// the pixels, so any frame count works.
final class PairSheet {
    static let rowTypes: [DuoType] = [.chase, .chase, .play, .fight, .greet, .groom, .groom, .stare]
    static let padSrc = 2

    let path: String, stamp: String
    var keyA = "", keyB = ""
    let d: SheetData
    private(set) var clips: [DuoClip] = []
    private var leftC: [[Double]] = [], rightC: [[Double]] = []   // cat centres relative to the cell centre, source pixels
    private var norm = 1.0
    private var srcH = 1
    private var cache = FrameCache(limit: 64)

    private(set) var scale = 1.0
    private(set) var w = 8, h = 8          // points
    private(set) var pixelScale = 2
    var padBottomScaled: Int { ri(Double(PairSheet.padSrc) * scale) }

    init(path: String, stamp: String, d: SheetData) { self.path = path; self.stamp = stamp; self.d = d }

    func analyze(_ a: CatKind, _ b: CatKind) {
        clips.removeAll()
        cache.removeAll()
        let rows = min(d.rows, PairSheet.rowTypes.count)
        leftC = [[Double]](repeating: [Double](repeating: 0, count: d.cols), count: d.rows)
        rightC = leftC
        srcH = d.maxRowHeight + PairSheet.padSrc * 2
        var normSamples: [Double] = []

        for r in 0..<d.rows {
            for c in 0..<d.frames[r] {
                let (l, rr) = d.splitPair(r, c)
                let mid = Double(d.cellX(c)) + Double(d.cellWi(c)) / 2
                leftC[r][c] = Double(l.left) + Double(l.width) / 2 - mid
                rightC[r][c] = Double(rr.left) + Double(rr.width) / 2 - mid
            }
        }

        for r in 0..<rows {
            let n = d.frames[r]
            if n < 2 { continue }
            let type = PairSheet.rowTypes[r]
            let (l0, r0) = d.splitPair(r, 0)
            let (lm, rm) = d.splitPair(r, n / 2)
            let (le, re) = d.splitPair(r, n - 1)

            // who is on the left: compare colours with each cat's own sheet
            let cl = avg(d.meanColor(l0), d.meanColor(lm)), cr = avg(d.meanColor(r0), d.meanColor(rm))
            let aLeft = dist(cl, a.color) + dist(cr, b.color) <= dist(cl, b.color) + dist(cr, a.color)
            let L = aLeft ? a : b, R = aLeft ? b : a

            let clip = DuoClip(pair: self, row: r, n: n, type: type, leftKey: L.key, rightKey: R.key)
            if type == .chase {
                clip.startL = .standing; clip.startR = .standing; clip.endL = .standing; clip.endR = .standing
                let right = facingScore(lm, L, false) + facingScore(rm, R, false)
                let left = facingScore(lm, L, true) + facingScore(rm, R, true)
                clip.dir = right >= left ? 1 : -1
            } else {
                clip.startL = classify(l0); clip.startR = classify(r0)
                clip.endL = endPose(l0, le, clip.startL); clip.endR = endPose(r0, re, clip.startR)
            }
            PairSheet.timing(clip)
            clips.append(clip)

            if type == .stare || type == .greet {
                normSamples.append(PairSheet.target(L, clip.startL) / Double(max(8, l0.height)))
                normSamples.append(PairSheet.target(R, clip.startR) / Double(max(8, r0.height)))
            }
        }
        if normSamples.isEmpty {
            let (l, _) = d.splitPair(0, 0)
            normSamples.append(a.poseHeight(Anim.walk) / Double(max(8, l.height)))
        }
        norm = normSamples.reduce(0, +) / Double(normSamples.count)
    }

    private static func target(_ k: CatKind, _ p: Posture) -> Double {
        k.poseHeight(poseFrame(p).row)
    }

    /// The single sprite that matches a pose.
    static func poseFrame(_ p: Posture) -> (row: Int, col: Int) {
        switch p {
        case .sitting: return (Anim.idle, 0)
        case .lying: return (Anim.sleep, 0)
        default: return (Anim.walk, 0)
        }
    }

    /// Standing if legs show, otherwise lying (long and low) or sitting.
    private func classify(_ blob: IRect) -> Posture {
        if d.legs(blob) >= 1.35 { return .standing }
        return Double(blob.width) >= Double(blob.height) * 1.25 ? .lying : .sitting
    }

    /// The pose at the end of a clip; the same as at the start unless the outline clearly changed.
    private func endPose(_ start: IRect, _ end: IRect, _ startPose: Posture) -> Posture {
        let p = classify(end)
        let a0 = Double(start.width) / Double(max(1, start.height)), a1 = Double(end.width) / Double(max(1, end.height))
        return p != startPose && abs(log(a1 / a0)) < 0.25 ? startPose : p
    }

    /// How much a running cat in this sheet looks like the cat's own run frames, as drawn or mirrored.
    private func facingScore(_ blob: IRect, _ k: CatKind, _ mirrored: Bool) -> Double {
        let sig = d.silhouette(blob, false)
        let row = k.sheet.has(Anim.run) ? Anim.run : Anim.walk
        var best = 0.0
        for c in 0..<k.sheet.frames[row] {
            best = max(best, SheetData.similarity(sig, k.sheet.silhouette(k.sheet.frameRect(row, c), mirrored)))
        }
        return best
    }

    /// Frame order and speed for each kind of clip, for any number of frames.
    private static func timing(_ c: DuoClip) {
        let n = c.n
        let k = Double(n) / 8.0
        switch c.type {
        case .chase: c.seq = Seq.all(n); c.fps = 11 * k
        case .play: c.seq = Seq.spans(n, 0, 0.25, 0.25, 0.75, 0.25, 0.75, 0.75, 1); c.fps = 6 * k
        case .fight: c.seq = Seq.spans(n, 0, 0.625, 0.375, 0.625, 0.625, 1); c.fps = 7 * k
        case .greet: c.seq = Seq.spans(n, 0, 0.56, 0.5, 0.56, 0.5, 0.56, 0.44, 1); c.fps = 5 * k
        case .groom: c.seq = Seq.spans(n, 0, 0.75, 0.25, 0.75, 0.25, 0.75, 0.75, 1); c.fps = 5 * k
        case .stare: c.seq = Seq.spans(n, 0, 1, 0, 1); c.fps = 2.5 * k
        }
    }

    private func avg(_ a: RGB, _ b: RGB) -> RGB { RGB(r: (a.r + b.r) / 2, g: (a.g + b.g) / 2, b: (a.b + b.b) / 2) }
    private func dist(_ a: RGB, _ b: RGB) -> Double {
        let dr = Double(a.r - b.r), dg = Double(a.g - b.g), db = Double(a.b - b.b)
        return (dr * dr + dg * dg + db * db).squareRoot()
    }

    // ---------------------------------------------------------------------
    func build(unit: Double, pixelScale ps: Int) {
        cache.removeAll()
        pixelScale = max(1, ps)
        scale = norm * unit
        w = max(8, ri(d.cellW * scale))
        h = max(8, ri(Double(srcH) * scale))
    }

    /// Scaled frame (w x h points), optionally mirrored. Cached.
    func frame(_ row: Int, _ col: Int, _ mirror: Bool) -> Frame? {
        let col = max(0, min(d.frames[row] - 1, col))
        let key = ((row * d.cols) + col) * 2 + (mirror ? 1 : 0)
        return cache.get(key) {
        let src = IRect(x: d.cellX(col), y: d.cellY(row), w: d.cellWi(col), h: d.cellHi(row))
        let oy = Double(srcH - PairSheet.padSrc - d.baseline[row])
        let s = scale * Double(pixelScale)
        let b = Scaler.render(sheet: d.image, src: src, dstY: oy * s, s: s, outW: w * pixelScale, outH: h * pixelScale, mirror: mirror)
        return b
        }
    }

    /// Scaled horizontal offsets of the left and right cat from the pair's anchor (as displayed).
    func centers(_ row: Int, _ col: Int, _ mirror: Bool) -> (left: Double, right: Double) {
        let col = max(0, min(d.frames[row] - 1, col))
        let l = leftC[row][col] * scale, r = rightC[row][col] * scale
        return mirror ? (-r, -l) : (l, r)
    }

    /// Lets go of the clips and frames (breaks the clip <-> sheet reference).
    func dispose() {
        clips.removeAll()
        cache.removeAll()
    }
}

/// The cats folder: every image in it is a cat (named after the file), and "A + B.png" files are
/// interaction sheets for cats A and B. Reloads when files change.
final class CatLibrary {
    static var current: CatLibrary?
    static let extensions: Set<String> = ["png", "gif", "bmp", "jpg", "jpeg", "tif", "tiff"]

    let folder: String
    private(set) var kinds: [CatKind] = []
    private(set) var pairs: [PairSheet] = []
    /// Files that couldn't be used, with the reason.
    private(set) var problems: [String] = []
    private var retired: [PairSheet] = []

    init(folder: String) { self.folder = folder }

    func byKey(_ key: String) -> CatKind? {
        let k = key.lowercased()
        return kinds.first { $0.key == k }
    }

    static func isSheet(_ path: String) -> Bool {
        extensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// All two-cat clips available for these two cats.
    func clipsFor(_ a: CatKind?, _ b: CatKind?) -> [DuoClip] {
        guard let a = a, let b = b, a !== b else { return [] }
        var list: [DuoClip] = []
        for p in pairs where (p.keyA == a.key && p.keyB == b.key) || (p.keyA == b.key && p.keyB == a.key) {
            list.append(contentsOf: p.clips)
        }
        return list
    }

    var maxDuoW: Int { pairs.map { $0.w }.max() ?? 0 }
    var maxDuoH: Int { pairs.map { $0.h }.max() ?? 0 }

    func build(unit: Double, pixelScale: Int) { for p in pairs { p.build(unit: unit, pixelScale: pixelScale) } }

    // =====================================================================
    // Folder
    // =====================================================================
    /// ~/Library/Application Support/Desktop Cats/Cats (inside the app's sandbox container).
    static func chooseFolder() -> String {
        Settings.dir.appendingPathComponent("Cats", isDirectory: true).path
    }

    /// The built-in cats that ship inside the app.
    static var defaultsFolder: URL? { Bundle.main.resourceURL?.appendingPathComponent("defaults", isDirectory: true) }

    private func sheetFiles() throws -> [String] {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder)
        return names.filter { !$0.hasPrefix(".") }
            .map { (folder as NSString).appendingPathComponent($0) }
            .filter { CatLibrary.isSheet($0) && !CatLibrary.isDirectory($0) }
            .sorted { $0.uppercased() < $1.uppercased() }
    }

    private static func isDirectory(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }

    /// Puts the built-in cats into the folder if it has no cats at all (first run).
    func ensureDefaults() {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        guard let src = CatLibrary.defaultsFolder,
              let names = try? fm.contentsOfDirectory(atPath: src.path) else { return }
        let anyCat = ((try? sheetFiles()) ?? []).contains { !($0 as NSString).lastPathComponent.contains("+") }
        for name in names where !name.hasPrefix(".") {
            let target = (folder as NSString).appendingPathComponent(name)
            let isReadme = name.lowercased().hasSuffix(".txt")
            if fm.fileExists(atPath: target) || (anyCat && !isReadme) { continue }
            try? fm.copyItem(atPath: src.appendingPathComponent(name).path, toPath: target)
        }
    }

    // =====================================================================
    // Loading
    // =====================================================================
    static func stampOf(_ f: String) -> String {
        let a = try? FileManager.default.attributesOfItem(atPath: f)
        let t = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let n = (a?[.size] as? NSNumber)?.int64Value ?? 0
        return "\(t):\(n)"
    }

    /// A fingerprint of every sheet in the folder (names, dates, sizes), to notice changes.
    func folderSignature() -> String {
        ((try? sheetFiles()) ?? []).map { $0 + "|" + CatLibrary.stampOf($0) }.joined(separator: "\n")
    }

    /// (Re)reads the folder. Unchanged files are kept as they are. Returns false (and changes nothing)
    /// if no usable cat is left.
    @discardableResult
    func scan() -> Bool {
        var problems: [String] = []
        let files: [String]
        do { files = try sheetFiles() } catch {
            self.problems = ["Can't read the cats folder: \(error.localizedDescription)"]
            return false
        }
        func fileName(_ f: String) -> String { (f as NSString).lastPathComponent }
        func baseName(_ f: String) -> String { (fileName(f) as NSString).deletingPathExtension }

        // single cats
        var kinds: [CatKind] = []
        for f in files {
            let name = baseName(f).trimmingCharacters(in: .whitespaces)
            if name.contains("+") || name.isEmpty { continue }
            let key = name.lowercased()
            if kinds.contains(where: { $0.key == key }) {
                problems.append(fileName(f) + ": there is already a cat called " + name)
                continue
            }
            let stamp = CatLibrary.stampOf(f)
            if let old = self.kinds.first(where: { $0.path == f && $0.stamp == stamp }) { kinds.append(old); continue }
            do { kinds.append(try CatLibrary.loadCat(f, name, stamp)) }
            catch { problems.append(fileName(f) + ": " + CatLibrary.reason(error)) }
        }
        if kinds.isEmpty { self.problems = problems; return false }

        // interaction sheets
        var pairs: [PairSheet] = []
        for f in files {
            let name = baseName(f)
            guard let plus = name.firstIndex(of: "+") else { continue }
            let a = CatLibrary.match(kinds, String(name[..<plus]), false)
            let b = CatLibrary.match(kinds, String(name[name.index(after: plus)...]), true)
            guard let a = a, let b = b, a !== b else {
                problems.append(fileName(f) + ": no cats with these names (interaction sheets are named \"Name + Name\")")
                continue
            }
            do {
                let stamp = CatLibrary.stampOf(f)
                var p = self.pairs.first(where: { $0.path == f && $0.stamp == stamp })
                if p == nil {
                    let d = try SheetData.load(f, pair: true)
                    if d.rows < 2 { throw SheetError.invalid("expected 8 rows of two-cat animations") }
                    p = PairSheet(path: f, stamp: stamp, d: d)
                }
                p!.keyA = a.key; p!.keyB = b.key
                p!.analyze(a, b)
                pairs.append(p!)
            } catch { problems.append(fileName(f) + ": " + CatLibrary.reason(error)) }
        }

        for p in self.pairs where !pairs.contains(where: { $0 === p }) { retired.append(p) }
        self.kinds = kinds
        self.pairs = pairs
        self.problems = problems
        return true
    }

    private static func reason(_ e: Error) -> String {
        if let s = e as? SheetError { return s.message }
        return "the file is in use or unreadable (\(e.localizedDescription))"
    }

    private static func loadCat(_ path: String, _ name: String, _ stamp: String) throws -> CatKind {
        let d = try SheetData.load(path, pair: false)
        if d.rows < 2 || d.frames[0] == 0 || d.frames[1] == 0 {
            throw SheetError.invalid("needs at least an idle row and a walking row")
        }
        return CatKind(name: name, path: path, sheet: d, stamp: stamp)
    }

    /// The cat a part of a pair-sheet name refers to; the second part may carry a suffix ("Snow 2", "Snow (fights)").
    private static func match(_ kinds: [CatKind], _ part: String, _ allowSuffix: Bool) -> CatKind? {
        let p = part.trimmingCharacters(in: .whitespaces).lowercased()
        if let exact = kinds.first(where: { $0.key == p }) { return exact }
        if !allowSuffix { return nil }
        let pc = Array(p)
        return kinds.filter { k in
            let kc = Array(k.key)
            guard p.hasPrefix(k.key) && pc.count > kc.count else { return false }
            let ch = pc[kc.count]
            return !(ch.isLetter || ch.isNumber)
        }.max { $0.key.count < $1.key.count }
    }

    /// What was found in the folder and how each sheet was read (developer aid: --report).
    func report() -> String {
        func f1(_ v: Double) -> String { String(format: "%.1f", v) }
        func f2(_ v: Double) -> String { String(format: "%.2f", v) }
        var s = "Folder: \(folder)\n"
        for k in kinds {
            let d = k.sheet
            s += "Cat \(k.name): \(d.cols)x\(d.rows) grid, cell \(f1(d.cellW))x\(f1(d.cellH)), frames/row [\(d.frames.map(String.init).joined(separator: ","))], norm \(f2(k.norm)), pep \(f2(k.pep)), colour \(k.color)\n"
        }
        for p in pairs {
            let d = p.d
            s += "Pair \((p.path as NSString).lastPathComponent): \(d.cols)x\(d.rows) grid, cell \(f1(d.cellW))x\(f1(d.cellH)), frames/row [\(d.frames.map(String.init).joined(separator: ","))]\n"
            for c in p.clips {
                s += "   row \(c.row) \(c.type.description.padding(toLength: 5, withPad: " ", startingAt: 0)) left=\(c.leftKey.padding(toLength: 6, withPad: " ", startingAt: 0)) right=\(c.rightKey.padding(toLength: 6, withPad: " ", startingAt: 0)) start \(c.startL)/\(c.startR) end \(c.endL)/\(c.endR) dir \(c.dir) fps \(f1(c.fps)) seq \(c.seq.count)\n"
            }
        }
        for pr in problems { s += "Problem: \(pr)\n" }
        return s
    }

    func disposeRetired() {
        for p in retired { p.dispose() }
        retired.removeAll()
    }
}
