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

/// Gives one photo the look of another: where its blacks, middle and whites sit, how much color it has, and the tint of its
/// shadows and highlights. In the spirit of Reinhard et al., "Color Transfer between Images" (2001), but with light and tint
/// handled apart, which keeps skies and skin from turning odd colors.
public struct GradeShift: Equatable, Sendable {
    public var from: Grade
    public var to: Grade
    /// 0 leaves the picture alone. 1 goes all the way.
    public var strength: Float
    /// Brightness in and out, both rising.
    private let inputs: [Float]
    private let outputs: [Float]

    public init(from: Grade, to: Grade, strength: Float) {
        self.from = from
        self.to = to
        self.strength = min(max(strength, 0), 1)
        // Nothing moves further than this, so a night photo stays dark and a snowy one stays bright.
        func near(_ own: Float, _ goal: Float, _ limit: Float) -> Float { own + min(max(goal - own, -limit), limit) }
        let black = min(from.black, 0.83), white = max(from.white, black + 0.12), middle = min(max(from.middle, black + 0.05), white - 0.05)
        let newBlack = near(black, to.black, 0.18), newWhite = max(near(white, to.white, 0.18), newBlack + 0.2), range = newWhite - newBlack
        let newMiddle = min(max(near(middle, to.middle, 0.2), newBlack + 0.18 * range), newWhite - 0.18 * range)
        inputs = [0, max(black, 0.001), middle, min(white, 0.999), 1]
        outputs = [newBlack < black ? newBlack : newBlack * 0.8, newBlack, newMiddle, newWhite, newWhite > white ? newWhite : newWhite + (1 - newWhite) * 0.5]
    }

    private func light(_ l: Float) -> Float {
        let i = min(max(inputs.lastIndex { $0 <= l } ?? 0, 0), inputs.count - 2)
        let t = (l - inputs[i]) / max(inputs[i + 1] - inputs[i], 0.0001)
        return outputs[i] + (outputs[i + 1] - outputs[i]) * min(max(t, 0), 1)
    }

    public func apply(_ color: Lab) -> Lab {
        guard strength > 0 else { return color }
        let l = light(color.l)
        func blend(_ v: Float, _ new: Float) -> Float { v + (new - v) * strength }
        let newL = min(max(blend(color.l, l), 0), 1)
        // Black and white photos stay that way, and copying one takes the color out.
        if from.isBlackAndWhite { return Lab(l: newL, a: color.a, b: color.b) }
        if to.isBlackAndWhite { return Lab(l: newL, a: blend(color.a, 0), b: blend(color.b, 0)) }
        // From the tint of the shadows to the tint of the highlights.
        let t = min(max((color.l - from.black) / max(from.white - from.black, 0.05), 0), 1), u = t * t * (3 - 2 * t)
        func mix(_ x: Float, _ y: Float) -> Float { x + (y - x) * u }
        let ownA = mix(from.shadowA, from.highlightA), ownB = mix(from.shadowB, from.highlightB)
        var moveA = (mix(to.shadowA, to.highlightA) - ownA) * 0.85, moveB = (mix(to.shadowB, to.highlightB) - ownB) * 0.85
        let size = (moveA * moveA + moveB * moveB).squareRoot()
        if size > 0.075 { moveA *= 0.075 / size; moveB *= 0.075 / size }
        let ratio = min(max(to.chroma / max(from.chroma, 0.004), 0.55), 1.3)
        // Nearly black and nearly white parts take little tint, or paper and night skies look dyed.
        let edge = min(max(min(l, 1 - l) / 0.1, 0), 1)
        let a = (ownA + (color.a - ownA) * ratio + moveA) * edge + color.a * 0.5 * (1 - edge)
        let b = (ownB + (color.b - ownB) * ratio + moveB) * edge + color.b * 0.5 * (1 - edge)
        return Lab(l: newL, a: blend(color.a, a), b: blend(color.b, b))
    }
}
