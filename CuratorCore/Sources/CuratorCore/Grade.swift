import Foundation

/// What a filter or an edit does to a picture, apart from what the picture shows: how deep the blacks are, how bright
/// the whites, how much contrast and color, and the tint of the shadows and the highlights.
public struct Grade: Codable, Hashable, Sendable {
    public var black: Float
    public var white: Float
    public var middle: Float
    public var contrast: Float
    public var chroma: Float
    public var shadowA: Float
    public var shadowB: Float
    public var highlightA: Float
    public var highlightB: Float
    /// Averages and spreads, for moving one picture's look onto another.
    public var mean: Lab
    public var spread: Lab

    public init(pixels: [Lab]) {
        guard !pixels.isEmpty else {
            black = 0; white = 1; middle = 0.5; contrast = 0.2; chroma = 0
            shadowA = 0; shadowB = 0; highlightA = 0; highlightB = 0
            mean = Lab(l: 0.5, a: 0, b: 0); spread = Lab(l: 0.2, a: 0.02, b: 0.02)
            return
        }
        let light = pixels.map(\.l).sorted()
        func at(_ share: Float) -> Float { light[min(light.count - 1, Int(Float(light.count) * share))] }
        black = at(0.02)
        white = at(0.98)
        middle = at(0.5)
        let average = Palette.mean(pixels)!
        mean = average
        let n = Float(pixels.count)
        func deviation(_ part: KeyPath<Lab, Float>) -> Float {
            (pixels.reduce(Float(0)) { $0 + powf($1[keyPath: part] - average[keyPath: part], 2) } / n).squareRoot()
        }
        spread = Lab(l: deviation(\.l), a: deviation(\.a), b: deviation(\.b))
        contrast = spread.l
        chroma = pixels.reduce(Float(0)) { $0 + $1.chroma } / n
        let low = at(0.3), high = at(0.7)
        let shadows = Palette.mean(pixels.filter { $0.l <= low }) ?? average
        let highlights = Palette.mean(pixels.filter { $0.l >= high }) ?? average
        shadowA = shadows.a; shadowB = shadows.b
        highlightA = highlights.a; highlightB = highlights.b
    }

    public var isBlackAndWhite: Bool { chroma < 0.012 }

    /// Above 0 is warm, below 0 is cool.
    public var warmth: Float { mean.b + 0.5 * mean.a }

    /// Each part is divided by how much it usually varies between photos, so none of them drowns out the rest.
    public func distance(to other: Grade) -> Float {
        func part(_ x: Float, _ y: Float, _ usual: Float, _ weight: Float) -> Float {
            let d = (x - y) / usual
            return d * d * weight
        }
        var sum: Float = part(black, other.black, 0.12, 1.2)
        sum += part(white, other.white, 0.12, 0.8)
        sum += part(middle, other.middle, 0.2, 0.8)
        sum += part(contrast, other.contrast, 0.07, 1)
        sum += part(chroma, other.chroma, 0.04, 1.2)
        sum += part(shadowA, other.shadowA, 0.03, 0.6)
        sum += part(shadowB, other.shadowB, 0.04, 0.8)
        sum += part(highlightA, other.highlightA, 0.03, 0.6)
        sum += part(highlightB, other.highlightB, 0.04, 0.8)
        return (sum / 7.8).squareRoot()
    }
}

/// Moves a picture's color toward a shared look, after Reinhard et al., "Color Transfer between Images" (2001), in OKLab.
public struct GradeShift: Equatable, Sendable {
    public var from: Grade
    public var to: Lab
    public var toSpread: Lab
    /// 0 leaves the picture alone. 1 moves it all the way.
    public var strength: Float

    public init(from: Grade, toward target: [Grade], strength: Float) {
        self.from = from
        self.strength = min(max(strength, 0), 1)
        to = Palette.mean(target.map(\.mean)) ?? from.mean
        toSpread = Palette.mean(target.map(\.spread)) ?? from.spread
    }

    public func apply(_ color: Lab) -> Lab {
        func ratio(_ target: Float, _ own: Float) -> Float { min(max(target / max(own, 0.004), 0.7), 1.4) }
        func move(_ v: Float, _ own: Float, _ goal: Float, _ r: Float) -> Float { v + ((v - own) * r + goal - v) * strength }
        // Brightness moves half as far as color. A night photo should stay one.
        let goalL = from.mean.l + (to.l - from.mean.l) * 0.5
        var l = move(color.l, from.mean.l, goalL, ratio(toSpread.l, from.spread.l))
        // Pure black and white stay put, so nothing looks washed out by accident.
        let edge = min(max(min(color.l, 1 - color.l) / 0.15, 0), 1)
        l = color.l + (l - color.l) * edge
        // Black and white photos stay black and white.
        guard !from.isBlackAndWhite else { return Lab(l: min(max(l, 0), 1), a: color.a, b: color.b) }
        let a = move(color.a, from.mean.a, to.a, ratio(toSpread.a, from.spread.a))
        let b = move(color.b, from.mean.b, to.b, ratio(toSpread.b, from.spread.b))
        return Lab(l: min(max(l, 0), 1), a: color.a + (a - color.a) * edge, b: color.b + (b - color.b) * edge)
    }

    /// A lookup table for Core Image's color cube: red changes fastest, four numbers for each color.
    public func cube(size: Int = 32) -> [Float] {
        var table = [Float]()
        table.reserveCapacity(size * size * size * 4)
        let top = Float(size - 1)
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    let out = apply(Lab(red: Float(r) / top, green: Float(g) / top, blue: Float(b) / top)).rgb
                    table.append(out.red); table.append(out.green); table.append(out.blue); table.append(1)
                }
            }
        }
        return table
    }
}
