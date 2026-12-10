import Foundation
import ServiceManagement

/// The app's settings, saved as a small text file (the same format as the Windows version's settings.ini)
/// in ~/Library/Application Support/Desktop Cats (inside the app's sandbox container).
final class Settings {
    static let sizeNames = ["Tiny", "Small", "Medium", "Large", "Huge"]
    static let sizeScales = [0.42, 0.55, 0.70, 0.90, 1.15]
    static let activityNames = ["Lazy", "Normal", "Playful", "Hyper"]
    static let activityValues = [0.55, 1.0, 1.5, 2.2]

    var sizeIndex = 2
    var activityIndex = 1
    var chaseMouse = true
    var climbWindows = true
    var showBubbles = true
    var hideInFullscreen = true
    var cats: [String] = []   // names of the cats on screen (empty = pick some)

    /// One cat's mix: how often it picks each activity / interaction, in percent (each adds up to 100).
    final class CatMix {
        var solo: [Double]
        var duo: [Double]
        init(solo: [Double], duo: [Double]) { self.solo = solo; self.duo = duo }
        func clone() -> CatMix { CatMix(solo: solo, duo: duo) }
    }

    /// The mix a cat starts with when it has none of its own yet.
    var newCatMix = CatMix(solo: Mix.soloDefaults, duo: Mix.duoDefaults)
    /// Each cat's own mix, by cat name (lower case).
    var mixes: [String: CatMix] = [:]

    /// A cat's mix (created from newCatMix the first time). The object is live: edit it in place.
    func mixFor(_ cat: String) -> CatMix {
        let k = cat.lowercased()
        if let m = mixes[k] { return m }
        let m = newCatMix.clone()
        mixes[k] = m
        return m
    }

    /// How much more (or less) often than normal a cat picks an activity: 1 at the default mix.
    func soloFactor(_ cat: String, _ act: Int) -> Double {
        let def = Mix.soloDefaults[act]
        return def > 0 ? mixFor(cat).solo[act] / def : 0
    }

    var scale: Double { Settings.sizeScales[clampv(sizeIndex, 0, Settings.sizeScales.count - 1)] }
    var activity: Double { Settings.activityValues[clampv(activityIndex, 0, Settings.activityValues.count - 1)] }

    // =====================================================================
    // File
    // =====================================================================
    static var dir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Desktop Cats", isDirectory: true)
    }
    static var filePath: URL { dir.appendingPathComponent("settings.ini") }

    static func load() -> Settings {
        let s = Settings()
        guard let text = try? String(contentsOf: filePath, encoding: .utf8) else { return s }
        var d: [String: String] = [:]
        for line in text.components(separatedBy: .newlines) {
            guard let eq = line.firstIndex(of: "="), eq != line.startIndex else { continue }
            let k = line[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            let v = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            d[k] = v
        }
        s.sizeIndex = int(d, "size", s.sizeIndex)
        s.activityIndex = int(d, "activity", s.activityIndex)
        s.chaseMouse = bool(d, "chasemouse", s.chaseMouse)
        s.climbWindows = bool(d, "climbwindows", s.climbWindows)
        s.showBubbles = bool(d, "showbubbles", s.showBubbles)
        s.hideInFullscreen = bool(d, "hideinfullscreen", s.hideInFullscreen)
        if let cats = d["cats"] {
            let list = cats.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if !list.isEmpty { s.cats = list }
        }
        // "mix.walk=…" is the mix new cats start with; "mix[maple].walk=…" is Maple's own
        s.newCatMix = CatMix(solo: readMix(d, "mix.", Mix.solo, nil), duo: readMix(d, "duo.", Mix.duo, nil))
        for key in d.keys.sorted() {
            guard key.hasPrefix("mix[") || key.hasPrefix("duo[") else { continue }
            guard let close = key.range(of: "].") else { continue }
            let cat = String(key[key.index(key.startIndex, offsetBy: 4)..<close.lowerBound])
            if cat.isEmpty || s.mixes[cat] != nil { continue }
            s.mixes[cat] = CatMix(solo: readMix(d, "mix[" + cat + "].", Mix.solo, s.newCatMix.solo),
                                  duo: readMix(d, "duo[" + cat + "].", Mix.duo, s.newCatMix.duo))
        }
        s.sizeIndex = clampv(s.sizeIndex, 0, sizeScales.count - 1)
        s.activityIndex = clampv(s.activityIndex, 0, activityValues.count - 1)
        return s
    }

    func save() {
        var lines = [
            "size=\(sizeIndex)",
            "activity=\(activityIndex)",
            "chaseMouse=" + Settings.b(chaseMouse),
            "climbWindows=" + Settings.b(climbWindows),
            "showBubbles=" + Settings.b(showBubbles),
            "hideInFullscreen=" + Settings.b(hideInFullscreen),
            "cats=" + cats.joined(separator: ","),
        ]
        Settings.writeMix(&lines, "", newCatMix)
        for k in mixes.keys.sorted() { Settings.writeMix(&lines, "[" + k + "]", mixes[k]!) }
        do {
            try FileManager.default.createDirectory(at: Settings.dir, withIntermediateDirectories: true)
            try (lines.joined(separator: "\n") + "\n").write(to: Settings.filePath, atomically: true, encoding: .utf8)
        } catch {
            NSLog("Desktop Cats: couldn't save settings: \(error)")
        }
    }

    private static func b(_ v: Bool) -> String { v ? "True" : "False" }

    private static func int(_ d: [String: String], _ k: String, _ def: Int) -> Int {
        if let v = d[k], let r = Int(v) { return r }
        return def
    }

    private static func bool(_ d: [String: String], _ k: String, _ def: Bool) -> Bool {
        switch d[k]?.lowercased() {
        case "true": return true
        case "false": return false
        default: return def
        }
    }

    /// "0.###"
    static func fmt(_ v: Double) -> String {
        var s = String(format: "%.3f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    private static func writeMix(_ lines: inout [String], _ cat: String, _ m: CatMix) {
        for (i, it) in Mix.solo.enumerated() { lines.append("mix" + cat + "." + it.key + "=" + fmt(m.solo[i])) }
        for (i, it) in Mix.duo.enumerated() { lines.append("duo" + cat + "." + it.key + "=" + fmt(m.duo[i])) }
    }

    /// Reads a mix (missing entries get their fallback value), scaled to add up to 100.
    private static func readMix(_ d: [String: String], _ prefix: String, _ items: [Mix.Item], _ fallback: [Double]?) -> [Double] {
        var m = fallback ?? Mix.defaults(items)
        for (i, it) in items.enumerated() {
            if let v = d[prefix + it.key], let r = Double(v), r.isFinite { m[i] = max(0, min(100, r)) }
        }
        return Mix.normalize(&m) ? m : Mix.defaults(items)
    }

    // =====================================================================
    // Open at login (a login item registered with macOS; off unless the user turns it on)
    // =====================================================================
    static var startAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Desktop Cats: couldn't change the login item: \(error)")
            }
        }
    }
}
