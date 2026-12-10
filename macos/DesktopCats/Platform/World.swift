import AppKit
import CoreGraphics

/// A window number from the window server (0 = none).
typealias WinID = UInt32

/// A horizontal surface the cat can stand on: the top edge of a window.
struct Ledge {
    var win: WinID = 0
    var left = 0, right = 0, top = 0
    var rawLeft = 0    // un-clamped window left, used to follow window moves
    var rawRight = 0, bottom = 0
}

/// The edge between the screen a cat is on and a neighbouring screen whose floor is higher.
struct MonitorEdge {
    var x = 0.0            // the edge
    var wallOnRight = false // the higher screen is to the right of the climbing cat
    var topY = 0.0         // the higher floor
    var landX = 0.0        // where the cat ends up on it
    var area = IRect.empty // the higher screen's working area
}

/// A stretch of floor: the top of the Dock, or the bottom of the screen (beside the Dock, or everywhere
/// when the Dock is hidden or at the side).
struct Floor: Equatable {
    var left = 0, right = 0
    var y = 0
    var dock = false       // the top of the Dock
    var screen = 0         // index into World.screens
}

/// Something upright the cat can scratch: a screen edge or a window's side.
struct Wall {
    var x = 0
    var onRight = false    // the wall is to the right of the cat
    var win: WinID = 0     // zero for screen edges
}

/// One on-screen window, as the window server describes it (no titles or contents are read).
struct WinInfo {
    let id: WinID
    let pid: pid_t
    let layer: Int
    let bounds: IRect
    let alpha: Double
    let owner: String
}

/// Knows about screens, the floor (the top of the Dock, or the bottom of the screen) and window ledges.
///
/// All coordinates are global points with the origin at the top-left of the main display and y growing
/// downwards: the same space the window server uses for window bounds.
enum World {
    static let ownPID = ProcessInfo.processInfo.processIdentifier

    /// Window owners that are part of the system rather than apps.
    static let shellOwners: Set<String> = [
        "Dock", "Window Server", "WindowManager", "Control Center", "ControlCenter", "Notification Center",
        "NotificationCenter", "SystemUIServer", "Spotlight", "screencaptureui", "TextInputMenuAgent",
        "Wallpaper", "loginwindow", "AXVisualSupportAgent", "universalAccessAuthWarn",
    ]

    static var now: Double { ProcessInfo.processInfo.systemUptime }

    // =====================================================================
    // Screens
    // =====================================================================
    struct ScreenInfo {
        let bounds: IRect   // whole screen
        let area: IRect     // without the menu bar and the Dock
    }

    private static var screenCache: [ScreenInfo] = []
    private static var screenT = -1.0

    static var screens: [ScreenInfo] {
        let t = now
        if screenCache.isEmpty || t - screenT > 0.5 {
            screenCache = NSScreen.screens.map { ScreenInfo(bounds: toTopLeft($0.frame), area: toTopLeft($0.visibleFrame)) }
            screenT = t
        }
        return screenCache
    }

    static func invalidateScreens() { screenT = -1 }

    /// Height of the main display (AppKit puts the origin at its bottom-left).
    static var primaryHeight: Double { Double(NSScreen.screens.first?.frame.maxY ?? 0) }

    static func toTopLeft(_ r: NSRect) -> IRect {
        let ph = primaryHeight
        return IRect.ltrb(Int(r.minX.rounded()), Int((ph - r.maxY).rounded()), Int(r.maxX.rounded()), Int((ph - r.minY).rounded()))
    }

    /// The mouse position (global, top-left origin).
    static var cursor: DPoint {
        let p = NSEvent.mouseLocation
        return DPoint(x: Double(p.x), y: primaryHeight - Double(p.y))
    }

    /// Working area (screen minus menu bar and Dock) of the screen containing the point, or nil.
    static func areaAt(_ x: Double, _ y: Double) -> IRect? {
        let px = ti(x.rounded(.down)), py = ti(y.rounded(.down))
        for s in screens where s.bounds.contains(px, py) { return s.area }
        return nil
    }

    private static func screenNear(_ x: Double, _ y: Double) -> ScreenInfo? {
        let list = screens
        let px = ti(x), py = ti(y)
        if let s = list.first(where: { $0.bounds.contains(px, py) }) { return s }
        var best: ScreenInfo?
        var bestD = Double.infinity
        for s in list {
            let dx = Double(max(s.bounds.left - px, 0, px - (s.bounds.right - 1)))
            let dy = Double(max(s.bounds.top - py, 0, py - (s.bounds.bottom - 1)))
            let d = dx * dx + dy * dy
            if d < bestD { bestD = d; best = s }
        }
        return best
    }

    /// Working area of the screen nearest to the point.
    static func nearestArea(_ x: Double, _ y: Double) -> IRect {
        screenNear(x, y)?.area ?? IRect(x: 0, y: 0, w: 1440, h: 900)
    }

    static var primaryArea: IRect { screens.first?.area ?? IRect(x: 0, y: 0, w: 1440, h: 900) }

    // =====================================================================
    // Floors and the Dock
    // =====================================================================
    /// The floors of a screen, left to right. With the Dock along the bottom: the screen's bottom edge
    /// left of the Dock, the top of the Dock, the bottom edge right of it.
    static func floors(_ index: Int) -> [Floor] {
        let list = screens
        guard index >= 0 && index < list.count else { return [] }
        let s = list[index], a = s.area
        if let d = dockBar, s.bounds.contains(d.left + d.width / 2, d.top) {
            let dl = max(a.left, d.left), dr = min(a.right, d.right)
            var f: [Floor] = []
            if dl > a.left { f.append(Floor(left: a.left, right: dl, y: s.bounds.bottom, dock: false, screen: index)) }
            f.append(Floor(left: dl, right: dr, y: a.bottom, dock: true, screen: index))
            if dr < a.right { f.append(Floor(left: dr, right: a.right, y: s.bounds.bottom, dock: false, screen: index)) }
            return f
        }
        return [Floor(left: a.left, right: a.right, y: a.bottom, dock: false, screen: index)]
    }

    /// The floor under x on a screen (the nearest one if x is outside the screen's floors).
    static func floorOn(_ index: Int, _ x: Double) -> Floor? {
        let f = floors(index)
        guard let first = f.first, let last = f.last else { return nil }
        let xi = Int(x.rounded(.down))
        if let hit = f.first(where: { xi >= $0.left && xi < $0.right }) { return hit }
        return xi < first.left ? first : last
    }

    /// The floor under a cat at (x, y): on the screen that contains the point (or the nearest screen).
    static func floor(_ x: Double, _ y: Double) -> Floor {
        let i = screenIndexNear(x, y - 2)
        return floorOn(i, x) ?? Floor(left: 0, right: 1440, y: 900)
    }

    /// The floor just across a screen edge at x (only if another screen is there).
    static func floorBeyond(_ x: Double, _ y: Double, from screen: Int) -> Floor? {
        let px = ti(x.rounded(.down)), py = ti(y - 2)
        guard let i = screens.firstIndex(where: { $0.bounds.contains(px, py) }), i != screen else { return nil }
        return floorOn(i, x)
    }

    private static func screenIndexNear(_ x: Double, _ y: Double) -> Int {
        let list = screens
        let px = ti(x), py = ti(y)
        if let i = list.firstIndex(where: { $0.bounds.contains(px, py) }) { return i }
        var best = 0
        var bestD = Double.infinity
        for (i, s) in list.enumerated() {
            let dx = Double(max(s.bounds.left - px, 0, px - (s.bounds.right - 1)))
            let dy = Double(max(s.bounds.top - py, 0, py - (s.bounds.bottom - 1)))
            let d = dx * dx + dy * dy
            if d < bestD { bestD = d; best = i }
        }
        return best
    }

    /// Is x one of the Dock's ends (a short step, not a wall to climb or scratch)?
    static func isDockSide(_ x: Int) -> Bool {
        guard let d = dockBar else { return false }
        return abs(x - d.left) <= 2 || abs(x - d.right) <= 2
    }

    private static var dockCache: IRect?
    private static var dockT = -10.0

    /// The Dock's bar when it sits along the bottom of a screen (nil when it is hidden, at the side, or
    /// its size can't be worked out: then the whole bottom of the working area is the floor, as before).
    static var dockBar: IRect? {
        let t = now
        if t - dockT > 1.5 { dockCache = computeDockBar(); dockT = t }
        return dockCache
    }

    static func invalidateDock() { dockT = -10 }

    private static func computeDockBar() -> IRect? {
        // the screen with a Dock band along its bottom (none with auto-hide or a Dock at the side)
        guard let s = screens.first(where: { $0.area.bottom < $0.bounds.bottom - 8 }),
              let width = dockWidth() else { return nil }
        let w = min(s.area.width, ri(width))
        let left = s.bounds.left + (s.bounds.width - w) / 2   // the Dock is centred on its screen
        return IRect.ltrb(left, s.area.bottom, left + w, s.bounds.bottom)
    }

    /// The Dock's width in points, worked out from its settings the way the Dock lays itself out:
    /// Finder and the pinned apps, open apps that aren't pinned (in the recent-apps section when that is on),
    /// a divider, folders and stacks, minimised windows, the Trash. Nil if the settings can't be read.
    /// (The app's sandbox allows reading this one file, read-only; see the entitlements.)
    private static func dockWidth() -> Double? {
        guard let pw = getpwuid(getuid()) else { return nil }
        let path = String(cString: pw.pointee.pw_dir) + "/Library/Preferences/com.apple.dock.plist"
        guard let data = FileManager.default.contents(atPath: path),
              let p = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let apps = p["persistent-apps"] as? [Any]
        else { return nil }
        if let o = p["orientation"] as? String, o != "bottom" { return nil }

        func bundleID(_ tile: Any) -> String? {
            ((tile as? [String: Any])?["tile-data"] as? [String: Any])?["bundle-identifier"] as? String
        }
        let tile = (p["tilesize"] as? NSNumber)?.doubleValue ?? 48
        let staticOnly = (p["static-only"] as? Bool) ?? false
        let showRecents = (p["show-recents"] as? Bool) ?? true
        let pinned = Set(apps.compactMap(bundleID))
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleIdentifier != "com.apple.finder"
        }
        // open apps that aren't pinned (apps without a bundle ID get a place in the Dock too)
        let unpinned = running.filter { app in app.bundleIdentifier.map { !pinned.contains($0) } ?? true }
        let openIDs = Set(running.compactMap(\.bundleIdentifier))

        var main = 1.0   // Finder
        var recents = 0.0
        if staticOnly {
            main += Double(running.count)
        } else {
            main += Double(apps.count)
            if showRecents {
                // the recent-apps section: open unpinned apps plus recently used ones that are closed now
                let recent = Set((p["recent-apps"] as? [Any] ?? []).compactMap(bundleID))
                    .subtracting(pinned).subtracting(openIDs)
                recents = Double(unpinned.count + recent.count)
            } else {
                main += Double(unpinned.count)
            }
        }
        let others = Double((p["persistent-others"] as? [Any])?.count ?? 0)
        let minimised = (p["minimize-to-application"] as? Bool) == true ? 0 : Double(minimisedWindows(running))
        let tiles = main + recents + others + minimised + 1   // + the Trash
        let dividers = 1.0 + (recents > 0 ? 1 : 0)
        // measured on macOS 26: icons 43/41 of the tile size apart, dividers 19.75/41, 2/41 at each end
        return tile * (tiles * 43 + dividers * 19.75 + 4) / 41
    }

    /// Minimised windows get their own place in the Dock. They show up as normal windows that aren't on
    /// screen (windows of hidden apps, and windows AppKit made but never showed, are left out).
    private static func minimisedWindows(_ running: [NSRunningApplication]) -> Int {
        let pids = Set(running.filter { !$0.isHidden }.map(\.processIdentifier))
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return 0 }
        let ph = primaryHeight
        var n = 0
        for d in list {
            guard (d[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (d[kCGWindowIsOnscreen as String] as? Bool) != true,
                  let pid = (d[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pids.contains(pid),
                  let bd = d[kCGWindowBounds as String],
                  let r = CGRect(dictionaryRepresentation: bd as! CFDictionary) else { continue }
            if r.width < 200 || r.height < 200 { continue }   // pop-ups, toolbars and panels kept off screen
            if r.minX == 0 && Double(r.maxY) == ph { continue }   // never placed (still at AppKit's origin)
            n += 1
        }
        return n
    }

    // =====================================================================
    // Windows
    // =====================================================================
    private static var winCache: [WinInfo] = []
    private static var winT = -1.0

    /// All on-screen windows, front to back (cached for a moment: many cats ask many times per frame).
    static func windows() -> [WinInfo] {
        let t = now
        if t - winT < 0.1 { return winCache }   // (asking the window server is the costliest thing the cats do)
        winT = t
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { winCache = []; return [] }
        var out: [WinInfo] = []
        out.reserveCapacity(list.count)
        for d in list {
            guard let num = d[kCGWindowNumber as String] as? NSNumber,
                  let bd = d[kCGWindowBounds as String],
                  let r = CGRect(dictionaryRepresentation: bd as! CFDictionary) else { continue }
            let pid = (d[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            let layer = (d[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let alpha = (d[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            let owner = d[kCGWindowOwnerName as String] as? String ?? ""
            out.append(WinInfo(id: num.uint32Value, pid: pid, layer: layer,
                               bounds: IRect.ltrb(Int(r.minX.rounded()), Int(r.minY.rounded()), Int(r.maxX.rounded()), Int(r.maxY.rounded())),
                               alpha: alpha, owner: owner))
        }
        winCache = out
        return out
    }

    static func invalidateWindows() { winT = -1 }

    /// The topmost window (not a cat) at a point, or 0.
    static func rootAt(_ x: Int, _ y: Int) -> WinID {
        for w in windows() {
            if w.pid == ownPID || w.alpha < 0.01 || w.layer < 0 || w.layer >= 24 { continue }   // below the menu bar
            if isOverlay(w) { continue }
            if w.bounds.contains(x, y) { return w.id }
        }
        return 0
    }

    /// A see-through window laid over a whole screen (the Dock's is one: macOS reports the Dock as a
    /// full-screen window above all apps). It doesn't hide what is under it.
    private static func isOverlay(_ w: WinInfo) -> Bool {
        if w.owner == "Dock" { return true }
        return w.layer > 0 && screens.contains { $0.bounds == w.bounds }
    }

    /// The window of the app you're using (its front window), or 0.
    static func frontmostWindow() -> WinID {
        guard let app = NSWorkspace.shared.frontmostApplication else { return 0 }
        let pid = app.processIdentifier
        return windows().first { $0.pid == pid && $0.layer == 0 }?.id ?? 0
    }

    /// Window ledges the cat could stand on: visible, normal app windows whose top edge is actually visible
    /// (not covered by other windows) with room above for a cat.
    static func findLedges(_ minHeadroom: Int) -> [Ledge] {
        var list: [Ledge] = []
        for w in windows() {
            var why: String?
            if let l = tryLedge(w, minHeadroom, &why) { list.append(l) }
        }
        return list
    }

    /// Can a cat use this window's top edge? If not, `why` says why (for --report).
    static func tryLedge(_ w: WinInfo, _ minHeadroom: Int, _ why: inout String?) -> Ledge? {
        if w.pid == ownPID { why = "own"; return nil }
        if w.layer != 0 { why = "not a normal window"; return nil }
        if w.alpha < 0.01 { why = "hidden"; return nil }
        if shellOwners.contains(w.owner) { why = "shell"; return nil }
        let r = w.bounds
        if r.width < 240 || r.height < 120 { why = "small"; return nil }

        guard let a = areaAt(Double(r.left) + Double(r.width) / 2.0, Double(r.top + 1)) else { why = "top off-screen"; return nil }
        if r.top - minHeadroom < a.top { why = "no headroom above"; return nil }
        if r.top > a.bottom - 40 { why = "top at the floor"; return nil }
        if r.left <= a.left && r.right >= a.right && r.top <= a.top + 2 { why = "fills screen"; return nil }

        let left = max(r.left, a.left), right = min(r.right, a.right)
        if right - left < 200 { why = "narrow on screen"; return nil }

        // the top edge must be visibly this window's at a few points
        var visible = 0
        for i in 1...5 {
            let x = left + (right - left) * i / 6
            if edgeVisible(w.id, x, r.top) { visible += 1 }
        }
        if visible < 3 { why = "top edge covered (\(visible)/5 visible)"; return nil }

        return Ledge(win: w.id, left: left, right: right, top: r.top, rawLeft: r.left, rawRight: r.right, bottom: r.bottom)
    }

    /// Developer aid (--report): every normal window (owner and position only) and whether cats can use it.
    static func describeWindows(_ minHeadroom: Int) -> [String] {
        var lines: [String] = []
        for s in screens { lines.append("Screen \(s.bounds) working area \(s.area)") }
        lines.append("Dock bar: " + (dockBar.map { "\($0)" } ?? "none (hidden, at the side, or settings unreadable)"))
        for i in screens.indices {
            lines.append("Floors on screen \(i + 1): " + floors(i).map { "\($0.left)-\($0.right) at y \($0.y)\($0.dock ? " (Dock)" : "")" }.joined(separator: ", "))
        }
        for w in windows() where w.layer == 0 && w.pid != ownPID {
            var why: String?
            let ok = tryLedge(w, minHeadroom, &why) != nil
            let r = w.bounds
            lines.append("  \(w.owner.padding(toLength: 36, withPad: " ", startingAt: 0)) L\(r.left) T\(r.top) R\(r.right) B\(r.bottom)  \(ok ? "OK" : (why ?? "?"))")
        }
        return lines
    }

    /// True if the given window is what you see just below (x, top).
    static func edgeVisible(_ win: WinID, _ x: Int, _ top: Int) -> Bool {
        rootAt(x, top + 4) == win
    }

    /// Re-reads a ledge's current geometry. Returns false if it is no longer usable.
    static func refresh(_ ledge: inout Ledge, _ minHeadroom: Int) -> Bool {
        guard let w = windows().first(where: { $0.id == ledge.win }), w.alpha >= 0.01 else { return false }
        let r = w.bounds
        let a = nearestArea(Double(r.left) + Double(r.width) / 2.0, Double(r.top + 1))
        if r.top < a.top + minHeadroom / 2 { return false }
        if r.left <= a.left && r.right >= a.right && r.top <= a.top + 2 { return false }   // zoomed to fill the screen
        ledge.left = max(r.left, a.left)
        ledge.right = min(r.right, a.right)
        ledge.top = r.top
        ledge.rawLeft = r.left
        ledge.rawRight = r.right
        ledge.bottom = r.bottom
        return ledge.right - ledge.left > 60
    }

    /// Neighbouring screens whose floor is higher than the floor at y, touching the walkable stretch
    /// [left, right] at one of its ends: a cat can climb up the edge between the screens.
    static func higherNeighbours(_ y: Double, _ left: Double, _ right: Double, _ catH: Double, _ bodyHalf: Double) -> [MonitorEdge] {
        var list: [MonitorEdge] = []
        for (i, s) in screens.enumerated() {
            let wa = s.area, b = s.bounds
            let atLeft = abs(Double(b.right) - left) <= 2, atRight = abs(Double(b.left) - right) <= 2
            if !atLeft && !atRight { continue }
            // the floor next to the edge on that screen (the bottom of the screen if the Dock doesn't reach it)
            guard let nf = floorOn(i, atLeft ? Double(b.right) - 1 : Double(b.left)) else { continue }
            if Double(nf.y) > y - catH * 0.6 { continue }   // not (much) higher
            let x = atLeft ? left : right
            // our side of the edge has to reach up high enough for the climbing cat
            let ox = atLeft ? x + 1 : x - 1
            guard let own = screens.first(where: { $0.bounds.contains(ti(ox), ti(y - 2)) }) else { continue }
            if Double(own.bounds.top) > Double(nf.y) - catH * 1.2 { continue }
            // and the higher floor must have room next to the edge
            let land = atLeft ? Double(min(nf.right, b.right)) - bodyHalf * 1.2 : Double(max(nf.left, b.left)) + bodyHalf * 1.2
            if land < Double(nf.left) + bodyHalf || land > Double(nf.right) - bodyHalf { continue }
            list.append(MonitorEdge(x: x, wallOnRight: atRight, topY: Double(nf.y), landX: land, area: wa))
        }
        return list
    }

    /// Is the window what you see just inside its side edge, between y0 and y1?
    static func sideVisible(_ win: WinID, _ x: Int, _ leftSide: Bool, _ y0: Int, _ y1: Int) -> Bool {
        let ix = leftSide ? x + 4 : x - 5
        for i in 0..<4 {
            let y = y0 + (y1 - y0) * i / 3
            if rootAt(ix, y) != win { return false }
        }
        return true
    }

    /// Window sides next to a floor at height floorY between minX and maxX (windows that come down to about the floor).
    static func findWalls(_ floorY: Double, _ minX: Double, _ maxX: Double, _ catH: Double) -> [Wall] {
        var walls: [Wall] = []
        for l in findLedges(ti(catH * 0.5)) {
            if Double(l.bottom) < floorY - catH * 0.35 || Double(l.top) > floorY - catH * 1.3 { continue }
            let y0 = ti(floorY - catH * 1.1), y1 = ti(floorY - catH * 0.15)
            if Double(l.rawLeft) > minX + catH * 0.5 && Double(l.rawLeft) < maxX && sideVisible(l.win, l.rawLeft, true, y0, y1) {
                walls.append(Wall(x: l.rawLeft, onRight: true, win: l.win))
            }
            if Double(l.rawRight) < maxX - catH * 0.5 && Double(l.rawRight) > minX && sideVisible(l.win, l.rawRight, false, y0, y1) {
                walls.append(Wall(x: l.rawRight, onRight: false, win: l.win))
            }
        }
        return walls
    }

    /// Is the app you're using showing a window that covers the whole screen at (x, y) (a game, a video,
    /// a presentation)? Native full-screen apps live in their own Space, where the cats don't go anyway.
    static func fullscreenAppOn(_ x: Double, _ y: Double) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ownPID else { return false }
        let pid = app.processIdentifier
        guard let w = windows().first(where: { $0.pid == pid && $0.layer == 0 }) else { return false }
        if shellOwners.contains(w.owner) { return false }
        let r = w.bounds
        for s in screens {
            let b = s.bounds
            if r.left <= b.left && r.top <= b.top && r.right >= b.right && r.bottom >= b.bottom && b.contains(ti(x), ti(y) - 2) {
                return true
            }
        }
        return false
    }
}
