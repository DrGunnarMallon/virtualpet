import Foundation

struct Vec {
    var x: Double, y: Double
}

// =========================================================================
// Steps
// =========================================================================

/// Sitting, facing the viewer, with little blinks, breaths and ear twitches.
final class SitStep: Step {
    private var dur: Double, nextMicro = 0.0
    private var inMicro = false
    private let sayText: String?

    init(_ seconds: Double, _ say: String? = nil) {
        dur = seconds; sayText = say
        super.init()
        need = .sitting; result = .sitting
    }

    func extend(_ s: Double) { dur = max(dur, t + s) }

    override func begin(_ c: Cat) {
        c.hold(Anim.idle, 0)
        nextMicro = 0.8 + rand01() * 2.5
        if let s = sayText { c.say(s) }
    }

    override func update(_ c: Cat, _ dt: Double) -> Bool {
        if inMicro {
            if c.animDone { c.hold(Anim.idle, 0, fade: false); inMicro = false; nextMicro = t + 1.2 + rand01() * 3.5 }
        } else if t >= nextMicro {
            // the idle row: blinks, breaths, ear twitches, as drawn
            let n = c.n(Anim.idle)
            if n > 1 { c.once(Anim.idle, Seq.all(n), Double(n) / 10.0 * (0.8 + rand01() * 0.5), fade: false); inMicro = true }
            else { nextMicro = .greatestFiniteMagnitude }
        }
        return t >= dur
    }
}

final class SitDownStep: Step {
    override init() { super.init(); need = .standing; result = .sitting }
    override func begin(_ c: Cat) { c.once(Anim.sitDown, Seq.all(c.n(Anim.sitDown)), 0.7) }
    override func update(_ c: Cat, _ dt: Double) -> Bool { c.animDone }
}

final class StandUpStep: Step {
    override init() { super.init(); need = .sitting; result = .standing }
    override func begin(_ c: Cat) { c.once(Anim.sitDown, Seq.rev(c.n(Anim.sitDown)), 0.55) }
    override func update(_ c: Cat, _ dt: Double) -> Bool { c.animDone }
}

/// Walk or run to an x position on the current surface.
final class MoveStep: Step {
    private let target: (Cat) -> Double
    private let runs: Bool
    private let timeout: Double

    convenience init(_ x: Double, _ run: Bool, _ timeout: Double = 20) {
        self.init(target: { _ in x }, run, timeout)
    }

    init(target: @escaping (Cat) -> Double, _ run: Bool, _ timeout: Double = 20) {
        self.target = target; runs = run; self.timeout = timeout
        super.init()
        need = .standing; result = .standing
    }

    override func update(_ c: Cat, _ dt: Double) -> Bool {
        let speed = runs ? c.runSpeed : c.walkSpeed
        let arrived = c.moveToward(target(c), speed, dt)
        if runs { c.loopRow(Anim.run, Cat.runCycle) } else { c.loopRow(Anim.walk, Cat.walkCycle) }
        c.animRate = max(0.3, c.curSpeed / speed)
        return arrived || t > timeout
    }

    override func end(_ c: Cat) { c.curSpeed = 0 }
}

/// Curled up asleep, breathing slowly, little Zzz floating up.
final class SleepStep: Step {
    private var dur: Double, zT = 1.2
    init(_ seconds: Double) {
        dur = seconds
        super.init()
        need = .lying; result = .lying; interruptible = false
    }
    func extend(_ s: Double) { dur = max(dur, t + s) }
    override func begin(_ c: Cat) {
        let n = c.n(Anim.sleep)
        let s = Seq.pingPong(n)
        c.play(Anim.sleep, s, Double(s.count) / 5.5, true)   // slow breathing
    }
    override func update(_ c: Cat, _ dt: Double) -> Bool {
        zT -= dt
        if zT <= 0 && t > 1.5 { c.spawnZ(); zT = 1.4 + rand01() * 1.2 }
        return t >= dur
    }
}

final class StretchStep: Step {
    override init() { super.init(); result = .standing }
    override func begin(_ c: Cat) {
        let n = c.n(Anim.stretch)
        // hold the deepest part of the stretch for a moment
        let s = Seq.spans(n, 0, 0.56, 0.5, 0.56, 0.5, 0.56, 0.5, 0.56, 0.5, 1)
        c.once(Anim.stretch, s, 1.9)
    }
    override func update(_ c: Cat, _ dt: Double) -> Bool { c.animDone }
}

/// Rolling on its back, batting the air.
final class PlayStep: Step {
    private var dur: Double
    init(_ seconds: Double) { dur = seconds; super.init(); result = .back }
    func extend(_ s: Double) { dur = max(dur, t + s) }
    override func begin(_ c: Cat) { c.loopRow(Anim.play, 1.9) }
    override func update(_ c: Cat, _ dt: Double) -> Bool { t >= dur }
}

/// Crouch, leap with a computed velocity, fly, land.
class JumpStep: Step {
    private let velocity: (Cat) -> Vec?
    private let crouch: Double
    private let wiggle: Bool
    private let exclude: WinID
    var phase = 0   // 0 crouch, 1 air, 2 landing

    init(_ velocity: @escaping (Cat) -> Vec?, crouch: Double = 0.16, wiggle: Bool = false, exclude: WinID = 0) {
        self.velocity = velocity; self.crouch = crouch; self.wiggle = wiggle; self.exclude = exclude
        super.init()
        result = .standing; interruptible = false
    }

    override func begin(_ c: Cat) {
        c.curSpeed = 0
        c.hold(Anim.jump, 0)
    }

    override func update(_ c: Cat, _ dt: Double) -> Bool {
        switch phase {
        case 0:
            if wiggle { c.wiggle = sin(t * 38) * c.w * 0.014 }
            if t < crouch { return false }
            c.wiggle = 0
            guard let v = velocity(c) else { return true }
            if abs(v.x) > 1 { c.face(v.x < 0) }
            c.launch(v.x, v.y, exclude)
            phase = 1
            return false
        case 1:
            c.setAirFrame()
            if c.landed {
                c.once(Anim.jump, c.landSeq, c.landSpeed > c.h * 18 ? 0.42 : 0.28, fade: false)
                phase = 2
            }
            return false
        default:
            return c.animDone
        }
    }

    override func end(_ c: Cat) { c.wiggle = 0 }
}

/// Already airborne (dropped, pushed off a ledge): fall and land.
final class FallStep: JumpStep {
    init() { super.init({ _ in nil }) }
    override func begin(_ c: Cat) { phase = 1; c.setAirFrame() }
}

/// Turn to look toward a point (instant, with a cross-fade).
final class FaceStep: Step {
    private let x: Double
    init(_ x: Double) { self.x = x; super.init() }
    override func begin(_ c: Cat) { c.faceToward(x) }
    override func update(_ c: Cat, _ dt: Double) -> Bool { true }
}

/// Held by the mouse.
final class DraggedStep: Step {
    override init() { super.init(); result = .standing; interruptible = false }
    override func begin(_ c: Cat) { c.hold(Anim.jump, c.jumpFrame(0.25)) }
    override func update(_ c: Cat, _ dt: Double) -> Bool { !c.dragging }
}

/// Hunt the mouse cursor: run up to it, stalk with a butt-wiggle, pounce.
final class ChaseStep: Step {
    private enum P { case approach, stalk, air, land }
    private var p = P.approach
    private var pt = 0.0, stalkDur = 0.0, stuck = 0.0
    private var pounces = 0, maxPounces = 3
    private var hit = false

    override init() { super.init(); need = .standing; result = .standing; interruptible = false }

    override func begin(_ c: Cat) { maxPounces = 2 + randInt(3); go(.approach) }

    private func go(_ np: P) {
        p = np; pt = 0
        if np == .stalk { stalkDur = 0.45 + rand01() * 0.9 }
    }

    override func update(_ c: Cat, _ dt: Double) -> Bool {
        pt += dt
        let dx = c.cursor.x - c.x, dy = c.y - c.cursor.y
        let reachableY = dy > -c.h * 0.8 && dy < c.h * 5
        switch p {
        case .approach:
            if t > 16 || !c.s.chaseMouse { return true }
            let adx = abs(dx)
            let run = adx > c.w * 2.2
            let speed = run ? c.runSpeed : c.walkSpeed * 1.5
            let arrived = c.moveToward(c.cursor.x - Double(sgn(dx)) * c.w * 0.95, speed, dt)
            if run || c.curSpeed > c.walkSpeed * 1.6 { c.loopRow(Anim.run, Cat.runCycle) }
            else { c.loopRow(Anim.walk, Cat.walkCycle * 0.75) }
            c.animRate = max(0.35, c.curSpeed / speed)
            if adx < c.w * 1.9 && reachableY {
                stuck = 0
                if c.cursorStill > 0.25 || pt > 1.0 { go(.stalk) }
            } else if arrived {
                // can't get there (too high, or past a wall): stand and stare a bit, then lose interest
                c.hold(Anim.walk, 0)
                stuck += dt
                if stuck > 2.5 { return true }
            }
        case .stalk:
            c.curSpeed = 0
            c.hold(Anim.jump, 0)
            c.faceToward(c.cursor.x)
            c.wiggle = sin(pt * 40) * c.w * 0.016
            if abs(dx) > c.w * 3.2 || !reachableY { c.wiggle = 0; go(.approach); break }
            if pt > stalkDur {
                c.wiggle = 0
                let g = c.gravity
                let hh = max(c.h * 0.35, min(c.h * 5, dy - c.h * 0.3))
                let vy = -(2 * g * hh).squareRoot()
                let ta = -vy / g
                let vx = max(-c.runSpeed * 1.6, min(c.runSpeed * 1.6, dx / (ta * 1.05)))
                c.face(vx < 0)
                c.launch(vx, vy, 0)
                go(.air)
            }
        case .air:
            c.setAirFrame()
            if c.cursorInPaws { hit = true }
            if c.landed { c.once(Anim.jump, c.landSeq, 0.28, fade: false); go(.land) }
        case .land:
            if !c.animDone { break }
            pounces += 1
            if pounces >= maxPounces || !c.s.chaseMouse {
                if hit || rand01() < 0.4 { c.say("Got it!", 1.4); c.then(PlayStep(2 + rand01() * 2), SitStep(3)) }
                else { c.then(SitStep(3 + rand01() * 3)) }
                return true
            }
            go(.approach)
        }
        return false
    }

    override func end(_ c: Cat) { c.wiggle = 0 }
}

/// Something a cat can climb: a window's left or right side (from outside the window, or in front of it
/// along its inner border), or the edge up to a neighbouring screen whose floor is higher.
final class ClimbTarget {
    var isWindow = false
    var window = Ledge()
    var leftEdge = false     // window: its left side (otherwise its right side)
    var inside = false       // window: climbing in front of the window, along the inside of its border
    var monitor = MonitorEdge()
    /// Just a wall (screen edge, window side): climb up to stopY, cling a moment, come back down.
    var excursion = false
    var stopY = 0.0          // excursion: where the feet stop going up

    static func onWindow(_ l: Ledge, _ leftEdge: Bool, _ inside: Bool) -> ClimbTarget {
        let t = ClimbTarget(); t.isWindow = true; t.window = l; t.leftEdge = leftEdge; t.inside = inside
        return t
    }
    static func onMonitor(_ m: MonitorEdge) -> ClimbTarget { let t = ClimbTarget(); t.monitor = m; return t }
    static func onWall(_ w: Wall, _ stopY: Double) -> ClimbTarget {
        let t = ClimbTarget(); t.excursion = true; t.stopY = stopY
        t.monitor = MonitorEdge(x: Double(w.x), wallOnRight: w.onRight)
        return t
    }

    /// Is the surface on the cat's right while it climbs?
    var wallOnRight: Bool { isWindow ? (leftEdge != inside) : monitor.wallOnRight }
    var edgeX: Double { isWindow ? Double(leftEdge ? window.rawLeft : window.rawRight) : monitor.x }
    var topY: Double { isWindow ? Double(window.top) : (excursion ? -Double.greatestFiniteMagnitude : monitor.topY) }

    /// The cat's x while climbing (so its paws touch the edge).
    func climbX(_ c: Cat) -> Double { edgeX + ClimbStep.offsetFromEdge(c, wallOnRight) }

    /// Re-reads a window's position; false if it is gone, minimized, zoomed...
    func refresh(_ c: Cat) -> Bool { !isWindow || World.refresh(&window, ti(c.h * 0.6)) }
}

/// Climbs up a window side or a screen edge, then pulls itself up on top. Starts on the ground next to the
/// edge, or (with a cling height) leaps at the edge first and grabs on part-way up.
final class ClimbStep: Step {
    private let tg: ClimbTarget
    private let clingY: Double   // NaN: climb from where the cat stands
    private enum P { case crouch, leap, climb, cling, down, land, fall }
    private var p = P.climb
    private var pt = 0.0, x0 = 0.0, y0 = 0.0, vx = 0.0, vy = 0.0, flight = 0.0, speed = 1.0, floorY = 0.0, clingFor = 0.0

    init(_ target: ClimbTarget, clingY: Double = .nan) {
        tg = target; self.clingY = clingY
        super.init()
        need = .standing; result = .standing; interruptible = false
    }

    /// Where x has to be, relative to the edge, for the climbing paws to touch it.
    static func offsetFromEdge(_ c: Cat, _ wallOnRight: Bool) -> Double {
        let faceLeft = !wallOnRight   // the climb frames have the surface on the cat's right
        let b = c.sp.bounds(Anim.climb, 0, faceLeft)
        return Double(c.sp.frameW) / 2.0 - Double(faceLeft ? b.left : b.right)
    }

    override func begin(_ c: Cat) {
        c.curSpeed = 0
        floorY = c.y
        c.climbing = true    // no gravity or floor from here on: this step moves the cat
        if clingY.isNaN { startClimbing(c) }
        else {
            c.face(!tg.wallOnRight)
            c.hold(Anim.jump, 0)
            p = .crouch
        }
    }

    private func startClimbing(_ c: Cat) {
        c.face(!tg.wallOnRight)
        // long climbs (up to another screen) go a bit faster
        let dist = max(c.h, c.y - (tg.excursion ? tg.stopY : tg.topY))
        speed = max(c.h * 1.0, dist / 7.0)
        c.loopRow(Anim.climb, 0.9 * c.h / speed)
        p = .climb; pt = 0
    }

    override func update(_ c: Cat, _ dt: Double) -> Bool {
        pt += dt
        switch p {
        case .crouch:
            c.wiggle = sin(pt * 38) * c.w * 0.012
            if pt < 0.4 { return false }
            c.wiggle = 0
            if !tg.refresh(c) { c.climbing = false; return true }
            // a leap that peaks a little above the grab point and meets the edge on the way down
            let g = c.gravity
            let rise = max(0, c.y - clingY)
            let apex = rise + c.h * 0.35
            x0 = c.x; y0 = c.y
            vy = -(2 * g * apex).squareRoot()
            flight = (-vy + max(0, vy * vy - 2 * g * rise).squareRoot()) / g
            vx = (tg.climbX(c) - x0) / max(0.1, flight)
            if abs(vx) > c.runSpeed * 2.2 { c.climbing = false; return true }   // too far after all
            if abs(vx) > 1 { c.face(vx < 0) }
            p = .leap; pt = 0
            return false
        case .leap:
            let tt = min(pt, flight)
            c.x = x0 + vx * tt
            c.y = y0 + vy * tt + c.gravity * tt * tt / 2
            c.vy = vy + c.gravity * tt
            c.setAirFrame()
            if pt >= flight {
                startClimbing(c)   // grab on
                if CatWindow.snapshotDir != nil { c.devLog("grabbed on") }
            }
            return false
        case .climb:
            if !tg.refresh(c) || t > 30 { fallOff(c); return false }
            let tx = tg.climbX(c)
            c.x += (tx - c.x) * min(1, dt * 12)
            c.y -= speed * dt * min(1, pt / 0.3)
            let b = c.sp.bounds(c.row, c.col, c.faceLeft)
            let head = c.y - Double(c.sp.frameH - c.sp.padBottomScaled) + Double(b.top)
            if head <= tg.topY { pullUp(c) }
            else if tg.excursion && c.y <= tg.stopY {
                if CatWindow.snapshotDir != nil { c.devLog("clinging to a wall") }
                // high enough: hang on and look around for a moment
                c.hold(c.row, c.col, fade: false)
                clingFor = 0.8 + rand01() * 1.8
                p = .cling; pt = 0
            }
            return false
        case .cling:
            if pt < clingFor { return false }
            if rand01() < 0.45 || c.y > floorY - c.h * 1.2 {
                // climb back down, tail first
                let n = c.n(Anim.climb)
                c.play(Anim.climb, Seq.rev(n), Double(n) / (0.9 * c.h / speed), true, fade: false)
                p = .down; pt = 0
            } else {
                // or kick off the wall and drop down
                c.climbing = false
                c.face(tg.wallOnRight)
                c.launch((tg.wallOnRight ? -1 : 1) * c.w * 1.6, -(2 * c.gravity * c.h * 0.3).squareRoot(), 0)
                p = .fall
            }
            return false
        case .down:
            c.y = min(floorY, c.y + speed * 1.2 * dt)
            if c.y >= floorY {
                c.climbing = false
                c.face(tg.wallOnRight)   // turn away from the wall
                c.once(Anim.jump, c.landSeq, 0.3)
                p = .land
            }
            return false
        case .land:
            return c.animDone
        case .fall:
            c.setAirFrame()
            if c.landed { c.once(Anim.jump, c.landSeq, 0.3, fade: false); p = .land }
            return false
        }
    }

    /// Over the top: onto the window's top edge, or onto the higher screen's floor.
    private func pullUp(_ c: Cat) {
        c.climbing = false
        if tg.isWindow {
            c.placeOnLedge(tg.window, tg.edgeX + (tg.leftEdge ? 1 : -1) * c.bodyHalf)
        } else {
            c.onLedge = false; c.airborne = false; c.vx = 0; c.vy = 0
            c.y = tg.monitor.topY
            c.x = tg.monitor.landX
        }
        c.face(!tg.wallOnRight)
        c.once(Anim.jump, c.landSeq, 0.35)
        p = .land
        if CatWindow.snapshotDir != nil {
            c.devLog("climbed up " + (tg.isWindow ? (tg.inside ? "inside " : "outside ") + (tg.leftEdge ? "left" : "right") + " of a window" : "to a higher screen"))
        }
    }

    private func fallOff(_ c: Cat) {
        c.climbing = false
        c.launch(0, 0, tg.isWindow ? tg.window.win : 0)
        p = .fall
        if CatWindow.snapshotDir != nil { c.devLog("fell off while climbing") }
    }

    override func end(_ c: Cat) { c.climbing = false; c.wiggle = 0 }
}

/// Sharpening claws on a screen edge or a window's side.
final class ScratchStep: Step {
    private let wall: Wall
    private let dur: Double
    private var tx = 0.0

    init(_ wall: Wall, _ seconds: Double) {
        self.wall = wall; dur = seconds
        super.init()
        need = .standing; result = .standing
    }

    override func begin(_ c: Cat) {
        let faceLeft = !wall.onRight   // the scratch frames have the surface on the cat's right
        c.face(faceLeft)
        let b = c.sp.bounds(Anim.scratch, 0, faceLeft)
        tx = Double(wall.x) + Double(c.sp.frameW) / 2.0 - Double(faceLeft ? b.left : b.right)
        c.loopRow(Anim.scratch, 1.1)
        if rand01() < 0.4 { c.say("*scritch scratch*", 1.8) }
    }

    override func update(_ c: Cat, _ dt: Double) -> Bool {
        c.x += (tx - c.x) * min(1, dt * 10)
        return t >= dur
    }
}

/// Eating from a little bowl.
final class EatStep: Step {
    private let dur: Double
    private var nomT = 1.2

    init(_ seconds: Double) { dur = seconds; super.init(); need = .standing; result = .standing }

    override func begin(_ c: Cat) {
        c.curSpeed = 0
        c.loopRow(Anim.eat, 1.5)
        let b = c.sp.bounds(Anim.eat, 0, false)
        let mouth = Double(b.right) - Double(c.sp.frameW) / 2.0 - c.w * 0.05
        c.bowlDX = (c.faceLeft ? -1 : 1) * mouth
        c.bowl = 0.001
    }

    override func update(_ c: Cat, _ dt: Double) -> Bool {
        c.bowl = max(0.001, min(1, min(t / 0.3, (dur - t) / 0.4)))
        nomT -= dt
        if nomT <= 0 { c.say(rand01() < 0.5 ? "nom nom" : "*munch*", 1.0); nomT = 2.5 + rand01() * 2 }
        return t >= dur
    }

    override func end(_ c: Cat) { c.bowl = 0 }
}

// =========================================================================
// Decisions & interactions
// =========================================================================
extension Cat {
    static func pick<T>(_ items: T...) -> T { items[randInt(items.count)] }
    static func r(_ a: Double, _ b: Double) -> Double { a + rand01() * (b - a) }

    var cursorInPaws: Bool {
        abs(cursor.x - x) < w * 0.45 && cursor.y > y - h * 0.85 && cursor.y < y + h * 0.1
    }

    func setAirFrame() {
        let v = vy / h   // body heights per second
        let c = jumpFrame(v < -7 ? 0.125 : v < -2 ? 0.25 : v < 3 ? 0.375 : 0.5)
        if row != Anim.jump || col != c { setFrameDirect(Anim.jump, c) }
    }

    func hop(_ heightInBodies: Double, _ vxInBodies: Double) -> Step {
        JumpStep({ c in
            let vy = -(2 * c.gravity * c.h * heightInBodies).squareRoot()
            return Vec(x: c.w * vxInBodies * (c.faceLeft ? -1 : 1), y: vy)
        })
    }

    private func jumpToLedge(_ target: Ledge, _ landX: Double) -> Step {
        JumpStep({ c in
            var l = target
            if !World.refresh(&l, ti(c.h * 0.6)) { return nil }
            let hh = c.y - Double(l.top)
            if hh < c.h * 0.3 { return nil }
            let g = c.gravity
            let apex = hh + c.h * 0.28
            let vy = -(2 * g * apex).squareRoot()
            let t = -vy / g + (2 * (apex - hh) / g).squareRoot()
            let lx = max(Double(l.left) + c.bodyHalf, min(Double(l.right) - c.bodyHalf, landX))
            return Vec(x: (lx - c.x) / t, y: vy)
        }, crouch: 0.5, wiggle: true)
    }

    private func jumpDownSteps() -> [Step] {
        if !onLedge { return [] }
        let (a, b) = range()
        var right = (x - a) > (b - x)
        if rand01() < 0.3 { right = !right }
        let from = ledge.win
        let edge = right ? b : a
        return [
            MoveStep(edge, false),
            JumpStep({ c in Vec(x: (right ? 1 : -1) * c.w * 1.4, y: -(2 * c.gravity * c.h * 0.35).squareRoot()) },
                     crouch: 0.2, wiggle: false, exclude: from),
        ]
    }

    /// Launch velocity for a jump that lands at (tx, ty), peaking `extra` above the higher of the two ends.
    func ballistic(_ tx: Double, _ ty: Double, _ extra: Double) -> Vec {
        let g = gravity
        let apex = min(y, ty) - extra
        let vy = -(2 * g * (y - apex)).squareRoot()
        let t = -vy / g + (2 * max(0, ty - apex) / g).squareRoot()
        return Vec(x: (tx - x) / max(0.15, t), y: vy)
    }

    /// On the Dock: walk to one of its ends and hop down to the bottom of the screen beside it.
    func hopOffDock() -> [Step]? {
        if onLedge || airborne { return nil }
        let f = ground
        guard f.dock else { return nil }
        let (a, b) = range()
        var ends: [(takeoff: Double, dir: Double)] = []
        for (edge, dir) in [(Double(f.left), -1.0), (Double(f.right), 1.0)] {
            let below = World.floor(edge + dir * w, y)
            if below.screen == f.screen && below.y > f.y + 8 && below.right - below.left > ri(w) {
                ends.append((dir < 0 ? a : b, dir))
            }
        }
        if ends.isEmpty { return nil }
        // toward you if you're down there, otherwise usually the nearer end
        var pick = ends[0]
        if ends.count > 1 {
            let near = abs(ends[0].takeoff - x) < abs(ends[1].takeoff - x) ? 0 : 1
            if cursor.y > Double(f.y) && userIdle < 5 { pick = cursor.x < x ? ends[0] : ends[1] }
            else { pick = ends[rand01() < 0.7 ? near : 1 - near] }
        }
        let dir = pick.dir
        return [
            MoveStep(pick.takeoff, abs(pick.takeoff - x) > w * 5, 25),
            JumpStep({ c in Vec(x: dir * c.w * 1.6, y: -(2 * c.gravity * c.h * 0.3).squareRoot()) }, crouch: 0.2),
        ]
    }

    /// Beside the Dock, at the bottom of the screen: hop back up onto it.
    func hopOntoDock() -> [Step]? {
        if onLedge || airborne { return nil }
        let f = ground
        guard !f.dock, let d = World.dockBar else { return nil }
        let side: Double, dir: Double
        if abs(f.right - d.left) <= 1 { side = Double(d.left); dir = 1 }
        else if abs(f.left - d.right) <= 1 { side = Double(d.right); dir = -1 }
        else { return nil }
        let rise = y - Double(d.top)
        if rise <= 0 || rise > h * 2 { return nil }
        let takeoff = clampToRange(side - dir * w * Cat.r(0.6, 0.9))
        let landX = side + dir * w * Cat.r(0.7, 1.5)
        let top = Double(d.top)
        return [
            MoveStep(takeoff, abs(takeoff - x) > w * 5, 25),
            JumpStep({ c in c.ballistic(landX, top, c.h * 0.35) }, crouch: 0.35, wiggle: true),
        ]
    }

    /// On a window: leap across to another window at about the same height or lower (higher ones are
    /// climb()'s job). Lands on a part of the other window's top edge that is clear of this window.
    func hopToWindow() -> [Step]? {
        guard onLedge, s.climbWindows else { return nil }
        let (a, b) = range()
        let from = ledge
        let fg = World.frontmostWindow()
        var options: [(Double, [Step])] = []
        for l in World.findLedges(ti(h * 0.95)) where l.win != from.win {
            let hh = y - Double(l.top)               // > 0: the other window is higher
            if hh >= h || hh < -h * 6 { continue }
            // where on it to land: away from our own window, on a visible part of its edge
            let lo = Double(l.left) + w * 0.6, hi = Double(l.right) - w * 0.6
            var spans: [(Double, Double, Double)] = []   // landing range and the takeoff end it is jumped to from
            let myL = Double(from.rawLeft) - bodyHalf, myR = Double(from.rawRight) + bodyHalf
            if min(hi, myL) > lo { spans.append((max(lo, min(hi, myL) - w * 1.5), min(hi, myL), a)) }
            if max(lo, myR) < hi { spans.append((max(lo, myR), min(hi, max(lo, myR) + w * 1.5), b)) }
            for (s0, s1, takeoff) in spans {
                let landX = Cat.r(s0, s1)
                if abs(landX - takeoff) > w * 5 { continue }
                if !World.edgeVisible(l.win, ti(landX), l.top) { continue }
                let top = Double(l.top)
                let fav = l.win == fg ? 2.0 : 1.0
                options.append((fav, [
                    MoveStep(takeoff, abs(takeoff - x) > w * 4, 20),
                    JumpStep({ c in
                        let v = c.ballistic(landX, top, c.h * 0.4)
                        return abs(v.x) > c.runSpeed * 2.4 ? nil : v
                    }, crouch: 0.45, wiggle: true, exclude: from.win),
                ]))
            }
        }
        if options.isEmpty { return nil }
        var total = 0.0
        for o in options { total += o.0 }
        var pick = rand01() * total
        for o in options {
            pick -= o.0
            if pick <= 0 { return o.1 }
        }
        return options.last?.1
    }

    func decide() {
        let ac = act
        var opts: [(Double, () -> Void)] = []
        func add(_ w: Double, _ a: @escaping () -> Void) { if w > 0 { opts.append((w, a)) } }
        // the user's activity mix (Settings window) scales each choice; 1 = the default mix
        let f = { (i: Int) -> Double in self.s.soloFactor(self.kind.key, i) }
        let R = Cat.r

        add(28 * f(Mix.walk), wander)
        add((onLedge ? 1.5 : 5 * ac) * f(Mix.zoomies), zoomies)
        add(20 * f(Mix.sit)) { self.run(SitStep(R(4, 12))) }
        let sleepW = (2.5 + 30 * (1 - energy) * (1 - energy)) / ac + (userIdle > 180 ? 20 : 0)
        add(sleepW * f(Mix.sleep), sleep)
        add(5 * f(Mix.stretch)) { self.run(StretchStep(), SitStep(R(2, 5))) }
        add(6 * ac * f(Mix.play)) { self.run(PlayStep(R(3, 7)), SitStep(R(2, 4))) }
        add(3 * ac * f(Mix.hop)) { self.face(rand01() < 0.5); self.run(self.hop(R(0.35, 0.7), R(0.8, 1.6))) }
        if s.climbWindows { add((onLedge ? 4 : 10) * ac * f(Mix.climb), climb) }
        // stuck on a lower screen? climb back up, especially if the other cats or you are up there
        if let up = higherMonitor() {
            var w = 5.0
            for o in Cat.all where o !== self && up.area.contains(ti(o.x), ti(o.y) - 4) { w += 20 }
            if up.area.contains(ti(cursor.x), ti(cursor.y)) { w += 8 }
            add(w * ac * max(0.4, f(Mix.climb))) { self.climbToMonitor(up) }
        }
        if sp.has(Anim.scratch) && !onLedge { add(3.5 * ac * f(Mix.scratch), scratch) }
        if sp.has(Anim.eat) { add(1.5 * f(Mix.eat), snack) }
        if onLedge { add(12) { var st = self.jumpDownSteps(); st.append(SitStep(R(2, 5))); self.runSteps(st) } }
        if let st = hopToWindow() { add(9 * ac * f(Mix.climb)) { self.runSteps(st + [SitStep(R(2, 6))]) } }
        // the Dock's ends: hop down beside it, and back up (sooner if the other cats or you are up there)
        if let st = hopOffDock() { add(4 * ac * max(0.5, f(Mix.hop))) { self.runSteps(st + [SitStep(R(2, 5))]) } }
        if let st = hopOntoDock(), let d = World.dockBar {
            var w = 6.0
            for o in Cat.all where o !== self && !o.onLedge && o.ground.dock { w += 12 }
            if d.contains(ti(cursor.x), ti(cursor.y)) || (cursor.y < Double(d.top) && cursor.x > Double(d.left) && cursor.x < Double(d.right)) { w += 4 }
            add(w * ac * max(0.5, f(Mix.hop))) { self.runSteps(st + [SitStep(R(2, 5))]) }
        }
        if s.chaseMouse && userIdle < 4 && chaseCooldown <= 0 && abs(cursor.y - y) < h * 5 {
            add(4 * ac * f(Mix.chase)) { self.chaseCooldown = 15; self.run(ChaseStep()) }
        }
        if userIdle < 15 { add(4 * f(Mix.visit)) { self.visit(false) } }
        if let friend = reachableFriend() {
            let napping = friend.current is SleepStep
            add((napping ? 22 : 2) * f(Mix.friends)) { self.visitFriend(friend, napping) }
            if Interaction.ready && Interaction.canPair(self, friend) && Interaction.wanted(self, friend) {
                add(14 * ac * f(Mix.friends)) { if !Interaction.tryStart(self, friend) { self.wander() } }
            }
        }

        var total = 0.0
        for o in opts { total += o.0 }
        var pick = rand01() * total
        for o in opts {
            pick -= o.0
            if pick <= 0 { o.1(); break }
        }
        if plan.isEmpty { run(SitStep(3)) }   // fallback
    }

    func wander() {
        let (a, b) = range()
        var tx = x
        var i = 0
        while i < 8 && abs(tx - x) < w * 1.5 { tx = Cat.r(a, b); i += 1 }
        if rand01() < 0.55 { run(MoveStep(tx, false, 30), SitStep(Cat.r(2, 7))) }
        else { run(MoveStep(tx, false, 30)) }
    }

    func zoomies() {
        let (a, b) = range()
        let far = (x - a) > (b - x) ? a + Cat.r(0, w) : b - Cat.r(0, w)
        if rand01() < 0.4 {
            let back = Cat.r(a, b)
            run(MoveStep(far, true, 15), hop(0.5, 1.8), MoveStep(back, true, 15), SitStep(Cat.r(2, 5)))
        } else {
            run(MoveStep(far, true, 15), SitStep(Cat.r(2, 5)))
        }
    }

    func sleep() {
        var steps: [Step] = []
        if onLedge && rand01() < 0.5 { steps.append(contentsOf: jumpDownSteps()) }
        steps.append(SleepStep(Cat.r(25, 80) + (1 - energy) * 40))
        steps.append(StretchStep())
        steps.append(SitStep(Cat.r(2, 4)))
        runSteps(steps)
    }

    /// Up onto a window: jump straight onto its top edge, climb one of its sides from the floor (outside the
    /// window or in front of it), or leap at a side that ends higher up, grab on and climb the rest.
    /// Works from the Dock and from the top of another window.
    func climb() {
        let (a, b) = range()
        let ledges = World.findLedges(ti(h * 0.95))
        let fg = World.frontmostWindow()
        let canClimb = sp.has(Anim.climb)
        var options: [(Double, [Step])] = []

        for l in ledges {
            if onLedge && l.win == ledge.win { continue }
            let hh = y - Double(l.top)
            if hh < h * 1.0 { continue }
            let fav = l.win == fg ? 3.0 : 1.0   // favour the window you're using

            // 1. jump straight up onto the top edge
            if hh <= h * 7.5 && Double(l.right) - w * 0.7 >= a && Double(l.left) + w * 0.7 <= b {
                let landX = Cat.r(Double(l.left) + w * 0.6, max(Double(l.left) + w * 0.6, Double(l.right) - w * 0.6))
                var takeoff = clampToRange(landX + (landX > x ? -1 : 1) * w * 0.4)
                takeoff = max(Double(l.left) - w * 0.5, min(Double(l.right) + w * 0.5, takeoff))
                options.append((fav, [MoveStep(takeoff, abs(takeoff - x) > w * 5, 20), jumpToLedge(l, landX)]))
            }
            if !canClimb { continue }

            // 2. climb a side, outside or in front of the window
            for leftEdge in [true, false] {
                for inside in [false, true] {
                    let target = ClimbTarget.onWindow(l, leftEdge, inside)
                    let edge = target.edgeX
                    if World.areaAt(edge + (leftEdge ? 2 : -2), Double(l.top + 2)) == nil { continue }   // that side is off-screen
                    let cx = target.climbX(self)
                    // where the side starts: our floor if the window comes down that far, otherwise its bottom
                    let cling = min(y, Double(l.bottom) - h * 0.1)
                    if cling - Double(l.top) < h * 0.9 { continue }
                    if !World.sideVisible(l.win, ti(edge), leftEdge, ti(Double(l.top) + h * 0.3), ti(cling - h * 0.2)) { continue }

                    if cling >= y - h * 0.25 {
                        // from the floor: walk over and start climbing
                        if cx < a - bodyHalf || cx > b + bodyHalf { continue }
                        options.append((1.6 * fav, [MoveStep(cx, abs(cx - x) > w * 5, 20), ClimbStep(target)]))
                    } else {
                        // the side ends higher up: leap at it and grab on
                        if y - cling > h * 4.5 { continue }
                        let dir = target.wallOnRight ? 1.0 : -1.0     // the leap goes toward the wall
                        let takeoff = max(a, min(b, cx - dir * w * Cat.r(0.9, 1.8)))
                        if dir * (cx - takeoff) < w * 0.3 { continue }
                        options.append((1.3 * fav, [MoveStep(takeoff, abs(takeoff - x) > w * 5, 20), ClimbStep(target, clingY: cling)]))
                    }
                }
            }
        }
        // 3. no windows to get onto (e.g. everything zoomed): climb partway up a wall and back
        if canClimb && !onLedge, let wall = wallClimb() {
            options.append((options.isEmpty ? 1 : 0.8, wall))
        }
        if options.isEmpty { wander(); return }

        var total = 0.0
        for o in options { total += o.0 }
        var pick = rand01() * total
        for o in options {
            pick -= o.0
            if pick > 0 { continue }
            runSteps(o.1 + [SitStep(Cat.r(3, 8))])
            return
        }
    }

    /// Walk to a screen edge or the side of a window that reaches the floor, then climb partway up it.
    /// Returns the steps to walk there and climb (nil if there is no wall with room to climb).
    private func wallClimb() -> [Step]? {
        let (a, b) = range()
        let L = a - bodyHalf, Rt = b + bodyHalf
        var walls = World.findWalls(y, L, Rt, h)
        walls.append(Wall(x: ri(L), onRight: false))
        walls.append(Wall(x: ri(Rt), onRight: true))
        walls.removeAll { World.isDockSide($0.x) }   // the Dock's ends are only a step up
        if walls.isEmpty { return nil }
        let wl = walls[randInt(walls.count)]
        let area = World.nearestArea(Double(wl.x + (wl.onRight ? -2 : 2)), y - 2)
        let maxUp = y - Double(area.top) - h * 1.6
        if maxUp < h * 1.2 { return nil }
        let stop = y - min(maxUp, h * Cat.r(1.5, 4.5))
        let target = ClimbTarget.onWall(wl, stop)
        return [MoveStep(target: { c in target.climbX(c) }, false, 25), ClimbStep(target)]
    }

    /// A neighbouring screen with a higher floor this cat could climb up to (if any).
    private func higherMonitor() -> MonitorEdge? {
        if onLedge || !sp.has(Anim.climb) { return nil }
        let (a, b) = range()
        let list = World.higherNeighbours(y, a - bodyHalf, b + bodyHalf, h, bodyHalf)
        if list.isEmpty { return nil }
        return list[randInt(list.count)]
    }

    /// Developer aid (--climbtest): climb back up to a higher screen if possible, else climb a window or wander off to the right.
    func devClimb() {
        if busy { return }
        if let up = higherMonitor() { devLog("test: monitor climb"); climbToMonitor(up); return }
        if rand01() < 0.5, let st = hopToWindow() { devLog("test: window to window"); runSteps(st + [SitStep(2)]); return }
        if rand01() < 0.5, let st = hopOntoDock() { devLog("test: onto the Dock"); runSteps(st + [SitStep(2)]); return }
        if rand01() < 0.3, let st = hopOffDock() { devLog("test: off the Dock"); runSteps(st + [SitStep(2)]); return }
        if rand01() < 0.6 { devLog("test: window climb"); climb(); return }
        let (_, b) = range()
        devLog("test: walk right")
        run(MoveStep(b, true, 30), SitStep(2))
    }

    /// Climbs up the edge to a screen whose floor is higher (e.g. back from a lower screen).
    private func climbToMonitor(_ m: MonitorEdge) {
        let target = ClimbTarget.onMonitor(m)
        let cx = target.climbX(self)
        run(MoveStep(cx, abs(cx - x) > w * 5, 25), ClimbStep(target), SitStep(Cat.r(3, 6)))
    }

    func scratch() {
        if onLedge || !sp.has(Anim.scratch) { wander(); return }
        let (a, b) = range()
        let L = a - bodyHalf, Rt = b + bodyHalf
        var walls = World.findWalls(y, L, Rt, h)
        walls.append(Wall(x: ri(L), onRight: false))
        walls.append(Wall(x: ri(Rt), onRight: true))
        walls.removeAll { World.isDockSide($0.x) }
        if walls.isEmpty { wander(); return }
        let wl = walls[randInt(walls.count)]
        let approach = clampToRange(Double(wl.x) + (wl.onRight ? -1 : 1) * bodyHalf)
        run(MoveStep(approach, abs(approach - x) > w * 6, 25), ScratchStep(wl, Cat.r(2.5, 4.5)), SitStep(Cat.r(2, 5)))
    }

    func snack() {
        if !sp.has(Anim.eat) { wander(); return }
        run(EatStep(Cat.r(4, 7)), SitStep(Cat.r(3, 6), Cat.pick("*lick*", "Mrrp ♥", nil)))
    }

    func placeOnLedge(_ l: Ledge, _ px: Double) {
        airborne = false; vx = 0; vy = 0
        onLedge = true; ledge = l
        y = Double(l.top)
        x = max(Double(l.left) + bodyHalf * 0.5, min(Double(l.right) - bodyHalf * 0.5, px))
    }

    /// Another cat standing on the same surface that we could walk over to.
    private func reachableFriend() -> Cat? {
        if busy || duo != nil { return nil }
        let (a, b) = range()
        var best: Cat?
        for o in Cat.all {
            if o === self || o.busy || o.duo != nil { continue }
            let sameSurface = onLedge ? (o.onLedge && o.ledge.win == ledge.win) : (!o.onLedge && abs(o.y - y) < 3)
            if !sameSurface || o.x < a - w || o.x > b + w { continue }
            if best == nil || abs(o.x - x) < abs(best!.x - x) { best = o }
        }
        return best
    }

    /// Walk over to the other cat; say hello, or curl up next to it if it is napping.
    private func visitFriend(_ friend: Cat, _ napping: Bool) {
        let side = x < friend.x ? -1.0 : 1.0
        let gap = (w + friend.w) * 0.36
        var tx = clampToRange(friend.x + side * gap)
        if abs(tx - friend.x) < gap * 0.8 { tx = clampToRange(friend.x - side * gap) }   // no room on our side
        let greet = SitStep(Cat.r(4, 9), Cat.pick("Mrrp!", "Mew~", "♥"))
        if napping {
            run(MoveStep(tx, false, 25), FaceStep(friend.x), SleepStep(Cat.r(30, 80)), StretchStep(), SitStep(Cat.r(2, 4)))
        } else {
            run(MoveStep(tx, abs(tx - x) > w * 6, 25), FaceStep(friend.x), greet)
        }
    }

    func visit(_ urgent: Bool) {
        let tx = clampToRange(cursor.x + (x < cursor.x ? -1 : 1) * w * 0.55)
        let runs = urgent || abs(tx - x) > w * 6
        run(MoveStep(tx, runs, 25), SitStep(Cat.r(4, 9), Cat.pick("Mew?", "Mrrp?", "Meow~")))
    }

    // ----------------------------------------------------------------------
    // Reactions to the user
    // ----------------------------------------------------------------------
    func tickChaseTrigger(_ dt: Double) {
        if !s.chaseMouse || busy || chaseCooldown > 0 || current == nil || !(current!.interruptible) {
            chaseInterest = max(0, chaseInterest - dt)
            return
        }
        let dx = cursor.x - x, dy = y - cursor.y
        let near = abs(dx) < w * 7 && dy > -h * 0.6 && dy < h * 4.5
        if near && cursorSpeed > w * 8 { chaseInterest += dt * (0.5 + 0.5 * act) }
        else { chaseInterest = max(0, chaseInterest - dt * 0.4) }
        if chaseInterest > 0.7 {
            chaseInterest = 0
            chaseCooldown = 16 / act + Cat.r(0, 12)
            say("!", 0.8)
            run(ChaseStep())
        }
    }

    func onHover(_ distance: Double) {
        if busy { return }
        petMeter = min(petMeter + distance, w * 5)
    }

    func tickPetting(_ dt: Double) {
        petMeter = max(0, petMeter - dt * w * 1.1)
        let was = petting
        if !petting && petMeter > w * 2.2 { petting = true }
        else if petting && petMeter < w * 0.6 { petting = false }
        if !petting || busy { petTime = max(0, petTime - dt); return }

        if !was {
            if let cur = current, cur is MoveStep, cur.interruptible { run(SitStep(5)) }
            say(Cat.pick("purr~", "prrrr…", "♥"), 1.6)
        }
        petTime += dt
        heartT -= dt
        if heartT <= 0 { spawnHeart(); heartT = Cat.r(0.3, 0.55) }
        let sit = current as? SitStep
        sit?.extend(2.5)
        (current as? SleepStep)?.extend(3)
        (current as? PlayStep)?.extend(1)
        if petTime > 6 && sit != nil && rand01() < dt * 0.3 {
            petTime = 0
            say("Mrrrp ♥")
            run(PlayStep(Cat.r(3, 5)), SitStep(3))
        }
    }

    func tickChatter(_ dt: Double) {
        chatterT -= dt
        if chatterT > 0 { return }
        chatterT = Cat.r(100, 300)
        if current is SitStep { say(Cat.pick("Mrrp.", "Mew", "*purr*", "Meow")) }
    }

    func onClick() {
        clickTimes.append(time)
        clickTimes.removeAll { time - $0 > 2.2 }
        if busy { return }
        if clickTimes.count >= 4 { clickTimes.removeAll(); annoyed(); return }

        if current is SleepStep {
            say("!?", 1.4)
            spawnSparks(6)
            run(hop(0.55, 0), SitStep(Cat.r(4, 7)))
            return
        }
        faceToward(cursor.x)
        if let play = current as? PlayStep {
            spawnHeart(); spawnHeart()
            say(Cat.pick("Mrrp!", "♥"))
            play.extend(1.5)
            return
        }
        let r = rand01()
        if r < 0.45 {
            say(Cat.pick("Meow!", "Mew!", "Mrrp?", "Meow?"))
            spawnHeart(); spawnHeart()
            if let sit = current as? SitStep { sit.extend(3) } else { run(SitStep(Cat.r(3, 6))) }
        } else if r < 0.65 { say("Mrrrp~"); run(PlayStep(Cat.r(2.5, 4.5)), SitStep(2.5)) }
        else if r < 0.85 { say("!"); spawnSparks(5); run(hop(0.5, 0), SitStep(3)) }
        else { say("*yawn*"); run(StretchStep(), SitStep(3)) }
    }

    private func annoyed() {
        say("Hss!", 1.5)
        let (a, b) = range()
        let target = cursor.x < x ? b - Cat.r(0, w * 2) : a + Cat.r(0, w * 2)
        chaseCooldown = 40
        run(MoveStep(target, true, 8), SitStep(Cat.r(4, 7)))
    }

    func beginDrag() {
        dragging = true; airborne = false; onLedge = false; vx = 0; vy = 0
        run(DraggedStep())
        say(Cat.pick("Mew?!", "!", "Mrow?"), 1.2)
    }

    func dragTo(_ dx: Double, _ dy: Double) { x = dx; y = dy }

    func endDrag(_ dvx: Double, _ dvy: Double) {
        dragging = false
        let cap = h * 28
        let lvx = max(-cap, min(cap, dvx))
        let lvy = max(-cap, min(cap, dvy))
        launch(lvx, lvy, 0)
        if abs(lvx) + abs(lvy) > h * 14 { say("Wheee!", 1.2) }
        run(FallStep(), SitStep(Cat.r(2, 4)))
    }

    func onRightClick() {
        if busy || current is SleepStep { return }
        run(SitStep(Cat.r(5, 8)))
    }

    // ---- menu commands ----
    func cmdComeHere() { if !busy { visit(true) } }
    func cmdSleep() {
        if busy { return }
        run(SleepStep(Cat.r(40, 90)), StretchStep(), SitStep(3))
    }
    func cmdPlay() { if !busy { run(PlayStep(Cat.r(4, 7)), SitStep(3)) } }
    func cmdStretch() { if !busy { run(StretchStep(), SitStep(3)) } }
    func cmdZoomies() { if !busy { zoomies() } }
    func cmdSit() { if !busy { run(SitStep(Cat.r(8, 15))) } }
    func cmdChase() { if !busy { chaseCooldown = 10; run(ChaseStep()) } }
    func cmdFeed() {
        if busy || !sp.has(Anim.eat) { return }
        say(Cat.pick("Food!", "Mrrp!!", "Meow!"), 1.4)
        run(EatStep(Cat.r(5, 8)), SitStep(Cat.r(3, 6), Cat.pick("*lick*", "♥")))
    }
    func cmdScratch() { if !busy { scratch() } }

    /// Entrance: drop in from the top of the screen.
    func spawn(_ area: IRect) {
        x = Cat.r(Double(area.left) + w, Double(area.right) - w)
        y = Double(area.top) + h * 0.9
        faceLeft = rand01() < 0.5
        launch(0, 0, 0)
        run(FallStep(), SitStep(4, "Mew!"))
    }
}
