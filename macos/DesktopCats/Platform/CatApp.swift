import AppKit
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

extension Notification.Name {
    /// Posted after any setting or the set of cats on screen changed (keeps the settings window in sync).
    static let catsChanged = Notification.Name("DesktopCatsChanged")
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, checked: Bool = false, enabled: Bool = true, key: String = "", _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        state = checked ? .on : .off
        isEnabled = enabled
    }
    required init(coder: NSCoder) { fatalError("not used") }
    @objc private func fire() { handler() }
}

/// Owns the shared pieces: settings, the cat library (cats folder), the menu bar icon and menu, the
/// "hide for a while" timer and one window per cat that is currently on screen.
final class CatApp: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    private(set) var s: Settings!
    private(set) var lib: CatLibrary!

    /// Developer aid (--climbtest): idle cats keep climbing (screen edges, windows).
    static var climbTest = false
    private var demo = false

    private let start = ProcessInfo.processInfo.systemUptime
    var now: Double { ProcessInfo.processInfo.systemUptime - start }

    private var cats: [String: CatWindow] = [:]
    private var statusItem: NSStatusItem!
    private let statusMenu = NSMenu()
    private var tickTimer: Timer?
    private var timers: [Timer] = []
    private var folderSig = ""
    private var changedAt = 0.0
    private var changed = false
    private var reported = Set<String>()
    private var hideUntil = 0.0
    private var settingsWindow: NSWindow?
    private(set) var settingsModel: SettingsModel?
    private var lastPixelScale = 2

    var hidden: Bool { now < hideUntil }
    /// Points per unit of cat size (the size setting).
    var unit: Double { s.scale }
    /// Pixels per point used for the cats' pictures: the sharpest of the connected screens.
    var pixelScale: Int { max(1, Int((NSScreen.screens.map { $0.backingScaleFactor }.max() ?? 2).rounded(.up))) }

    // =====================================================================
    // Start-up
    // =====================================================================
    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments

        if let i = args.firstIndex(of: "--report") { writeReport(i + 1 < args.count ? args[i + 1] : nil); NSApp.terminate(nil); return }

        // only one copy of the app (it can host several cats)
        let me = ProcessInfo.processInfo.processIdentifier
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != me }) {
            NSApp.terminate(nil)
            return
        }
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count { CatWindow.snapshotDir = args[i + 1] }
        CatApp.climbTest = args.contains("--climbtest")
        demo = args.contains("--demo")

        s = Settings.load()
        lib = CatLibrary(folder: CatLibrary.chooseFolder())
        CatLibrary.current = lib
        lib.ensureDefaults()
        if !lib.scan() {
            let alert = NSAlert()
            alert.messageText = "Desktop Cats"
            alert.informativeText = "No usable cat sprite sheets in\n\(lib.folder)\n\n" + lib.problems.joined(separator: "\n")
            alert.alertStyle = .warning
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        lastPixelScale = pixelScale
        Scaler.displaySpace = CatApp.displayColorSpace
        lib.build(unit: unit, pixelScale: pixelScale)
        folderSig = lib.folderSignature()

        UNUserNotificationCenter.current().delegate = self

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.toolTip = "Desktop Cats"
        statusItem.button?.imageScaling = .scaleProportionallyUpOrDown
        statusMenu.delegate = self
        statusItem.menu = statusMenu

        for name in s.cats { if let k = lib.byKey(name) { addCat(k, save: false) } }
        if cats.isEmpty { for k in startingPair() { addCat(k, save: false) } }
        saveCats()
        reportProblems()

        // one clock for all cats; keeps running while menus are open or a cat is being dragged
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tickCats() }
        RunLoop.main.add(t, forMode: .common)
        tickTimer = t

        // watch the cats folder for new / changed / removed sheets
        addTimer(1) { [weak self] in self?.checkFolder() }

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)

        if demo { startDemo() }
        if CatApp.climbTest {
            addTimer(1) { [weak self] in
                guard let self = self else { return }
                for f in self.cats.values where f.cat.current is SitStep || f.cat.current is SleepStep { f.cat.devClimb() }
            }
        }
    }

    private func addTimer(_ interval: Double, _ block: @escaping () -> Void) {
        let t = Timer(timeInterval: interval, repeats: true) { _ in block() }
        RunLoop.main.add(t, forMode: .common)
        timers.append(t)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        settingsModel?.flush()
        s?.save()
    }

    /// Opening the app again (e.g. from Launchpad or Finder) while it runs shows the settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    private func tickCats() {
        let t = now
        for f in cats.values where t >= f.nextDue {
            f.tick(t)
            f.nextDue = t + f.interval - 0.004
        }
    }

    /// The main display's colour space (the cats' pictures are made in it).
    static var displayColorSpace: CGColorSpace {
        NSScreen.main?.colorSpace?.cgColorSpace ?? NSScreen.screens.first?.colorSpace?.cgColorSpace ?? Scaler.colorSpace
    }

    @objc private func screensChanged() {
        World.invalidateScreens()
        World.invalidateWindows()
        let space = CatApp.displayColorSpace
        if pixelScale != lastPixelScale || space != Scaler.displaySpace {
            lastPixelScale = pixelScale
            Scaler.displaySpace = space
            lib.build(unit: unit, pixelScale: pixelScale)
            for f in cats.values { f.rebuild() }
        }
    }

    /// Developer aid (--report [file]): how the sheets in the cats folder are read, and the windows cats could use.
    private func writeReport(_ path: String?) {
        let lib = CatLibrary(folder: CatLibrary.chooseFolder())
        lib.ensureDefaults()
        lib.scan()
        let catH = 160 * 0.7
        let text = lib.report() + "Windows (cat height at Medium size ~\(Int(catH))pt):\n"
            + World.describeWindows(Int(catH * 0.95)).joined(separator: "\n") + "\n"
        print(text, terminator: "")
        if let p = path { try? text.write(toFile: p, atomically: true, encoding: .utf8) }
    }

    /// Two cats that can interact if there are any, otherwise the first one or two.
    private func startingPair() -> [CatKind] {
        for a in lib.kinds { for b in lib.kinds where a !== b && !lib.clipsFor(a, b).isEmpty { return [a, b] } }
        return Array(lib.kinds.prefix(2))
    }

    private func startDemo() {
        for k in startingPair() { addCat(k, save: false) }
        let types = DuoType.allCases
        var next = 0
        var idleSince = now
        addTimer(0.5) { [weak self] in
            guard let self = self else { return }
            let list = self.lib.kinds.compactMap { self.cats[$0.key]?.cat }
            if list.count < 2 { return }
            if list.contains(where: { $0.duo != nil || $0.busy || !($0.current is SitStep || $0.current is SleepStep) }) { idleSince = self.now; return }
            if self.now - idleSince < 3 { return }
            // between interactions, show the solo extras: eating and scratching
            let slot = next % (types.count + 2)
            if slot >= types.count {
                if !list.contains(where: { $0.current is EatStep || $0.current is ScratchStep }) {
                    if slot == types.count { list[0].cmdFeed() } else { list.forEach { $0.cmdScratch() } }
                    next += 1
                }
            } else if Interaction.tryStart(list[0], list[1], types[slot]) { next += 1 }
            else if abs(list[0].y - list[1].y) > 3 || list[0].onLedge || list[1].onLedge {
                list[1].spawn(World.nearestArea(list[0].x, list[0].y - 2))   // on different floors: drop it next to the other
            } else { list.forEach { $0.cmdComeHere() } }
            idleSince = self.now
        }
    }

    // =====================================================================
    // Cats on screen
    // =====================================================================
    private func addCat(_ kind: CatKind, save: Bool) {
        if cats[kind.key] != nil { return }
        let f = CatWindow(app: self, kind: kind)
        cats[kind.key] = f
        f.show()
        if save { saveCats() }
    }

    private func removeCat(_ key: String, keepOne: Bool = true) {
        if keepOne && cats.count <= 1 { return }   // always keep at least one cat
        guard let f = cats.removeValue(forKey: key) else { return }
        f.close()
        saveCats()
    }

    private func saveCats() {
        s.cats = lib.kinds.filter { cats[$0.key] != nil }.map { $0.name }
        s.save()
        updateStatusIcon()
        notifyChanged()
    }

    private func notifyChanged() { NotificationCenter.default.post(name: .catsChanged, object: nil) }

    // ---- used by the settings window ----
    var kinds: [CatKind] { lib.kinds }
    var catsOut: Int { cats.count }
    var problems: [String] { lib.problems }
    func isOut(_ k: CatKind) -> Bool { cats[k.key] != nil }

    /// Puts a cat on screen or takes it away (at least one always stays).
    func setCatOut(_ k: CatKind, _ on: Bool) {
        if on { addCat(k, save: true) } else { removeCat(k.key) }
    }

    func setEnergy(_ idx: Int) {
        s.activityIndex = idx
        s.save()
        notifyChanged()
    }

    /// Saves the settings after a toggle or mix changed in the settings window.
    func settingsEdited() {
        s.save()
        for f in cats.values { f.applySpaces() }
        notifyChanged()
    }

    func setSize(_ idx: Int) {
        if idx == s.sizeIndex { return }
        s.sizeIndex = idx
        s.save()
        notifyChanged()
        for f in cats.values { f.cat.duo?.cancel(nil) }
        lib.build(unit: unit, pixelScale: pixelScale)
        for f in cats.values { f.rebuild() }
    }

    func showNow() { hideUntil = 0; notifyChanged() }
    func hideForAWhile() { hideUntil = now + 15 * 60; notifyChanged() }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        guard let first = lib.kinds.compactMap({ cats[$0.key] }).first,
              let cg = first.sprites.makeIcon(size: 44) else { return }
        let img = NSImage(cgImage: cg, size: NSSize(width: 22, height: 22))
        button.image = img
    }

    // =====================================================================
    // Windows
    // =====================================================================
    func showSettings() {
        if settingsWindow == nil {
            let model = SettingsModel(app: self)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 700),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Desktop Cats Settings"
            w.contentViewController = NSHostingController(rootView: SettingsView(model: model))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            settingsWindow = w
            settingsModel = model
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func closeSettings() { settingsWindow?.close() }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === settingsWindow else { return }
        settingsModel?.flush()
        settingsWindow?.contentViewController = nil
        settingsWindow = nil
        settingsModel = nil
    }

    func showAbout() {
        let credits = NSMutableAttributedString()
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let small: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .paragraphStyle: para,
                                                     .foregroundColor: NSColor.secondaryLabelColor]
        credits.append(NSAttributedString(string: "Made by \(AppInfo.author) · \(AppInfo.publisher)\n", attributes: small))
        var link = small
        link[.link] = URL(string: AppInfo.website)
        credits.append(NSAttributedString(string: AppInfo.website.replacingOccurrences(of: "https://", with: ""), attributes: link))
        credits.append(NSAttributedString(string: "\n\nDesktop Cats works entirely offline. It collects no personal data and never connects to the internet.", attributes: small))
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits, .applicationName: "Desktop Cats"])
    }

    // =====================================================================
    // The cats folder
    // =====================================================================
    func openFolder() {
        let url = URL(fileURLWithPath: lib.folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        if !NSWorkspace.shared.open(url) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    /// Lets the user pick sprite sheets and copies them into the cats folder.
    func chooseSheets() {
        let panel = NSOpenPanel()
        panel.title = "Add Cats"
        panel.message = "Choose sprite sheets. Each file becomes a cat named after it (\"Name + Name\" files are two-cat sheets)."
        panel.prompt = "Add"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .gif, .bmp, .jpeg, .tiff]
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] r in
            if r == .OK { self?.importSheets(panel.urls) }
        }
    }

    /// Copies sheets into the cats folder (replacing a cat's sheet if the name is taken). Returns how many were added.
    @discardableResult
    func importSheets(_ urls: [URL]) -> Int {
        var added = 0
        var failed: [String] = []
        let fm = FileManager.default
        for u in urls where CatLibrary.isSheet(u.path) {
            let scoped = u.startAccessingSecurityScopedResource()
            defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            let target = URL(fileURLWithPath: lib.folder).appendingPathComponent(u.lastPathComponent)
            if target.standardizedFileURL == u.standardizedFileURL { continue }
            do {
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                try fm.copyItem(at: u, to: target)
                added += 1
            } catch { failed.append(u.lastPathComponent) }
        }
        if !failed.isEmpty { notify("Couldn't copy: " + failed.joined(separator: ", ")) }
        if added > 0 { checkFolder(force: true) }
        return added
    }

    private func checkFolder(force: Bool = false) {
        let sig = lib.folderSignature()
        if sig != folderSig {
            folderSig = sig
            changed = true
            changedAt = force ? now - 10 : now
        }
        // wait until the files have stopped changing
        if changed && now - changedAt > 1.5 { changed = false; reload() }
    }

    private func reload() {
        for f in cats.values { f.cat.duo?.cancel(nil) }
        let before = Set(lib.kinds.map { $0.key })
        if !lib.scan() {
            notify("No usable cats left in the cats folder, so the current ones stay.")
            return
        }
        lib.build(unit: unit, pixelScale: pixelScale)

        // cats whose sheet is gone leave; changed sheets are swapped in place
        for key in Array(cats.keys) {
            if let k = lib.byKey(key) { if k !== cats[key]!.kind { cats[key]!.setKind(k) } }
            else { removeCat(key, keepOne: false) }
        }
        // newly added cats come out to say hello
        for k in lib.kinds where !before.contains(k.key) && cats[k.key] == nil {
            addCat(k, save: false)
            cats[k.key]?.cat.say("Hi! I'm " + k.name, 3)
        }
        if cats.isEmpty { for k in startingPair() { addCat(k, save: false) } }
        for f in cats.values { f.rebuild() }
        lib.disposeRetired()
        saveCats()
        reportProblems()
    }

    private func reportProblems() {
        let fresh = lib.problems.filter { !reported.contains($0) }
        reported.formIntersection(lib.problems)
        reported.formUnion(fresh)
        if !fresh.isEmpty { notify("Couldn't use:\n" + fresh.prefix(4).joined(separator: "\n")) }
    }

    /// A notification (the user is asked once whether Desktop Cats may show them).
    private func notify(_ text: String) {
        var body = text
        if body.count > 250 { body = String(body.prefix(247)) + "..." }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            let c = UNMutableNotificationContent()
            c.title = "Desktop Cats"
            c.body = body
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { self.showSettings() }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner])
    }

    // =====================================================================
    // Menu (shared by the menu bar icon and every cat's right-click)
    // =====================================================================
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === statusMenu { populate(menu, nil) }
    }

    func makeMenu(for target: CatWindow) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        populate(m, target)
        return m
    }

    /// The nearest other cat on screen that this one has interaction sheets with.
    private func partner(_ a: Cat) -> Cat? {
        cats.values.map { $0.cat }
            .filter { $0 !== a && !lib.clipsFor(a.kind, $0.kind).isEmpty }
            .min { abs($0.x - a.x) < abs($1.x - a.x) }
    }

    /// Fills a menu. target = the cat that was right-clicked, or nil for the menu bar icon (all cats).
    private func populate(_ m: NSMenu, _ target: CatWindow?) {
        m.removeAllItems()
        m.autoenablesItems = false
        let ordered = lib.kinds.compactMap { cats[$0.key] }
        let targets = target.map { [$0] } ?? ordered
        let many = targets.count > 1

        let titleText = target?.kind.name ?? (cats.count > 1 ? "Desktop Cats" : "Desktop Cat")
        let title = NSMenuItem(title: titleText, action: nil, keyEquivalent: "")
        title.attributedTitle = NSAttributedString(string: titleText, attributes: [.font: NSFont.boldSystemFont(ofSize: 13)])
        title.isEnabled = false
        m.addItem(title)
        m.addItem(.separator())
        m.addItem(ActionItem("Settings…", key: ",") { [weak self] in self?.later { self?.showSettings() } })

        let acts = NSMenu()
        func act(_ text: String, _ a: @escaping (Cat) -> Void) {
            acts.addItem(ActionItem(text) { for f in targets { a(f.cat) } })
        }
        acts.addItem(ActionItem("Come here") { [weak self] in self?.showNow(); for f in targets { f.cat.cmdComeHere() } })
        act("Chase my cursor") { $0.cmdChase() }
        act("Sit") { $0.cmdSit() }
        act("Take a nap") { $0.cmdSleep() }
        act("Play") { $0.cmdPlay() }
        act("Stretch") { $0.cmdStretch() }
        if targets.contains(where: { $0.sprites.has(Anim.scratch) }) { act("Scratch") { $0.cmdScratch() } }
        act("Zoomies!") { $0.cmdZoomies() }

        // two-cat interactions, if this cat (or any two cats) have sheets for them
        var a0: Cat?, b0: Cat?
        if let t = target { a0 = t.cat; b0 = partner(t.cat) }
        else { for f in ordered { if let p = partner(f.cat) { a0 = f.cat; b0 = p; break } } }
        if let pa = a0, let pb = b0 {
            acts.addItem(.separator())
            let have = Set(lib.clipsFor(pa.kind, pb.kind).map { $0.type })
            let with = " with " + pb.kind.name
            func together(_ text: String, _ type: DuoType) {
                if !have.contains(type) { return }
                acts.addItem(ActionItem(text) { [weak self] in
                    self?.showNow()
                    if !Interaction.tryStart(pa, pb, type) { pa.say("Mrrp?", 1.5) }   // e.g. on different screens or mid-air
                })
            }
            together(target != nil ? "Say hello to " + pb.kind.name : "Say hello to each other", .greet)
            together(target != nil ? "Groom " + pb.kind.name : "Groom each other", .groom)
            together("Play" + (target != nil ? with : " together"), .play)
            together(target != nil ? "Chase " + pb.kind.name : "Chase each other", .chase)
            together("Have a stare-off" + (target != nil ? with : ""), .stare)
            together("Play-fight" + (target != nil ? with : ""), .fight)
        }
        let actsItem = NSMenuItem(title: many ? "Ask the cats to…" : "Ask " + (target?.kind.name ?? "the cat") + " to…", action: nil, keyEquivalent: "")
        actsItem.submenu = acts
        m.addItem(actsItem)

        if targets.contains(where: { $0.sprites.has(Anim.eat) }) {
            let text = many || (target == nil && cats.count > 1) ? "Feed the cats" : "Feed " + (targets.first?.kind.name ?? "the cat")
            m.addItem(ActionItem(text) { [weak self] in self?.showNow(); for f in targets { f.cat.cmdFeed() } })
        }

        let who = NSMenu()
        who.autoenablesItems = false
        for k in lib.kinds {
            let on = cats[k.key] != nil
            who.addItem(ActionItem(k.name, checked: on, enabled: !(on && cats.count == 1)) { [weak self] in
                self?.later {
                    guard let self = self else { return }
                    if self.cats[k.key] != nil { self.removeCat(k.key) } else { self.addCat(k, save: true) }
                }
            })
        }
        who.addItem(.separator())
        who.addItem(ActionItem("Open Cats Folder…") { [weak self] in self?.openFolder() })
        who.addItem(ActionItem("Add Cats…") { [weak self] in self?.later { self?.chooseSheets() } })
        if !lib.problems.isEmpty {
            let bad = NSMenu()
            for p in lib.problems { let it = NSMenuItem(title: p, action: nil, keyEquivalent: ""); it.isEnabled = false; bad.addItem(it) }
            let badItem = NSMenuItem(title: "Couldn't use \(lib.problems.count)" + (lib.problems.count == 1 ? " file" : " files"), action: nil, keyEquivalent: "")
            badItem.submenu = bad
            who.addItem(badItem)
        }
        let whoItem = NSMenuItem(title: "Cats on screen", action: nil, keyEquivalent: "")
        whoItem.submenu = who
        m.addItem(whoItem)

        let size = NSMenu()
        for (i, n) in Settings.sizeNames.enumerated() {
            size.addItem(ActionItem(n, checked: i == s.sizeIndex) { [weak self] in self?.setSize(i) })
        }
        let sizeItem = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        sizeItem.submenu = size
        m.addItem(sizeItem)

        let energy = NSMenu()
        for (i, n) in Settings.activityNames.enumerated() {
            energy.addItem(ActionItem(n, checked: i == s.activityIndex) { [weak self] in self?.setEnergy(i) })
        }
        let energyItem = NSMenuItem(title: "Energy level", action: nil, keyEquivalent: "")
        energyItem.submenu = energy
        m.addItem(energyItem)
        m.addItem(.separator())

        m.addItem(toggle("Chase mouse cursor", s.chaseMouse) { [weak self] v in self?.s.chaseMouse = v })
        m.addItem(toggle("Climb on windows", s.climbWindows) { [weak self] v in self?.s.climbWindows = v })
        m.addItem(toggle("Speech bubbles & hearts", s.showBubbles) { [weak self] v in self?.s.showBubbles = v })
        m.addItem(toggle("Hide during full-screen apps", s.hideInFullscreen) { [weak self] v in self?.s.hideInFullscreen = v })
        m.addItem(ActionItem("Open at Login", checked: Settings.startAtLogin) { [weak self] in
            Settings.startAtLogin = !Settings.startAtLogin
            self?.notifyChanged()
        })
        m.addItem(.separator())

        let them = cats.count > 1 ? "the cats" : "the cat"
        m.addItem(ActionItem(hidden ? "Show " + them + " now" : "Hide " + them + " for 15 minutes") { [weak self] in
            guard let self = self else { return }
            if self.hidden { self.showNow() } else { self.hideForAWhile() }
        })
        m.addItem(ActionItem("About Desktop Cats") { [weak self] in self?.later { self?.showAbout() } })
        m.addItem(ActionItem("Quit Desktop Cats", key: "q") { NSApp.terminate(nil) })
    }

    private func toggle(_ text: String, _ value: Bool, _ set: @escaping (Bool) -> Void) -> NSMenuItem {
        ActionItem(text, checked: value) { [weak self] in
            set(!value)
            self?.settingsEdited()
        }
    }

    /// Runs an action after the current menu click has finished (a cat's own menu may close its window).
    private func later(_ a: @escaping () -> Void) { DispatchQueue.main.async(execute: a) }
}

enum AppInfo {
    static let website = "https://codewithgunnar.com"
    static let publisher = "DeafC4t"
    static let author = "Gunnar Mallon"
}
