import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// A borderless, transparent panel that floats above other windows, never takes focus, has no Dock or
/// window-menu presence and lets clicks fall through its transparent pixels.
final class CatPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// The panel's content: shows the rendered picture and passes the mouse to its cat.
final class CatView: NSView {
    weak var owner: CatWindow?

    override var isOpaque: Bool { false }
    override var wantsUpdateLayer: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { owner?.rightClick(event); return }   // control-click = right-click
        owner?.mouseDown()
    }
    override func mouseDragged(with event: NSEvent) { owner?.mouseDragged() }
    override func mouseUp(with event: NSEvent) { owner?.mouseUp() }
    override func rightMouseDown(with event: NSEvent) { owner?.rightClick(event) }
}

/// One cat on screen: its window, its rendering and its mouse handling.
final class CatWindow {
    unowned let app: CatApp
    let s: Settings
    private(set) var kind: CatKind
    private(set) var sprites: Sprites
    let cat: Cat
    let panel: CatPanel
    private let view: CatView

    /// Developer aid (--snapshot DIR): periodically saves this window's own pixels (never the screen).
    static var snapshotDir: String?
    private var lastSnap = 0.0
    private var snapNo = 0

    // The picture is made of layers that the GPU puts together: the cat's frame (and the previous one while
    // cross-fading), the two-cat scene, and an effects layer (bowl, hearts, Zzz, speech bubble) that is only
    // drawn while there are effects. cw x ch points; bitmaps have `ps` pixels per point.
    private var cw = 0, ch = 0, ps = 2
    private let spriteLayers = [CALayer(), CALayer()]   // previous, current
    private let duoLayers = [CALayer(), CALayer()]      // previous, current
    private let fxLayer = CALayer()
    private var fx: CGContext?
    private var fxShown = false
    private var fxSig = Int.min, fxDrawnAt = 0.0
    /// What is on screen: frame, top-left in points, opacity (for clicks on visible pixels and --snapshot).
    private var shown: [(frame: Frame, x: Int, y: Int, a: Double)] = []

    private var last = 0.0, checkT = 0.0, alpha = 0.0
    private var fullscreenHidden = false, presentedHidden = false
    private var lastSig = Int.min, lastLeft = Int.min, lastTop = Int.min
    private var lastAlpha = -1.0
    /// Seconds between updates (faster while something is happening).
    private(set) var interval = 0.015
    var nextDue = 0.0

    // mouse
    private var pressed = false, dragging = false
    private var downPt = DPoint(), lastHover = DPoint()
    private var grabDX = 0.0, grabDY = 0.0, lastHoverT = -1.0
    private var dragSamples: [(t: Double, p: DPoint)] = []
    private var ignoring = true

    init(app: CatApp, kind: CatKind) {
        self.app = app
        self.kind = kind
        s = app.s
        sprites = Sprites(kind.sheet, unit: app.unit, pixelScale: app.pixelScale)
        cat = Cat(settings: s, sprites: sprites, kind: kind)

        panel = CatPanel(contentRect: NSRect(x: -20000, y: -20000, width: 1, height: 1),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar           // above normal windows and the Dock, below menus
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.worksWhenModal = true
        panel.animationBehavior = .none
        panel.title = "Desktop Cat - " + kind.name
        view = CatView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        view.wantsLayer = true
        panel.contentView = view
        let noAnimations: [String: CAAction] = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull(),
                                                "frame": NSNull(), "opacity": NSNull(), "hidden": NSNull()]
        for l in spriteLayers + duoLayers + [fxLayer] {
            l.actions = noAnimations
            l.contentsGravity = .resize
            l.isHidden = true
            view.layer?.addSublayer(l)
        }
        view.owner = self
        applySpaces()
    }

    /// The cats appear on every desktop (Space); over full-screen apps only if they shouldn't hide there.
    func applySpaces() {
        var b: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if !s.hideInFullscreen { b.insert(.fullScreenAuxiliary) }
        panel.collectionBehavior = b
    }

    func show() {
        createCanvas()
        let c = World.cursor
        cat.spawn(World.nearestArea(c.x, c.y))
        alpha = 0
        last = app.now
        panel.orderFrontRegardless()
    }

    // =====================================================================
    // Main loop (called by the app's timer when nextDue has passed)
    // =====================================================================
    func tick(_ now: Double) {
        let dt = min(0.05, max(0, now - last))
        last = now

        checkT += dt
        if checkT > 0.5 {
            checkT = 0
            fullscreenHidden = s.hideInFullscreen && World.fullscreenAppOn(cat.x, cat.y)
        }
        let hidden = fullscreenHidden || app.hidden
        alpha = hidden ? max(0, alpha - dt * 4) : min(1, alpha + dt * 4)

        if hidden && alpha <= 0 {
            if !presentedHidden { present(); presentedHidden = true }
            setIgnoring(true)
            interval = 0.25
            return
        }
        presentedHidden = false

        let cursor = World.cursor
        if !hidden { cat.update(dt, cursor) }

        // a lost mouse-up (e.g. the button was released over another app during a drag)
        if pressed && (NSEvent.pressedMouseButtons & 1) == 0 { mouseUp() }

        let sig = signature()
        let moved = windowLeft != lastLeft || windowTop != lastTop
        if sig != lastSig || cat.hasEffects { render(); lastSig = sig; present() }
        else if moved || alpha != lastAlpha { present() }

        updateMouse(cursor, now)

        if let dir = CatWindow.snapshotDir, now - lastSnap >= 0.25 {
            lastSnap = now
            saveSnapshot(dir)
        }

        let calm = !cat.busy && (cat.current is SleepStep || cat.current is SitStep) && cat.particles.isEmpty
        interval = calm ? 0.033 : 0.015
    }

    private func signature() -> Int {
        var h = cat.row &* 31 &+ cat.col
        h = h &* 31 &+ (cat.faceLeft ? 1 : 0)
        h = h &* 31 &+ ri(cat.wiggle)
        return h
    }

    /// The window is centred on the cat, or on the pair while it shows a two-cat animation.
    private var anchorX: Double { cat.duoView?.anchorX ?? cat.x }
    private var windowLeft: Int { ri(anchorX - Double(cw) / 2.0) }
    private var windowTop: Int { ri(cat.y - Double(ch - sprites.padBottomScaled)) }

    // =====================================================================
    // Mouse: clicks only land on the cat's visible pixels
    // =====================================================================
    /// Opacity (0-255) of the picture at a screen point.
    private func alphaAt(_ p: DPoint) -> Int {
        let lx = p.x - Double(lastLeft), ly = p.y - Double(lastTop)
        if lx < 0 || ly < 0 || lx >= Double(cw) || ly >= Double(ch) { return 0 }
        var best = 0
        for s in shown {
            let a = Double(s.frame.alpha(Int((lx - Double(s.x)) * Double(ps)), Int((ly - Double(s.y)) * Double(ps)))) * s.a
            best = max(best, Int(a))
        }
        if fxShown, let g = fx, let data = g.data {
            let px = Int(lx * Double(ps)), py = Int(ly * Double(ps))
            if px < g.width && py < g.height {
                best = max(best, Int(data.load(fromByteOffset: py * g.bytesPerRow + px * 4 + 3, as: UInt8.self)))
            }
        }
        return best
    }

    private func setIgnoring(_ v: Bool) {
        if v != ignoring { ignoring = v; panel.ignoresMouseEvents = v }
    }

    private func updateMouse(_ cursor: DPoint, _ now: Double) {
        if pressed { setIgnoring(false); return }
        let over = alpha > 0.3 && alphaAt(cursor) > 10
        setIgnoring(!over)
        // stroking the cat (moving the mouse back and forth over it) is petting
        if over {
            if now - lastHoverT < 0.15 {
                let dx = cursor.x - lastHover.x, dy = cursor.y - lastHover.y
                cat.onHover((dx * dx + dy * dy).squareRoot())
            }
            lastHover = cursor; lastHoverT = now
        }
    }

    func mouseDown() {
        pressed = true
        downPt = World.cursor
        grabDX = cat.x - downPt.x
        grabDY = cat.y - downPt.y
        dragSamples.removeAll()
    }

    func mouseDragged() {
        guard pressed else { return }
        let p = World.cursor
        let now = app.now
        if !dragging && (abs(p.x - downPt.x) > 5 || abs(p.y - downPt.y) > 5) {
            dragging = true
            cat.beginDrag()
        }
        if dragging {
            cat.dragTo(p.x + grabDX, p.y + grabDY)
            dragSamples.append((now, p))
            dragSamples.removeAll { now - $0.t > 0.1 }
            present()
        }
    }

    func mouseUp() {
        guard pressed else { return }
        if dragging {
            let now = app.now
            let p = World.cursor
            var vx = 0.0, vy = 0.0
            if let first = dragSamples.first {
                let span = now - first.t
                if span > 0.01 { vx = (p.x - first.p.x) / span; vy = (p.y - first.p.y) / span }
            }
            cat.endDrag(vx, vy)
        } else {
            cat.onClick()
        }
        pressed = false
        dragging = false
    }

    func rightClick(_ event: NSEvent) {
        if pressed { return }
        cat.onRightClick()
        let menu = app.makeMenu(for: self)
        menu.popUp(positioning: nil, at: view.convert(event.locationInWindow, from: nil), in: view)
    }

    // =====================================================================
    // Rendering
    // =====================================================================
    private func createCanvas() {
        ps = app.pixelScale
        cw = ri(Double(max(sprites.frameW, sprites.w)) * 1.8)
        ch = ri(Double(max(sprites.frameH, sprites.h)) * 1.7)
        if let lib = CatLibrary.current {
            // room for a two-cat scene
            cw = max(cw, ri(Double(lib.maxDuoW) * 1.08))
            ch = max(ch, ri(Double(lib.maxDuoH) * 1.3))
        }
        fx = Scaler.context(cw * ps, ch * ps)
        fxShown = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fxLayer.frame = CGRect(x: 0, y: 0, width: cw, height: ch)
        fxLayer.contents = nil
        fxLayer.isHidden = true
        CATransaction.commit()
        lastSig = Int.min
        lastLeft = Int.min
    }

    private func render() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shown.removeAll(keepingCapacity: true)

        let offset = ri(cat.x - anchorX)
        let sx = (cw - sprites.frameW) / 2 + offset + ri(cat.wiggle)
        let sy = ch - sprites.frameH
        let feet = ch - sprites.padBottomScaled
        // the cat's own sprite; it fades out while it is part of a two-cat scene
        let solo = cat.soloAlpha
        if solo > 0.001 && cat.fade < 1 {
            let f = cat.fade
            place(spriteLayers[0], sprites.get(cat.prevRow, cat.prevCol, cat.prevFaceLeft), sx, sy, solo * min(1, 2 * (1 - f)))
            place(spriteLayers[1], sprites.get(cat.row, cat.col, cat.faceLeft), sx, sy, solo * min(1, 2 * f))
        } else {
            place(spriteLayers[0], nil, 0, 0, 0)
            place(spriteLayers[1], solo > 0.001 ? sprites.get(cat.row, cat.col, cat.faceLeft) : nil, sx, sy, solo)
        }

        // the shared two-cat scene, shown by the left cat's window
        if let v = cat.duoView, let frame = v.frame {
            let duo = min(1, 3 * v.mix)   // the scene is solid early, the singles fade evenly under it
            let fw = frame.width / ps, fh = frame.height / ps
            let dx = (cw - fw) / 2, dy = feet - (fh - v.pad)
            if let prev = v.prev, v.prevFade < 1 {
                place(duoLayers[0], prev, dx, dy, duo * min(1, 2 * (1 - v.prevFade)))
                place(duoLayers[1], frame, dx, dy, duo * min(1, 2 * v.prevFade))
            } else {
                place(duoLayers[0], nil, 0, 0, 0)
                place(duoLayers[1], frame, dx, dy, duo)
            }
        } else {
            place(duoLayers[0], nil, 0, 0, 0)
            place(duoLayers[1], nil, 0, 0, 0)
        }

        // effects: drawn only while there are any
        if let g = fx, cat.bowl > 0 || !cat.particles.isEmpty || cat.bubble != nil {
            // redrawn only when something in it changes; moving particles at most ~33 times a second
            var h = ri(cat.bowl * 100)
            h = h &* 31 &+ ri(cat.bowlDX * 2)
            h = h &* 31 &+ offset
            if let b = cat.bubble {
                let t = cat.bubbleT, d = cat.bubbleDur
                h = h &* 31 &+ b.hashValue
                h = h &* 31 &+ Int(64 * max(0, min(1, min(t / 0.12, (d - t) / 0.3))))
                h = h &* 31 &+ Int(64 * min(1, t / 0.12))
            }
            let particlesDue = !cat.particles.isEmpty && last - fxDrawnAt >= 0.028
            if fxShown && h == fxSig && !particlesDue { CATransaction.commit(); return }
            fxSig = h
            fxDrawnAt = last
            g.saveGState()
            g.clear(CGRect(x: 0, y: 0, width: g.width, height: g.height))
            g.translateBy(x: 0, y: CGFloat(g.height))   // points, top-left origin, y down
            g.scaleBy(x: CGFloat(ps), y: -CGFloat(ps))
            g.interpolationQuality = .high
            g.setShouldAntialias(true)
            if cat.bowl > 0 { drawBowl(g, Double(cw) / 2 + Double(offset) + cat.bowlDX, Double(feet), cat.bowl) }
            let feetX = Double(cw) / 2 + Double(offset), feetY = Double(ch - sprites.padBottomScaled)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: true)
            for p in cat.particles { drawParticle(g, p, feetX, feetY) }
            if cat.bubble != nil { drawBubble(g, feetX, feetY) }
            NSGraphicsContext.restoreGraphicsState()
            g.restoreGState()
            fxLayer.contents = g.makeImage()
            fxLayer.isHidden = false
            fxShown = true
        } else if fxShown {
            fxSig = Int.min
            fxLayer.contents = nil
            fxLayer.isHidden = true
            fxShown = false
        }
        CATransaction.commit()
    }

    /// Shows a frame in a layer with its top-left at (x, y) points (nil or transparent hides the layer).
    private func place(_ layer: CALayer, _ f: Frame?, _ x: Int, _ y: Int, _ a: Double) {
        guard let f = f, a > 0.001 else {
            if !layer.isHidden { layer.isHidden = true; layer.contents = nil }
            return
        }
        let w = Double(f.width) / Double(ps), h = Double(f.height) / Double(ps)
        // layers have a bottom-left origin
        let r = CGRect(x: Double(x), y: Double(ch) - Double(y) - h, width: w, height: h)
        if layer.frame != r { layer.frame = r }
        if (layer.contents as AnyObject?) !== f.image { layer.contents = f.image }
        let o = Float(min(1, a))
        if layer.opacity != o { layer.opacity = o }
        if layer.isHidden { layer.isHidden = false }
        shown.append((f, x, y, min(1, a)))
    }

    private static func color(_ a: Int, _ r: Int, _ gr: Int, _ b: Int) -> CGColor {
        CGColor(srgbRed: CGFloat(r) / 255, green: CGFloat(gr) / 255, blue: CGFloat(b) / 255, alpha: CGFloat(max(0, min(255, a))) / 255)
    }

    /// A little food bowl standing on the floor at x.
    private func drawBowl(_ g: CGContext, _ x: Double, _ floor: Double, _ alpha: Double) {
        let a = Int(255 * min(1, alpha))
        let w = Double(sprites.w) * 0.26, h = w * 0.36
        g.saveGState()
        g.setShouldAntialias(true)
        let body = CGMutablePath()
        body.move(to: CGPoint(x: x - w / 2, y: floor - h))
        body.addLine(to: CGPoint(x: x + w / 2, y: floor - h))
        body.addLine(to: CGPoint(x: x + w * 0.36, y: floor))
        body.addLine(to: CGPoint(x: x - w * 0.36, y: floor))
        body.closeSubpath()
        g.addPath(body)
        g.setFillColor(CatWindow.color(a, 236, 150, 186))
        g.fillPath()
        g.addPath(body)
        g.setStrokeColor(CatWindow.color(a, 176, 98, 140))
        g.setLineWidth(max(1, w * 0.03))
        g.strokePath()
        g.setFillColor(CatWindow.color(a, 160, 104, 60))
        g.fillEllipse(in: CGRect(x: x - w * 0.42, y: floor - h * 1.32, width: w * 0.84, height: h * 0.62))
        g.setStrokeColor(CatWindow.color(a, 255, 214, 230))
        g.setLineWidth(max(1, w * 0.05))
        g.move(to: CGPoint(x: x - w / 2, y: floor - h))
        g.addLine(to: CGPoint(x: x + w / 2, y: floor - h))
        g.strokePath()
        g.restoreGState()
    }

    private func drawParticle(_ g: CGContext, _ p: Particle, _ fx: Double, _ fy: Double) {
        let x = fx + p.x, y = fy + p.y, s = p.size
        let t = p.life / p.maxLife
        let a = Int(255 * min(1, min(t * 6, (1 - t) * 2.5)))
        if a <= 0 { return }
        switch p.kind {
        case .heart:
            let pulse = 1 + 0.12 * sin(p.life * 9 + p.phase)
            let path = CatWindow.heartPath(x, y, s * pulse)
            g.addPath(path)
            g.setStrokeColor(CatWindow.color(a, 255, 255, 255))
            g.setLineWidth(max(1, s * 0.18))
            g.strokePath()
            g.addPath(path)
            g.setFillColor(CatWindow.color(a, 255, 112, 160))
            g.fillPath()
        case .z:
            // the letter's outline is made once and scaled (making fonts at ever-changing sizes is slow)
            let size = s * (0.7 + 0.6 * t)
            let em = size * 1.6, k = em / CatWindow.zEm
            g.saveGState()
            g.translateBy(x: x - size * 0.5, y: y - size + CatWindow.zAscent * k)
            g.scaleBy(x: k, y: -k)   // glyph outlines are y-up
            g.setLineJoin(.round)
            g.addPath(CatWindow.zPath)
            g.setStrokeColor(CatWindow.color(a, 255, 255, 255))
            g.setLineWidth(max(1.5, size * 0.22) / k)
            g.strokePath()
            g.addPath(CatWindow.zPath)
            g.setFillColor(CatWindow.color(a, 140, 120, 200))
            g.fillPath()
            g.restoreGState()
        case .spark:
            g.setFillColor(CatWindow.color(a, 255, 214, 90))
            g.fillEllipse(in: CGRect(x: x - s / 2, y: y - s / 2, width: s, height: s))
        }
    }

    /// The "z" of the sleeping cats' Zzz: its outline at a 100-point bold system font, and that font's ascent.
    private static let zEm = 100.0
    private static let zFont = NSFont.systemFont(ofSize: CGFloat(zEm), weight: .bold) as CTFont
    private static let zAscent = Double(CTFontGetAscent(zFont))
    private static let zPath: CGPath = {
        var ch: UniChar = 0x7A   // "z"
        var glyph: CGGlyph = 0
        CTFontGetGlyphsForCharacters(zFont, &ch, &glyph, 1)
        return CTFontCreatePathForGlyph(zFont, glyph, nil) ?? CGMutablePath()
    }()

    /// Speech-bubble fonts, by size in half points.
    private static var bubbleFonts: [Int: NSFont] = [:]
    private static func bubbleFont(_ size: Double) -> NSFont {
        let key = Int((size * 2).rounded())
        if let f = bubbleFonts[key] { return f }
        if bubbleFonts.count > 64 { bubbleFonts.removeAll() }
        let f = NSFont.systemFont(ofSize: CGFloat(key) / 2, weight: .semibold)
        bubbleFonts[key] = f
        return f
    }

    private static func heartPath(_ cx: Double, _ cy: Double, _ s: Double) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: cx, y: cy + s * 0.55))
        p.addCurve(to: CGPoint(x: cx, y: cy - s * 0.4),
                   control1: CGPoint(x: cx - s * 1.1, y: cy - s * 0.15), control2: CGPoint(x: cx - s * 0.55, y: cy - s * 0.95))
        p.addCurve(to: CGPoint(x: cx, y: cy + s * 0.55),
                   control1: CGPoint(x: cx + s * 0.55, y: cy - s * 0.95), control2: CGPoint(x: cx + s * 1.1, y: cy - s * 0.15))
        p.closeSubpath()
        return p
    }

    private func drawBubble(_ g: CGContext, _ fx: Double, _ fy: Double) {
        guard let text = cat.bubble else { return }
        let t = cat.bubbleT, d = cat.bubbleDur
        let k = min(1, min(t / 0.12, (d - t) / 0.3))
        if k <= 0 { return }
        let a = Int(255 * k)
        let pop = 0.85 + 0.15 * min(1, t / 0.12)
        let fontPx = max(10, Double(sprites.w) * 0.105) * pop
        let font = CatWindow.bubbleFont(fontPx)
        let str = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: NSColor(cgColor: CatWindow.color(a, 92, 70, 120)) ?? .black,
        ])
        let ts = str.size()
        let padX = fontPx * 0.55, padY = fontPx * 0.32
        let bw = Double(ts.width) + padX * 2, bh = Double(ts.height) + padY * 2
        let head = cat.head()
        let hx = fx + head.x, hy = fy + head.y
        let tail = fontPx * 0.45
        let bx = max(2, min(Double(cw) - bw - 2, hx - bw / 2))
        let by = max(1, hy - bh - tail - 2)
        let r = min(bh / 2, fontPx * 0.6)
        let tx = max(bx + r, min(bx + bw - r, hx))

        let path = CGMutablePath()
        path.move(to: CGPoint(x: bx + r, y: by))
        path.addArc(tangent1End: CGPoint(x: bx + bw, y: by), tangent2End: CGPoint(x: bx + bw, y: by + bh), radius: r)
        path.addArc(tangent1End: CGPoint(x: bx + bw, y: by + bh), tangent2End: CGPoint(x: bx, y: by + bh), radius: r)
        path.addLine(to: CGPoint(x: tx + tail * 0.5, y: by + bh))
        path.addLine(to: CGPoint(x: tx, y: by + bh + tail))
        path.addLine(to: CGPoint(x: tx - tail * 0.5, y: by + bh))
        path.addArc(tangent1End: CGPoint(x: bx, y: by + bh), tangent2End: CGPoint(x: bx, y: by), radius: r)
        path.addArc(tangent1End: CGPoint(x: bx, y: by), tangent2End: CGPoint(x: bx + bw, y: by), radius: r)
        path.closeSubpath()
        g.addPath(path)
        g.setFillColor(CatWindow.color(Int(Double(a) * 0.94), 255, 255, 255))
        g.fillPath()
        g.addPath(path)
        g.setStrokeColor(CatWindow.color(a, 176, 150, 205))
        g.setLineWidth(max(1, fontPx * 0.09))
        g.strokePath()
        str.draw(at: NSPoint(x: bx + padX, y: by + padY))
    }

    private func present() {
        let left = windowLeft, top = windowTop
        let frame = NSRect(x: Double(left), y: World.primaryHeight - Double(top) - Double(ch), width: Double(cw), height: Double(ch))
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        if alpha != lastAlpha { panel.alphaValue = CGFloat(alpha) }
        lastLeft = left; lastTop = top; lastAlpha = alpha
    }

    /// This window's picture, put together (for --snapshot).
    private func composite() -> CGImage? {
        guard let g = Scaler.context(cw * ps, ch * ps) else { return nil }
        for s in shown {
            g.setAlpha(CGFloat(s.a))
            g.draw(s.frame.image, in: CGRect(x: s.x * ps, y: (ch - s.y) * ps - s.frame.height, width: s.frame.width, height: s.frame.height))
        }
        g.setAlpha(1)
        if fxShown, let img = fx?.makeImage() { g.draw(img, in: CGRect(x: 0, y: 0, width: g.width, height: g.height)) }
        return g.makeImage()
    }

    private func saveSnapshot(_ dir: String) {
        guard let img = composite() else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let name = String(format: "%05d_%@_%d_%d.png", snapNo, kind.key, lastLeft, lastTop)
        snapNo += 1
        let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, img, nil)
        CGImageDestinationFinalize(dest)
    }

    // =====================================================================
    // Control from the app (menu, settings)
    // =====================================================================
    /// Re-scales the sprites after the size setting (or the screens) changed.
    func rebuild() {
        sprites.build(unit: app.unit, pixelScale: app.pixelScale)
        createCanvas()
    }

    /// This cat's sheet changed on disk: swap in the new frames, keep the cat where it is.
    func setKind(_ k: CatKind) {
        kind = k
        panel.title = "Desktop Cat - " + k.name
        sprites = Sprites(k.sheet, unit: app.unit, pixelScale: app.pixelScale)
        cat.setKind(k, sprites)
        createCanvas()
    }

    func close() {
        cat.dispose()
        view.owner = nil
        panel.orderOut(nil)
        panel.close()
    }
}
