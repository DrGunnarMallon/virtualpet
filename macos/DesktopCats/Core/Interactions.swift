import Foundation
import CoreGraphics

/// What a cat's window draws while it hosts a two-cat animation.
final class DuoView {
    var frame: Frame?, prev: Frame?
    var pad = 0              // empty points below the feet in the frame
    var mix = 0.0            // 0 = single sprites only, 1 = duo frame only
    var prevFade = 1.0       // cross-fade between consecutive duo clips
    var anchorX = 0.0        // screen x of the pair's anchor (cell centre)
    var heartX = 0.0         // screen x between the two cats' heads
}

/// A shared moment between the two cats: they gather, cross-fade into a two-cat animation
/// (played in the left cat's window while the right cat's window goes blank), possibly chain a
/// few clips, then cross-fade back to their own sprites exactly where the animation left them.
final class Interaction {
    private final class Item {
        let clip: DuoClip
        let mirror: Bool
        var chaseDist = 0.0
        var dir = 0
        init(clip: DuoClip, mirror: Bool, dir: Int = 0) { self.clip = clip; self.mirror = mirror; self.dir = dir }
    }

    enum Phase { case gathering, fadeIn, playing, fadeOut, done, cancelled }

    let L: Cat, R: Cat
    private var items: [Item] = []
    private let view = DuoView()
    private(set) var state = Phase.gathering
    var pairX = 0.0
    var over: Bool { state == .done || state == .cancelled }

    private var readyL = false, readyR = false
    private var phaseT = 0.0, gatherT = 0.0, clipT = 0.0, traveled = 0.0
    private var item = 0, lastCol = -1, chaseStage = 0
    private var heartT = 0.0, frameL = 0.0, frameR = 0.0
    private static var nextAllowed = 0.0   // seconds (shared cooldown)
    private static let fadeTime = 0.25

    private static var clock: Double { ProcessInfo.processInfo.systemUptime }

    private let clips: [DuoClip]

    private init(_ left: Cat, _ right: Cat) {
        L = left; R = right
        clips = CatLibrary.current?.clipsFor(L.kind, R.kind) ?? []
    }

    // =====================================================================
    // Starting
    // =====================================================================
    static var ready: Bool { clock >= nextAllowed }

    static func canPair(_ a: Cat?, _ b: Cat?, _ forced: Bool = false) -> Bool {
        guard let a = a, let b = b, a !== b else { return false }
        if forced { a.duo?.cancel(a); b.duo?.cancel(b) }
        if a.duo != nil || b.duo != nil { return false }
        guard let lib = CatLibrary.current, !lib.clipsFor(a.kind, b.kind).isEmpty else { return false }
        if a.busy || b.busy || a.onLedge || b.onLedge || abs(a.y - b.y) > 3 { return false }
        // on the same stretch of floor (not on either side of the Dock)
        let r = a.range()
        if b.x < r.min - a.bodyHalf || b.x > r.max + a.bodyHalf { return false }
        if !forced, let cur = b.current, !cur.interruptible || cur is SleepStep { return false }
        return true
    }

    /// Does the interaction mix leave anything these two cats have sheets for?
    static func wanted(_ a: Cat, _ b: Cat) -> Bool {
        guard let lib = CatLibrary.current else { return false }
        let mix = a.s.mixFor(a.kind.key).duo
        return lib.clipsFor(a.kind, b.kind).contains { mix[$0.type.rawValue] > 0 }
    }

    static func cooldown(_ activity: Double) {
        nextAllowed = clock + (35 + rand01() * 50) / max(0.4, activity)
    }

    /// Plans an interaction between two cats and puts both on it. Returns false if it can't happen here.
    /// - Parameter force: asked for from the menu: ignore the cooldown and play this kind of interaction.
    @discardableResult
    static func tryStart(_ a: Cat, _ b: Cat, _ force: DuoType? = nil) -> Bool {
        let forced = force != nil
        if (!forced && !ready) || !canPair(a, b, forced) { return false }
        let left = a.x <= b.x ? a : b, right = left === a ? b : a
        let I = Interaction(left, right)
        if !I.plan(a, force) { return false }

        left.duo = I; right.duo = I
        cooldown(a.act)
        I.launch(left, true)
        I.launch(right, false)
        return true
    }

    private func plan(_ initiator: Cat, _ force: DuoType?) -> Bool {
        var script: [DuoType] = []
        if let f = force { script.append(f) }
        else {
            // pick by the user's interaction mix (Settings window), among the kinds this pair has sheets for
            let mix = initiator.s.mixFor(initiator.kind.key).duo
            let w = { (t: DuoType) -> Double in self.clips.contains { $0.type == t } ? mix[t.rawValue] : 0 }
            let maybe = { (t: DuoType, p: Double) -> Bool in w(t) > 0 && rand01() < p }
            let types = DuoType.allCases
            let total = types.reduce(0) { $0 + w($1) }
            if total <= 0 { return false }
            var r = rand01() * total
            var first = types.first { w($0) > 0 }!
            for t in types {
                if w(t) <= 0 { continue }
                first = t
                r -= w(t)
                if r <= 0 { break }
            }

            // and sometimes one thing leads to another
            script.append(first)
            switch first {
            case .greet: if maybe(.groom, 0.55) { script.append(.groom) }
            case .play: if maybe(.chase, 0.35) { script.append(.chase) }
            case .stare:
                if maybe(.fight, 0.45) { script.append(.fight); if maybe(.chase, 0.9) { script.append(.chase) } }
            case .fight: if maybe(.chase, 0.7) { script.append(.chase) }
            default: break
            }
        }

        // where will the pair be? midway between the cats, kept on the floor
        let (mn, mx) = L.range()
        pairX = (L.x + R.x) / 2

        for t in script {
            if let it = t == .chase ? pickChase() : pickClip(t) { items.append(it) }
        }
        if items.isEmpty { return false }

        let (l0, r0) = offsets(items[0], 0)
        pairX = max(mn - l0, min(mx - r0, pairX))
        if R.x - L.x > (mx - mn) * 0.9 { return false }   // too far apart, e.g. different screens

        // chases need room to run: resolve direction and distance now
        var i = 0
        while i < items.count {
            if items[i].clip.type == .chase && !fitChase(items[i], mn, mx) {
                if let other = pickChase(items[i].dir > 0 ? R : L), fitChase(other, mn, mx) {   // swap roles = other direction
                    items[i] = other
                } else {
                    items.remove(at: i)
                    continue
                }
            }
            i += 1
        }
        return !items.isEmpty
    }

    private func pickClip(_ t: DuoType) -> Item? {
        let options = clips.filter { $0.type == t }
        if options.isEmpty { return nil }
        let clip = options[randInt(options.count)]
        return Item(clip: clip, mirror: clip.leftKey != L.kind.key)
    }

    /// A chase with the given (or a random) chaser. The fleeing cat runs ahead, so the direction follows from who is where.
    private func pickChase(_ chaser: Cat? = nil) -> Item? {
        let ch = chaser ?? (rand01() < 0.5 ? L : R)
        let dir = ch === L ? 1 : -1
        // a mirrored chase runs the other way with the cats swapped
        var options: [Item] = []
        for c in clips where c.type == .chase {
            for m in [false, true] where (m ? c.rightKey : c.leftKey) == L.kind.key && (m ? -c.dir : c.dir) == dir {
                options.append(Item(clip: c, mirror: m, dir: dir))
            }
        }
        if options.isEmpty { return nil }
        if options.contains(where: { !$0.mirror }) { options.removeAll { $0.mirror } }   // prefer the frames as drawn
        return options[randInt(options.count)]
    }

    private func fitChase(_ it: Item, _ mn: Double, _ mx: Double) -> Bool {
        let (l, r) = offsets(it, 0)
        let room = it.dir > 0 ? mx - (pairX + r) : (pairX + l) - mn
        if room < L.w * 3 { return false }
        it.chaseDist = min(room - L.w * 0.3, L.w * (5 + rand01() * 6))
        return true
    }

    private func offsets(_ it: Item, _ col: Int) -> (Double, Double) {
        let c = it.clip.pair.centers(it.clip.row, col, it.mirror)
        return (c.left, c.right)
    }

    /// Which way a cat faces at the start of a clip: along the run for chases, otherwise at its partner.
    private static func startFacing(_ it: Item, _ left: Bool) -> Bool {
        it.clip.type == .chase ? it.dir < 0 : !left
    }

    /// How far the visible body of a cat's single sprite sits from its x (the sprites aren't perfectly centred).
    private static func bodyOffset(_ c: Cat, _ p: Posture, _ faceLeft: Bool) -> Double {
        let pf = PairSheet.poseFrame(p)
        let b = c.sp.bounds(pf.row, pf.col, faceLeft)
        return Double(b.left) + Double(b.width) / 2.0 - c.w / 2.0
    }

    private func startPosture(_ it: Item, _ left: Bool) -> Posture { (left != it.mirror) ? it.clip.startL : it.clip.startR }
    private func endPosture(_ it: Item, _ left: Bool) -> Posture { (left != it.mirror) ? it.clip.endL : it.clip.endR }

    /// Gives one cat its part: walk to the spot, take the pose, play, then carry on.
    private func launch(_ c: Cat, _ left: Bool) {
        let first = items[0], last = items[items.count - 1]
        let (l0, r0) = offsets(first, 0)
        let start = startPosture(first, left), end = endPosture(last, left)
        let faceLeft = Interaction.startFacing(first, left)
        let spot = pairX + (left ? l0 : r0) - Interaction.bodyOffset(c, start, faceLeft)

        var steps: [Step] = [
            GatherStep(self, spot),
            PoseStep(self, start, faceLeft),
            DuoStep(self, end),
        ]
        steps.append(contentsOf: afterwards(c, left, last, end))
        c.runDuo(steps)
    }

    private func afterwards(_ c: Cat, _ left: Bool, _ last: Item, _ end: Posture) -> [Step] {
        switch last.clip.type {
        case .fight:
            // part ways, a bit huffy
            let away = left ? -1.0 : 1.0
            return [MoveStep(target: { cc in cc.clampToRange(self.pairX + away * cc.w * (2.5 + rand01() * 2)) }, false, 10),
                    SitStep(3 + rand01() * 4)]
        case .groom:
            var s: [Step] = []
            if end == .lying { s += [SleepStep(20 + rand01() * 40), StretchStep()] }
            else if rand01() < 0.35 { s += [SleepStep(20 + rand01() * 30), StretchStep()] }
            s.append(SitStep(2 + rand01() * 4))
            return s
        default:
            return [SitStep(3 + rand01() * 5)]
        }
    }

    // =====================================================================
    // Running (driven by both cats' steps; the left cat does the work)
    // =====================================================================
    func markReady(_ c: Cat) {
        if c === L { readyL = true } else { readyR = true }
    }

    func tick(_ c: Cat, _ dt: Double) {
        if over { return }
        if state == .gathering {
            gatherT += dt / 2   // ticked by both cats
            if gatherT > 20 { cancel(nil); return }
            if !(readyL && readyR) || c !== L { return }
            // both in place: cross-fade into the shared animation
            state = .fadeIn; phaseT = 0
            item = 0; clipT = 0; lastCol = -1; chaseStage = 0; traveled = 0
            showFrame(items[0], 0, false)
            view.mix = 0; view.prev = nil; view.prevFade = 1
            L.duoView = view
            return
        }
        if c !== L { return }

        if view.prevFade < 1 { view.prevFade = min(1, view.prevFade + dt / 0.25) }
        switch state {
        case .fadeIn:
            phaseT += dt
            setMix(min(1, phaseT / Interaction.fadeTime))
            if phaseT >= Interaction.fadeTime { state = .playing; onClipStart(items[0]) }
        case .playing:
            advance(dt)
        case .fadeOut:
            phaseT += dt
            setMix(max(0, 1 - phaseT / Interaction.fadeTime))
            if phaseT >= Interaction.fadeTime { finish(.done) }
        default: break
        }
    }

    private func setMix(_ m: Double) {
        view.mix = m
        L.soloAlpha = 1 - m
        R.soloAlpha = 1 - m
    }

    private func advance(_ dt: Double) {
        let it = items[item]
        let clip = it.clip
        var col: Int

        if clip.type == .chase {
            clipT += dt
            if chaseStage == 0 { col = 0; if clipT > 0.12 { chaseStage = 1; clipT = 0 } }
            else if chaseStage == 1 {
                col = clip.seq[ti(clipT * clip.fps) % clip.seq.count]
                let ramp = min(1, clipT / 0.3)
                let step = L.runSpeed * 0.95 * ramp * dt
                pairX += Double(it.dir) * step
                traveled += step
                if traveled >= it.chaseDist { chaseStage = 2; clipT = 0 }
            } else {
                col = 0
                if clipT > 0.25 { nextClip(); return }
            }
        } else {
            clipT += dt * clip.fps
            let i = ti(clipT)
            if i >= clip.seq.count { nextClip(); return }
            col = clip.seq[i]
        }
        showFrame(it, col, true)
        effects(it, col, dt)
    }

    private func showFrame(_ it: Item, _ col: Int, _ movePair: Bool) {
        view.frame = it.clip.pair.frame(it.clip.row, col, it.mirror)
        view.pad = it.clip.pair.padBottomScaled
        let (l, r) = offsets(it, col)
        view.anchorX = pairX
        view.heartX = pairX + (l + r) / 2
        frameL = l; frameR = r
        if movePair { L.x = pairX + l; R.x = pairX + r }
    }

    private func nextClip() {
        if item + 1 < items.count {
            view.prev = view.frame; view.prevFade = 0
            item += 1; clipT = 0; lastCol = -1; chaseStage = 0; traveled = 0
            showFrame(items[item], 0, true)
            onClipStart(items[item])
            return
        }
        // done: put the single cats in their end poses and fade back to them
        poseSingles(items[item], true)
        state = .fadeOut; phaseT = 0
    }

    private func poseSingles(_ it: Item, _ atEnd: Bool) {
        for c in [L, R] {
            let left = c === L
            let p = atEnd ? endPosture(it, left) : startPosture(it, left)
            let faceLeft = Interaction.startFacing(it, left)
            c.face(faceLeft)
            let pf = PairSheet.poseFrame(p)
            c.hold(pf.row, pf.col, fade: false)
            c.fade = 1
            c.posture = p
            c.x = c.clampToRange(pairX + (left ? frameL : frameR) - Interaction.bodyOffset(c, p, faceLeft))
        }
    }

    private func onClipStart(_ it: Item) {
        switch it.clip.type {
        case .chase: L.say("!", 0.9)
        case .play: L.say(Cat.pick("Mrrp!", "Mew!", "Mrrrow~"), 1.6)
        case .greet: L.say(Cat.pick("Mrrp?", "Mew~", "Prrt!"), 1.6)
        case .groom: L.say(Cat.pick("purr~", "prrrr…", "♥"), 1.8)
        case .stare: L.say("…", 2.0)
        case .fight: break
        }
    }

    private func effects(_ it: Item, _ col: Int, _ dt: Double) {
        let newCol = col != lastCol
        lastCol = col
        let n = it.clip.n
        let f = Double(col) / Double(n)
        switch it.clip.type {
        case .greet:
            if newCol && col == n / 2 { L.spawnHeart(); L.spawnHeart() }
        case .groom:
            heartT -= dt
            if f >= 0.25 && f < 0.75 && heartT <= 0 { L.spawnHeart(); heartT = 0.55 + rand01() * 0.4 }
        case .fight:
            if newCol && col == n * 3 / 8 { L.say(Cat.pick("Hss!", "Rrrow!", "Hiss!"), 1.4) }
            if newCol && f >= 0.5 && f < 0.625 && col % 2 == 0 { L.spawnSparks(4) }
        case .play:
            if newCol && col == n / 2 && rand01() < 0.5 { L.spawnHeart() }
        default: break
        }
    }

    /// Stops early (a cat was clicked, dragged, fell, or was sent away). Safe to call twice.
    func cancel(_ by: Cat?) {
        if over { return }
        if L.duoView != nil && !items.isEmpty {
            // leave both cats where the animation had them
            poseSingles(items[min(item, items.count - 1)], state == .fadeOut)
        }
        finish(.cancelled)
    }

    private func finish(_ how: Phase) {
        state = how
        L.duoView = nil
        L.soloAlpha = 1; R.soloAlpha = 1
        if L.duo === self { L.duo = nil }
        if R.duo === self { R.duo = nil }
        if how == .cancelled { Interaction.cooldown(1) }
    }
}

// =========================================================================
// The cats' parts
// =========================================================================

/// Walk to this cat's spot for the interaction.
final class GatherStep: Step {
    private let I: Interaction
    private let spot: Double
    init(_ i: Interaction, _ spot: Double) {
        I = i; self.spot = spot
        super.init()
        need = .standing; result = .standing; interruptible = false
    }
    override func update(_ c: Cat, _ dt: Double) -> Bool {
        if I.over { return true }
        I.tick(c, dt)
        let far = abs(spot - c.x) > c.w * 5
        let speed = far ? c.runSpeed : c.walkSpeed * 1.15
        let arrived = c.moveToward(spot, speed, dt)
        if far { c.loopRow(Anim.run, Cat.runCycle) } else { c.loopRow(Anim.walk, Cat.walkCycle * 0.9) }
        c.animRate = max(0.3, c.curSpeed / speed)
        return arrived
    }
    override func end(_ c: Cat) { c.curSpeed = 0 }
}

/// Take the starting pose, face the partner and wait for it.
final class PoseStep: Step {
    private let I: Interaction
    private let faceLeft: Bool
    init(_ i: Interaction, _ p: Posture, _ faceLeft: Bool) {
        I = i; self.faceLeft = faceLeft
        super.init()
        need = p; result = p; interruptible = false
    }
    override func begin(_ c: Cat) {
        if I.over { return }
        c.face(faceLeft)
        let pf = PairSheet.poseFrame(need)
        c.hold(pf.row, pf.col)
    }
    override func update(_ c: Cat, _ dt: Double) -> Bool {
        if I.over { return true }
        I.markReady(c)
        I.tick(c, dt)
        return I.state != .gathering
    }
}

/// Takes part in the shared animation until it ends.
final class DuoStep: Step {
    private let I: Interaction
    init(_ i: Interaction, _ end: Posture) { I = i; super.init(); result = end; interruptible = false }
    override func update(_ c: Cat, _ dt: Double) -> Bool {
        I.tick(c, dt)
        return I.over
    }
}
