import Foundation

/// An integer rectangle with a top-left origin (y grows downwards), like System.Drawing.Rectangle.
struct IRect: Equatable, CustomStringConvertible {
    var x = 0, y = 0, w = 0, h = 0

    static let empty = IRect()

    static func ltrb(_ l: Int, _ t: Int, _ r: Int, _ b: Int) -> IRect { IRect(x: l, y: t, w: r - l, h: b - t) }

    var left: Int { x }
    var top: Int { y }
    var right: Int { x + w }
    var bottom: Int { y + h }
    var width: Int { w }
    var height: Int { h }
    var isEmpty: Bool { w <= 0 || h <= 0 }

    func contains(_ px: Int, _ py: Int) -> Bool { px >= x && px < x + w && py >= y && py < y + h }
    func offset(_ dx: Int, _ dy: Int) -> IRect { IRect(x: x + dx, y: y + dy, w: w, h: h) }

    var description: String { "{X=\(x),Y=\(y),Width=\(w),Height=\(h)}" }
}

/// A point in global screen coordinates (points, top-left origin of the main display, y down).
struct DPoint: Equatable {
    var x = 0.0, y = 0.0
}

/// C#-style (int) cast: truncates toward zero. Safe for NaN and huge values.
@inline(__always) func ti(_ d: Double) -> Int {
    if d.isNaN { return 0 }
    if d >= 9e15 { return 9_000_000_000_000_000 }
    if d <= -9e15 { return -9_000_000_000_000_000 }
    return Int(d)
}

/// C# Math.Round (rounds halves to even).
@inline(__always) func rnd(_ d: Double) -> Double { d.rounded(.toNearestOrEven) }

/// (int)Math.Round(d)
@inline(__always) func ri(_ d: Double) -> Int { ti(rnd(d)) }

@inline(__always) func sgn(_ d: Double) -> Int { d > 0 ? 1 : (d < 0 ? -1 : 0) }

/// Math.Max(lo, Math.Min(hi, v)), including its behaviour when lo > hi (lo wins).
@inline(__always) func clampv<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T { max(lo, min(hi, v)) }

@inline(__always) func rand01() -> Double { Double.random(in: 0..<1) }
@inline(__always) func randInt(_ n: Int) -> Int { n <= 0 ? 0 : Int.random(in: 0..<n) }
