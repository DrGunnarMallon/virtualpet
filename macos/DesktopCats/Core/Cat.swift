import Foundation

enum Posture: CustomStringConvertible {
    case any, standing, sitting, lying, back
    var description: String {
        switch self {
        case .any: return "Any"
        case .standing: return "Standing"
        case .sitting: return "Sitting"
        case .lying: return "Lying"
        case .back: return "Back"
        }
    }
}

enum ParticleKind { case heart, z, spark }

final class Particle {
    var kind = ParticleKind.heart
    var x = 0.0, y = 0.0, vx = 0.0, vy = 0.0, life = 0.0, maxLife = 1.0, size = 1.0, phase = 0.0
}

/// The cat: position, physics, animation state and behaviour planning.
/// Coordinates are global screen points (top-left origin); (x, y) is the point between the cat's feet.
final class Cat {
    let s: Settings
    private(set) var sp: Sprites

    // ---------- physical state ----------
    var x = 0.0, y = 0.0, vx = 0.0, vy = 0.0
    var faceLeft = false
    var airborne = false
    var dragging = false
    var onLedge = false
    var ledge = Ledge()
    var posture = Posture.standing
    var landed = false          // set for one step when touching ground
    var landSpeed = 0.0         // vertical speed at touchdown
    var curSpeed = 0.0
    private var airLedges: [Ledge] = []
    private var airExclude: WinID = 0
    private var ledgeCheckT = 0.0

    // ---------- animation ----------
    private(set) var row = 0
    private(set) var col = 0
    private var frames = [0]
    private var fps = 8.0, animT = 0.0
    private var loop = true
    private(set) var animDone = false
    private var animRateV = 1.0
    /// Playback speed multiplier (ignored while turning around, which always plays at full speed).
    var animRate: Double {
        get { animRateV }
        set { if !turning { animRateV = newValue } }
    }
    /// Playing the turn-around animation; faceLeft flips when it ends.
    private(set) var turning = false
    /// Hanging on a window's side (no ground, no gravity).
    var climbing = false
    /// Food bowl: opacity (0 = none) and horizontal offset from x.
    var bowl = 0.0, bowlDX = 0.0
    var wiggle = 0.0            // horizontal render offset (pre-pounce butt wiggle)

    // cross-fade between poses
    var prevRow = 0, prevCol = 0
    var prevFaceLeft = false
    var fade = 1.0              // 0..1, 1 = no fade in progress
    static let fadeTime = 0.16

    // ---------- effects ----------
    var particles: [Particle] = []
    var bubble: String?
    var bubbleT = 0.0, bubbleDur = 0.0

    // ---------- planning ----------
    var plan: [Step] = []
    private(set) var current: Step?

    // ---------- moods & senses ----------
    var energy = 0.8
    var cursor = DPoint()
    var cursorSpeed = 0.0, cursorStill = 0.0, userIdle = 0.0
    private var lastCursor = DPoint()
    var chaseInterest = 0.0, chaseCooldown = 8.0
    var petMeter = 0.0, petTime = 0.0, heartT = 0.0
    var petting = false
    var clickTimes: [Double] = []
    var time = 0.0
    var chatterT = 60.0

    private(set) var kind: CatKind
    /// All cats currently on screen (so they can find each other).
    static var all: [Cat] = []

    init(settings: Settings, sprites: Sprites, kind: CatKind) {
        s = settings; sp = sprites; self.kind = kind
        time = rand01() * 10            // so two cats don't act in lockstep
        chatterT = 40 + rand01() * 120
        Cat.all.append(self)
    }

    /// The cat's sheet was replaced (or reloaded): keep everything else.
    func setKind(_ kind: CatKind, _ sprites: Sprites) {
        self.kind = kind; sp = sprites
        turning = false; fade = 1
        if !sp.has(row) || col >= sp.frames(row) { setFrameDirect(Anim.idle, 0) }
    }

    func dispose() {
        duo?.cancel(self)
        Cat.all.removeAll { $0 === self }
    }

    // ---------- two-cat interactions ----------
    /// The interaction this cat is part of, if any.
    var duo: Interaction?
    /// Set on the cat whose window currently shows the shared two-cat animation.
    var duoView: DuoView?
    /// Opacity of this cat's own sprite (lowered while it is part of a two-cat animation).
    var soloAlpha = 1.0

    /// Energy-level setting combined with this cat's own temperament.
    var act: Double { s.activity * kind.pep }

    // ---------- size-relative constants ----------
    var w: Double { Double(sp.w) }
    static let walkCycle = 0.8, runCycle = 0.5
    var h: Double { Double(sp.h) }
    var bodyHalf: Double { w * 0.36 }
    var gravity: Double { h * 24 }
    var walkSpeed: Double { w * 0.72 }
    var runSpeed: Double { w * 2.6 }

    // =====================================================================
    // Animation
    // =====================================================================
    func play(_ row: Int, _ seq: [Int], _ framesPerSec: Double, _ looping: Bool, fade: Bool = true) {
        if turning {
            if row == Anim.walk || row == Anim.run { return }   // finish turning around first
            turning = false
        }
        if row == self.row && seq == frames && looping && loop { fps = framesPerSec; return }
        if fade { beginFade() }
        self.row = row; frames = seq; fps = framesPerSec; loop = looping
        animT = 0; animDone = false; animRateV = 1
        col = frames[0]
    }

    func hold(_ row: Int, _ col: Int, fade: Bool = true) {
        turning = false
        if self.row == row && self.col == col && frames.count == 1 { return }
        if fade { beginFade() }
        self.row = row; self.col = col; frames = [col]; loop = false; animDone = true; animT = 0
    }

    func setFrameDirect(_ row: Int, _ col: Int) {
        turning = false; self.row = row; self.col = col; frames = [col]; loop = false; animDone = true
    }

    private func beginFade() {
        if fade < 1 { return }   // keep the original source of an ongoing fade
        prevRow = row; prevCol = col; prevFaceLeft = faceLeft; fade = 0
    }

    func face(_ left: Bool) {
        if left == faceLeft { return }
        beginFade()
        faceLeft = left
    }

    func faceToward(_ tx: Double) { if abs(tx - x) > 4 { face(tx < x) } }

    private func tickAnim(_ dt: Double) {
        if fade < 1 { fade = min(1, fade + dt / Cat.fadeTime) }
        if turning && animDone {
            // the last turn frame faces the other way: flip without a cross-fade and stand there
            turning = false
            faceLeft = !faceLeft
            hold(Anim.walk, 0, fade: false)
            return
        }
        if frames.count <= 1 { return }
        animT += dt * fps * animRateV
        var i = ti(animT)
        if loop { i %= frames.count }
        else if i >= frames.count { i = frames.count - 1; animDone = true }
        col = frames[max(0, i)]
    }

    /// Frames in a row of this cat's sheet (0 if the sheet doesn't have it).
    func n(_ row: Int) -> Int { sp.frames(row) }

    /// Loops a whole row, one cycle every `cycle` seconds.
    func loopRow(_ row: Int, _ cycle: Double, fade: Bool = true) {
        let n = max(1, self.n(row))
        play(row, Seq.all(n), Double(n) / cycle, true, fade: fade)
    }

    /// Plays a sequence once, taking `seconds`.
    func once(_ row: Int, _ seq: [Int], _ seconds: Double, fade: Bool = true) {
        play(row, seq, Double(seq.count) / max(0.05, seconds), false, fade: fade)
    }

    /// Jump row frame at a fraction of the row (0 = crouch, ~0.5 = falling, 1 = landed).
    func jumpFrame(_ f: Double) -> Int { Seq.at(n(Anim.jump), f) }
    var landSeq: [Int] { Seq.spans(n(Anim.jump), 0.625, 1) }

    /// Turns around on the spot using the turn animation (if the sheet has one).
    private func startTurn() -> Bool {
        if !sp.has(Anim.turn) || airborne || climbing || posture != .standing || fade < 1 { return false }
        let n = self.n(Anim.turn)
        // the row turns from right to left; mirrored it turns from left to right
        play(Anim.turn, sp.turnStartsRight ? Seq.all(n) : Seq.rev(n), Double(n) / 0.42, false, fade: false)
        turning = true
        return true
    }

    // =====================================================================
    // Effects
    // =====================================================================
    func say(_ text: String, _ seconds: Double = 2.2) {
        if !s.showBubbles { return }
        bubble = text; bubbleT = 0; bubbleDur = seconds
    }

    /// Head position relative to the feet point, from the current frame's opaque bounds.
    func head() -> (x: Double, y: Double) {
        if let v = duoView { return (v.heartX - x, -h * 0.62) }
        let b = sp.bounds(row, col, faceLeft)
        let fx = -Double(sp.frameW) / 2.0, fy = -Double(sp.frameH - sp.padBottomScaled)
        let hx: Double
        if row == Anim.idle || row == Anim.play || row == Anim.sleep || row == Anim.climb || row == Anim.turn {
            hx = Double(b.left) + Double(b.width) * 0.5
        } else if row == Anim.stretch {
            hx = faceLeft ? Double(b.left) + Double(b.width) * 0.22 : Double(b.right) - Double(b.width) * 0.22
        } else {
            hx = faceLeft ? Double(b.left) + Double(b.width) * 0.2 : Double(b.right) - Double(b.width) * 0.2
        }
        return (fx + hx, fy + Double(b.top))
    }

    func spawnHeart() {
        if !s.showBubbles { return }
        let hd = head()
        let p = Particle()
        p.kind = .heart
        p.x = hd.x + (rand01() - 0.5) * w * 0.3; p.y = hd.y + h * 0.05
        p.vx = (rand01() - 0.5) * w * 0.25; p.vy = -h * (0.45 + rand01() * 0.25)
        p.maxLife = 1.5; p.size = w * (0.09 + rand01() * 0.05); p.phase = rand01() * 6
        particles.append(p)
    }

    func spawnZ() {
        if !s.showBubbles { return }
        let hd = head()
        let dir = faceLeft ? -1.0 : 1.0
        let p = Particle()
        p.kind = .z
        p.x = hd.x + dir * w * 0.04; p.y = hd.y + h * 0.02
        p.vx = dir * w * 0.12; p.vy = -h * 0.22; p.maxLife = 2.6; p.size = w * 0.11; p.phase = rand01() * 6
        particles.append(p)
    }

    func spawnSparks(_ count: Int) {
        if !s.showBubbles { return }
        let hd = head()
        for _ in 0..<count {
            let a = -Double.pi / 2 + (rand01() - 0.5) * 2.2
            let v = h * (0.6 + rand01() * 0.5)
            let p = Particle()
            p.kind = .spark
            p.x = hd.x; p.y = hd.y; p.vx = cos(a) * v; p.vy = sin(a) * v
            p.maxLife = 0.6; p.size = w * 0.05
            particles.append(p)
        }
    }

    private func tickEffects(_ dt: Double) {
        var i = particles.count - 1
        while i >= 0 {
            let p = particles[i]
            p.life += dt
            if p.life >= p.maxLife { particles.remove(at: i); i -= 1; continue }
            p.x += (p.vx + (p.kind == .z ? sin(p.life * 3 + p.phase) * w * 0.08 : 0)) * dt
            p.y += p.vy * dt
            if p.kind == .heart { p.vx *= pow(0.3, dt) }
            if p.kind == .spark { p.vy += h * 2 * dt }
            i -= 1
        }
        if bubble != nil {
            bubbleT += dt
            if bubbleT >= bubbleDur { bubble = nil }
        }
    }

    var hasEffects: Bool {
        !particles.isEmpty || bubble != nil || fade < 1 || wiggle != 0 || duo != nil || duoView != nil || soloAlpha < 1 || bowl > 0
    }

    // =====================================================================
    // Surfaces & movement
    // =====================================================================
    func floorAt(_ fx: Double, _ fy: Double) -> Double { Double(World.floor(fx, fy).y) }

    /// The floor the cat is standing on (or over).
    var ground: Floor { World.floor(x, y) }

    /// Horizontal range the cat can walk on its current surface.
    func range() -> (min: Double, max: Double) {
        if onLedge {
            let m = min(bodyHalf * 0.7, Double(ledge.right - ledge.left) / 2.0 - 1)
            return (Double(ledge.left) + m, Double(ledge.right) - m)
        }
        // this stretch of floor (the Dock's ends are steps: cats hop up and down them on purpose)...
        let f = ground
        var L = f.left, R = f.right
        // ...and on across neighbouring screens whose floor is at the same height or lower
        var sc = f.screen
        for _ in 0..<6 {
            guard let n = World.floorBeyond(Double(R + 1), y, from: sc) else { break }
            if Double(n.y) < y - 1 || n.left > R + 1 { break }
            R = n.right; sc = n.screen
        }
        sc = f.screen
        for _ in 0..<6 {
            guard let n = World.floorBeyond(Double(L - 1), y, from: sc) else { break }
            if Double(n.y) < y - 1 || n.right < L - 1 { break }
            L = n.left; sc = n.screen
        }
        var mn = Double(L) + bodyHalf, mx = Double(R) - bodyHalf
        if mn > mx { mn = Double(L + R) / 2.0; mx = mn }
        return (mn, mx)
    }

    func clampToRange(_ v: Double) -> Double {
        let r = range()
        return max(r.min, min(r.max, v))
    }

    /// Walks/runs toward tx with smooth acceleration. Returns true on arrival (or at a wall).
    func moveToward(_ target: Double, _ speed: Double, _ dt: Double) -> Bool {
        let tx = clampToRange(target)
        let dx = tx - x
        if abs(dx) < 1.5 { curSpeed = 0; return true }
        let dir = Double(sgn(dx))
        let wantLeft = dir < 0
        if turning { return false }
        if wantLeft != faceLeft {
            // a proper turn when starting off or going slowly; a quick flip mid-run
            if curSpeed < speed * 0.5 && abs(dx) > w * 0.4 && startTurn() { curSpeed = 0; return false }
            face(wantLeft); curSpeed *= 0.25
        }

        let accel = speed * 3.2
        let stopDist = curSpeed * curSpeed / (2 * accel)
        let tgt = abs(dx) <= stopDist ? max(speed * 0.22, (2 * accel * abs(dx)).squareRoot()) : speed
        if curSpeed < tgt { curSpeed = min(tgt, curSpeed + accel * dt) }
        else { curSpeed = max(tgt, curSpeed - accel * 1.5 * dt) }

        let step = min(abs(dx), curSpeed * dt)
        x += dir * step
        return abs(tx - x) < 1.5
    }

    /// Leaves the ground with the given velocity.
    func launch(_ lvx: Double, _ lvy: Double, _ exclude: WinID) {
        airborne = true; landed = false
        vx = lvx; vy = lvy
        airExclude = exclude
        onLedge = false
        airLedges = s.climbWindows ? World.findLedges(ti(h * 0.7)) : []
        curSpeed = 0
    }

    func startFall(_ exclude: Bool = false) {
        let ex = exclude && onLedge ? ledge.win : 0
        launch(vx, max(vy, 0), ex)
        run(FallStep(), SitStep(2 + rand01() * 3))
    }

    private func tickPhysics(_ dt: Double) {
        let prevX = x, prevY = y
        vy = min(vy + gravity * dt, h * 40)
        x += vx * dt
        y += vy * dt

        let a = World.nearestArea(x, min(y, prevY) - 2)
        if x < Double(a.left) + bodyHalf && vx <= 0 { x = Double(a.left) + bodyHalf; vx = abs(vx) * 0.35 }
        else if x > Double(a.right) - bodyHalf && vx >= 0 { x = Double(a.right) - bodyHalf; vx = -abs(vx) * 0.35 }
        if y - h * 0.6 < Double(a.top) && vy < 0 { y = Double(a.top) + h * 0.6; vy = 0 }

        if vy <= 0 { return }
        for l in airLedges {
            if l.win == airExclude { continue }
            if prevY <= Double(l.top) + 1 && y >= Double(l.top) && x >= Double(l.left) + bodyHalf * 0.4 && x <= Double(l.right) - bodyHalf * 0.4 {
                var fresh = l
                if World.refresh(&fresh, ti(h * 0.6)) && abs(fresh.top - l.top) < 4 && World.edgeVisible(l.win, ti(x), fresh.top) {
                    touchdown(Double(fresh.top))
                    onLedge = true; ledge = fresh
                    return
                }
            }
        }
        let fl = floorAt(x, min(prevY, y))
        if y >= fl {
            if prevY <= fl + 1 { touchdown(fl); return }
            // moved sideways into a step while below its top (the side of the Dock): bounce off it
            x = prevX; vx = -vx * 0.3
            let back = floorAt(x, min(prevY, y))
            if y >= back { touchdown(back) }
        }
    }

    private func touchdown(_ ty: Double) {
        landSpeed = vy
        y = ty; vx = 0; vy = 0; airborne = false; landed = true; onLedge = false
    }

    private func tickGround(_ dt: Double) {
        if onLedge {
            let oldLeft = ledge.rawLeft
            if !World.refresh(&ledge, ti(h * 0.6)) { startFall(true); return }
            x += Double(ledge.rawLeft - oldLeft)          // ride along when the window is moved
            y = Double(ledge.top)
            if x < Double(ledge.left) - bodyHalf * 0.3 || x > Double(ledge.right) + bodyHalf * 0.3 { startFall(true); return }
            x = max(Double(ledge.left), min(Double(ledge.right), x))
            ledgeCheckT += dt
            if ledgeCheckT > 0.35 {
                ledgeCheckT = 0
                if !World.edgeVisible(ledge.win, ti(x), ledge.top) { startFall(true); return }
            }
            return
        }
        let f = floorAt(x, y)
        if f > y + 3 { startFall(); return }    // floor dropped away (walked off a screen, the Dock hid)
        if f < y { y = f }                      // floor rose (the Dock appeared)
    }

    // =====================================================================
    // Main update
    // =====================================================================
    func update(_ dt: Double, _ cursorPos: DPoint) {
        time += dt
        senseCursor(dt, cursorPos)

        if dragging || climbing { /* position driven by the mouse / the climb */ }
        else if airborne { tickPhysics(dt) }
        else { tickGround(dt) }

        // moods
        if current is SleepStep { energy = min(1, energy + dt / 70) }
        else if posture == .standing { energy = max(0, energy - dt / 300 * act) }
        else { energy = max(0, energy - dt / 1100) }
        if chaseCooldown > 0 { chaseCooldown -= dt }

        tickPetting(dt)
        tickChaseTrigger(dt)
        tickChatter(dt)

        // behaviour
        if current == nil {
            if plan.isEmpty { decide() }
            let next = plan.removeFirst()
            current = next
            if CatWindow.snapshotDir != nil { devLog(String(describing: type(of: next))) }
            next.begin(self)
            if next.result != .any { posture = next.result }
        }
        if let cur = current, cur.tick(self, dt) {
            cur.end(self)
            if current === cur { current = nil }
        }
        landed = false

        tickAnim(dt)
        tickEffects(dt)
    }

    /// Developer aid (--snapshot): records what each cat does next to the snapshots.
    func devLog(_ what: String) {
        guard let dir = CatWindow.snapshotDir else { return }
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.S"
        let line = "\(f.string(from: Date())) \(kind.key) \(what) x=\(ri(x)) y=\(ri(y))\n"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let url = URL(fileURLWithPath: dir).appendingPathComponent("steps.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func senseCursor(_ dt: Double, _ c: DPoint) {
        cursor = c
        let dx = c.x - lastCursor.x, dy = c.y - lastCursor.y
        let d = (dx * dx + dy * dy).squareRoot()
        let inst = dt > 0 ? d / dt : 0
        cursorSpeed += (inst - cursorSpeed) * min(1, dt * 8)
        if d > 2 { cursorStill = 0; userIdle = 0 } else { cursorStill += dt; userIdle += dt }
        lastCursor = c
    }

    // =====================================================================
    // Plan management
    // =====================================================================
    /// Replaces the current plan with these steps (adding posture transitions).
    func run(_ steps: Step...) { runSteps(steps) }

    func runSteps(_ steps: [Step]) {
        duo?.cancel(self)   // anything else we're told to do ends an interaction
        runDuo(steps)
    }

    /// Replaces the plan without cancelling the current interaction (used by the interaction itself).
    func runDuo(_ steps: [Step]) {
        if let cur = current { current = nil; cur.end(self) }
        plan.removeAll()
        enqueue(posture, steps)
    }

    /// Appends steps after the current one.
    func then(_ steps: Step...) {
        var p = posture
        if let cur = current, cur.result != .any { p = cur.result }
        for st in plan where st.result != .any { p = st.result }
        enqueue(p, steps)
    }

    private func enqueue(_ start: Posture, _ steps: [Step]) {
        var p = start
        for st in steps {
            if st.need != .any && st.need != p {
                for t in Cat.transition(p, st.need) { plan.append(t); if t.result != .any { p = t.result } }
            }
            plan.append(st)
            if st.result != .any { p = st.result }
        }
    }

    private static func transition(_ from: Posture, _ to: Posture) -> [Step] {
        switch to {
        case .standing:
            if from == .sitting { return [StandUpStep()] }
            if from == .lying { return [StretchStep()] }
            if from == .back { return [SitStep(0.5), StandUpStep()] }
        case .sitting:
            if from == .standing { return [SitDownStep()] }
        case .lying:
            if from == .standing { return [SitDownStep()] }
        default: break
        }
        return []
    }

    var busy: Bool { airborne || dragging || climbing }
}

/// One unit of behaviour. tick returns true when finished.
class Step {
    var need = Posture.any
    var result = Posture.any
    /// May autonomous triggers (cursor chasing, petting) interrupt this step?
    var interruptible = true
    var t = 0.0
    func begin(_ c: Cat) {}
    final func tick(_ c: Cat, _ dt: Double) -> Bool { t += dt; return update(c, dt) }
    func update(_ c: Cat, _ dt: Double) -> Bool { true }
    func end(_ c: Cat) {}
}
