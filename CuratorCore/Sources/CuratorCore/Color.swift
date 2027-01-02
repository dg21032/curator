import Foundation

/// A color in OKLab (Björn Ottosson, 2020), where equal distances look about equally different.
public struct Lab: Codable, Hashable, Sendable {
    public var l: Float
    public var a: Float
    public var b: Float

    public init(l: Float, a: Float, b: Float) {
        self.l = l
        self.a = a
        self.b = b
    }

    /// From sRGB, 0 to 1.
    public init(red: Float, green: Float, blue: Float) {
        let r = Lab.linear(red), g = Lab.linear(green), bl = Lab.linear(blue)
        let x = cbrtf(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * bl)
        let y = cbrtf(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * bl)
        let z = cbrtf(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * bl)
        l = 0.2104542553 * x + 0.7936177850 * y - 0.0040720468 * z
        a = 1.9779984951 * x - 2.4285922050 * y + 0.4505937099 * z
        b = 0.0259040371 * x + 0.7827717662 * y - 0.8086757660 * z
    }

    public var chroma: Float { (a * a + b * b).squareRoot() }

    /// 0 to 360 degrees.
    public var hue: Float {
        let degrees = atan2f(b, a) * 180 / .pi
        return degrees < 0 ? degrees + 360 : degrees
    }

    public func distance(to other: Lab) -> Float {
        let x = l - other.l, y = a - other.a, z = b - other.b
        return (x * x + y * y + z * z).squareRoot()
    }

    /// sRGB, 0 to 1, with anything a screen can't show cut off.
    public var rgb: (red: Float, green: Float, blue: Float) {
        let x = l + 0.3963377774 * a + 0.2158037573 * b
        let y = l - 0.1055613458 * a - 0.0638541728 * b
        let z = l - 0.0894841775 * a - 1.2914855480 * b
        let p = x * x * x, q = y * y * y, s = z * z * z
        return (
            Lab.encoded(4.0767416621 * p - 3.3077115913 * q + 0.2309699292 * s),
            Lab.encoded(-1.2684380046 * p + 2.6097574011 * q - 0.3413193965 * s),
            Lab.encoded(-0.0041960863 * p - 0.7034186147 * q + 1.7076147010 * s)
        )
    }

    private static func linear(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4) }

    private static func encoded(_ v: Float) -> Float {
        let c = min(max(v, 0), 1)
        return c <= 0.0031308 ? c * 12.92 : 1.055 * powf(c, 1 / 2.4) - 0.055
    }
}

public struct Swatch: Codable, Hashable, Sendable {
    public var color: Lab
    /// Share of the picture, 0 to 1.
    public var weight: Float

    public init(color: Lab, weight: Float) {
        self.color = color
        self.weight = weight
    }
}

public enum Palette {
    /// The main colors of a picture, biggest first. K-means, started the same way every time so results don't change.
    public static func extract(from pixels: [Lab], count: Int = 5) -> [Swatch] {
        guard let first = pixels.first else { return [] }
        let middle = mean(pixels) ?? first
        var centers = [pixels.min { $0.distance(to: middle) < $1.distance(to: middle) } ?? first]
        var nearest = pixels.map { $0.distance(to: centers[0]) }
        while centers.count < count {
            guard let far = nearest.indices.max(by: { nearest[$0] < nearest[$1] }), nearest[far] > 0.05 else { break }
            centers.append(pixels[far])
            for i in pixels.indices { nearest[i] = min(nearest[i], pixels[i].distance(to: pixels[far])) }
        }
        var counts = [Int](repeating: 0, count: centers.count)
        for _ in 0..<10 {
            var sums = [(Float, Float, Float)](repeating: (0, 0, 0), count: centers.count)
            counts = [Int](repeating: 0, count: centers.count)
            for p in pixels {
                var best = 0
                var bestDistance = Float.infinity
                for (i, c) in centers.enumerated() {
                    let d = p.distance(to: c)
                    if d < bestDistance { bestDistance = d; best = i }
                }
                sums[best].0 += p.l; sums[best].1 += p.a; sums[best].2 += p.b
                counts[best] += 1
            }
            for i in centers.indices where counts[i] > 0 {
                let n = Float(counts[i])
                centers[i] = Lab(l: sums[i].0 / n, a: sums[i].1 / n, b: sums[i].2 / n)
            }
        }
        let total = Float(pixels.count)
        let found = zip(centers, counts).filter { $0.1 > 0 }.map { Swatch(color: $0.0, weight: Float($0.1) / total) }
        return merge(found.sorted { $0.weight > $1.weight }, closerThan: 0.045)
    }

    /// One palette for several pictures.
    public static func combined(_ palettes: [[Swatch]], count: Int = 5) -> [Swatch] {
        guard !palettes.isEmpty else { return [] }
        let share = 1 / Float(palettes.count)
        let all = palettes.flatMap { $0.map { Swatch(color: $0.color, weight: $0.weight * share) } }.sorted { $0.weight > $1.weight }
        var merged = merge(all, closerThan: 0.11)
        merged = Array(merged.prefix(count))
        let total = merged.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return [] }
        return merged.map { Swatch(color: $0.color, weight: $0.weight / total) }
    }

    /// How different two palettes are. Each color looks for its closest partner on the other side, counted by how much
    /// of the picture it covers. This is the relaxed form of earth mover's distance. Hue counts more than lightness,
    /// because a pale and a deep orange go together, and an orange and a green of the same lightness don't.
    public static func distance(_ x: [Swatch], _ y: [Swatch]) -> Float {
        guard !x.isEmpty, !y.isEmpty else { return 1 }
        return (oneWay(x, y) + oneWay(y, x)) / 2
    }

    /// Measured on sample photos: at 2.5 the closest different looks are 1.3 times as far apart as matching ones, and at 1 they overlap.
    private static let hueWeight: Float = 2.5

    private static func oneWay(_ x: [Swatch], _ y: [Swatch]) -> Float {
        var total: Float = 0, weight: Float = 0
        for s in x {
            var best = Float.infinity
            for t in y {
                let l = s.color.l - t.color.l, a = (s.color.a - t.color.a) * hueWeight, b = (s.color.b - t.color.b) * hueWeight
                best = min(best, l * l + a * a + b * b)
            }
            // A red cup on a white wall is a red picture, so color counts for more than its area.
            let w = s.weight * (1 + 10 * min(s.color.chroma, 0.2))
            total += best.squareRoot() * w
            weight += w
        }
        return weight > 0 ? total / weight : 1
    }

    private static func merge(_ swatches: [Swatch], closerThan limit: Float) -> [Swatch] {
        var kept: [Swatch] = []
        for s in swatches {
            if let i = kept.firstIndex(where: { $0.color.distance(to: s.color) < limit }) {
                let old = kept[i], total = old.weight + s.weight
                func mix(_ p: Float, _ q: Float) -> Float { total > 0 ? (p * old.weight + q * s.weight) / total : p }
                kept[i] = Swatch(color: Lab(l: mix(old.color.l, s.color.l), a: mix(old.color.a, s.color.a), b: mix(old.color.b, s.color.b)), weight: total)
            } else {
                kept.append(s)
            }
        }
        return kept.sorted { $0.weight > $1.weight }
    }

    static func mean(_ colors: [Lab]) -> Lab? {
        guard !colors.isEmpty else { return nil }
        let n = Float(colors.count)
        return Lab(l: colors.reduce(0) { $0 + $1.l } / n, a: colors.reduce(0) { $0 + $1.a } / n, b: colors.reduce(0) { $0 + $1.b } / n)
    }
}
