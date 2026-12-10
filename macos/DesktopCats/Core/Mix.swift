import Foundation

/// The activities and interactions whose share the user can set (Settings window). Each mix is a set
/// of percentages that always add up to 100; changing one rescales the others.
enum Mix {
    struct Item {
        let key: String, name: String
        let weight: Double   // relative default share
        let hint: String
    }

    // indices into Mix.solo (and each cat's Settings.CatMix.solo)
    static let walk = 0, zoomies = 1, sit = 2, sleep = 3, stretch = 4, play = 5, hop = 6, climb = 7,
               chase = 8, visit = 9, scratch = 10, eat = 11, friends = 12

    static let solo: [Item] = [
        Item(key: "walk",    name: "Walking around",       weight: 28,  hint: "Strolls to a new spot, often sits there for a while."),
        Item(key: "zoomies", name: "Zoomies",              weight: 5,   hint: "Sudden sprints across the screen."),
        Item(key: "sit",     name: "Sitting & watching",   weight: 20,  hint: "Sits, blinks and looks around."),
        Item(key: "sleep",   name: "Napping",              weight: 10,  hint: "Curls up for a nap. Cats still get sleepier when tired or when you're away."),
        Item(key: "stretch", name: "Stretching",           weight: 5,   hint: "A big stretch."),
        Item(key: "play",    name: "Playing",              weight: 6,   hint: "Rolls on its back and bats at the air."),
        Item(key: "hop",     name: "Hopping",              weight: 3,   hint: "Little jumps."),
        Item(key: "climb",   name: "Climbing on windows",  weight: 10,  hint: "Jumps or climbs onto window edges (if climbing is switched on)."),
        Item(key: "chase",   name: "Hunting the cursor",   weight: 4,   hint: "Stalks and pounces on your mouse cursor (if chasing is switched on)."),
        Item(key: "visit",   name: "Coming to see you",    weight: 4,   hint: "Walks over to your cursor while you're using the computer."),
        Item(key: "scratch", name: "Scratching",           weight: 3.5, hint: "Sharpens its claws on screen edges and window sides."),
        Item(key: "eat",     name: "Snacking",             weight: 1.5, hint: "Eats from its little bowl."),
        Item(key: "friends", name: "Time with other cats", weight: 16,  hint: "Visits, naps next to and interacts with other cats on screen."),
    ]

    /// In the order of DuoType.
    static let duo: [Item] = [
        Item(key: "chase", name: "Chasing each other", weight: 16, hint: "One cat chases the other across the screen."),
        Item(key: "play",  name: "Playing together",   weight: 18, hint: "Rolling around and pawing at each other."),
        Item(key: "fight", name: "Play-fighting",      weight: 10, hint: "Rearing up and boxing. Often ends in a chase."),
        Item(key: "greet", name: "Saying hello",       weight: 24, hint: "Nose touch. Often turns into grooming."),
        Item(key: "groom", name: "Grooming",           weight: 18, hint: "One cat grooms the other."),
        Item(key: "stare", name: "Stare-offs",         weight: 14, hint: "A tense stare. May escalate into a play-fight."),
    ]

    static let soloDefaults = defaults(solo)
    static let duoDefaults = defaults(duo)

    /// The default percentages of a mix.
    static func defaults(_ items: [Item]) -> [Double] {
        var m = items.map { $0.weight }
        normalize(&m)
        return m
    }

    /// Scales a mix to add up to 100. Returns false if it is all zero.
    @discardableResult
    static func normalize(_ m: inout [Double]) -> Bool {
        var sum = 0.0
        for v in m { sum += max(0, v) }
        if sum <= 0 { return false }
        for i in m.indices { m[i] = max(0, m[i]) * 100 / sum }
        return true
    }

    /// Sets one entry to a percentage and rescales all the others in proportion, so the mix still adds up
    /// to 100. If the others were all zero they share the rest equally.
    static func set(_ m: inout [Double], _ index: Int, _ percent: Double) {
        let p = max(0, min(100, percent))
        var others = 0.0
        for i in m.indices where i != index { others += m[i] }
        let rest = 100 - p
        for i in m.indices where i != index {
            m[i] = others > 1e-9 ? m[i] * rest / others : rest / Double(m.count - 1)
        }
        m[index] = p
    }

    /// Whole-number percentages for display that add up to exactly 100 (largest remainders get rounded up).
    static func rounded(_ m: [Double]) -> [Int] {
        var r = [Int](repeating: 0, count: m.count)
        var rem = [Double](repeating: 0, count: m.count)
        var total = 0
        for i in m.indices { r[i] = Int(m[i].rounded(.down)); rem[i] = m[i] - Double(r[i]); total += r[i] }
        while total < 100 && !m.isEmpty {
            var best = 0
            for i in 1..<max(1, m.count) where rem[i] > rem[best] { best = i }
            r[best] += 1; rem[best] = -1; total += 1
        }
        return r
    }
}
