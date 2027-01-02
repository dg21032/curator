import Foundation

/// What somebody wants all their posts to feel like. It leans every set that way, and never rules a photo out.
public struct Vibe: Codable, Hashable, Sendable {
    public static let most = 3
    public var feelings: [Feeling]
    public var words: String

    public init(feelings: [Feeling] = [], words: String = "") {
        self.feelings = feelings
        self.words = words
    }

    /// Feelings a newer version saved are left out, and the rest are kept.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        feelings = ((try? c.decode([String].self, forKey: .feelings)) ?? []).compactMap(Feeling.init(rawValue:))
        words = (try? c.decode(String.self, forKey: .words)) ?? ""
    }

    private var typed: String { words.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var isEmpty: Bool { feelings.isEmpty && typed.isEmpty }
    public var title: String { (feelings.map(\.title) + (typed.isEmpty ? [] : ["“\(typed)”"])).joined(separator: ", ") }

    /// The chosen feelings, and any that the words name.
    public var all: [Feeling] {
        let said = Set(typed.lowercased().split { !$0.isLetter }.map(String.init))
        return feelings + Feeling.allCases.filter { !feelings.contains($0) && !said.isDisjoint(with: $0.names) }
    }

    /// What the phrase model looks for. Things that can be photographed work better than names of feelings.
    public var phrases: [String] { feelings.flatMap(\.scenes) + (typed.isEmpty ? [] : [typed]) }

    /// How well a photo's light and color suit it, 0 to 1. Nil when only words that don't say were given.
    public func light(_ g: Grade) -> Float? {
        let fits = all.map { $0.fit(g) }
        return fits.isEmpty ? nil : fits.max().map { 0.6 * $0 + 0.4 * fits.reduce(0, +) / Float(fits.count) }
    }

    /// Turns any numbers into places from 0 to 1, so it works the same in a library where nothing is a perfect match.
    public static func ranked(_ scores: [String: Float]) -> [String: Float] {
        let order = scores.sorted { ($0.value, $0.key) < ($1.value, $1.key) }
        guard order.count > 1 else { return scores.mapValues { _ in 0.5 } }
        return Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1.key, Float($0) / Float(order.count - 1)) })
    }

    /// A place for each photo between the least and the most fitting. `near` is how close the phrase model puts it.
    public func scores(_ photos: [(grade: Grade, id: String, near: Float?)]) -> [String: Float] {
        guard !isEmpty else { return [:] }
        let seen = Self.ranked(Dictionary(photos.compactMap { p in p.near.map { (p.id, $0) } }, uniquingKeysWith: { first, _ in first }))
        let lit = Self.ranked(Dictionary(photos.compactMap { p in light(p.grade).map { (p.id, $0) } }, uniquingKeysWith: { first, _ in first }))
        var sums: [String: Float] = [:]
        for p in photos {
            // A photo the model hasn't read yet counts as ordinary.
            if lit.isEmpty { sums[p.id] = seen[p.id] ?? 0.5 } else if seen.isEmpty { sums[p.id] = lit[p.id] ?? 0.5 }
            else { sums[p.id] = 0.5 * (seen[p.id] ?? 0.5) + 0.5 * (lit[p.id] ?? 0.5) }
        }
        return Self.ranked(sums)
    }

    /// Adjustments that push photos a little further that way.
    public var look: Look? {
        let some = all.map(\.look)
        guard !some.isEmpty else { return nil }
        let n = Float(some.count)
        func mean(_ part: KeyPath<Look, Float>) -> Float { (some.reduce(0) { $0 + $1[keyPath: part] } / n * 100).rounded() / 100 }
        return Look(warmth: mean(\.warmth), contrast: mean(\.contrast), fade: mean(\.fade), color: mean(\.color))
    }

    /// For songs. The photos decide when the words don't say.
    public func mood(for photos: [PhotoTraits]) -> Mood {
        let own = Mood(photos: photos), some = all.map(\.mood)
        return some.contains(own) ? own : some.first ?? own
    }
}

public enum Feeling: String, Codable, CaseIterable, Identifiable, Sendable {
    case calm, cozy, dreamy, moody, bold, playful, nostalgic, minimal, romantic, adventurous, polished, candid
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }

    public var detail: String {
        switch self {
        case .calm: "Soft light, quiet places"
        case .cozy: "Warm rooms, warm tones"
        case .dreamy: "Haze, pastels, faded blacks"
        case .moody: "Shadows and deep color"
        case .bold: "Strong color, strong contrast"
        case .playful: "Bright, colorful, fun"
        case .nostalgic: "Like old film"
        case .minimal: "Empty space, few colors"
        case .romantic: "Golden light, soft pinks"
        case .adventurous: "Big views, open air"
        case .polished: "Clean, sharp, put together"
        case .candid: "Real moments, real people"
        }
    }

    var names: Set<String> {
        switch self {
        case .calm: ["calm", "calming", "peaceful", "serene", "relaxed", "quiet", "tranquil", "soothing"]
        case .cozy: ["cozy", "cosy", "warm", "homey", "hygge", "comforting"]
        case .dreamy: ["dreamy", "ethereal", "soft", "hazy", "airy", "whimsical"]
        case .moody: ["moody", "dark", "mysterious", "melancholy", "melancholic", "dramatic", "brooding"]
        case .bold: ["bold", "vivid", "powerful", "intense", "edgy", "confident"]
        case .playful: ["playful", "fun", "happy", "joyful", "colorful", "cheerful", "energetic"]
        case .nostalgic: ["nostalgic", "nostalgia", "vintage", "retro", "film", "analog"]
        case .minimal: ["minimal", "minimalist", "clean", "simple"]
        case .romantic: ["romantic", "romance", "love", "tender"]
        case .adventurous: ["adventurous", "adventure", "wild", "free", "wanderlust", "outdoorsy"]
        case .polished: ["polished", "luxury", "luxurious", "elegant", "classy", "expensive", "sleek"]
        case .candid: ["candid", "authentic", "raw", "real", "honest", "unfiltered"]
        }
    }

    var scenes: [String] {
        switch self {
        case .calm: ["still water at dawn", "a quiet empty landscape"]
        case .cozy: ["a warm room with lamps and blankets", "a cup of coffee by a window"]
        case .dreamy: ["soft hazy light and mist", "pastel sky and clouds"]
        case .moody: ["a dark scene with deep shadows", "a city street at night in the rain"]
        case .bold: ["bright saturated colors and strong shapes", "neon lights"]
        case .playful: ["friends laughing and having fun", "colorful balloons and ice cream"]
        case .nostalgic: ["an old film photograph", "a vintage car or a diner"]
        case .minimal: ["a minimalist scene with lots of empty space", "a plain wall with one object"]
        case .romantic: ["a couple at sunset", "flowers and candlelight"]
        case .adventurous: ["hiking in the mountains", "an epic landscape with a road"]
        case .polished: ["elegant fashion and architecture", "a luxury hotel interior"]
        case .candid: ["a candid photo of people in the moment", "everyday life on the street"]
        }
    }

    /// Where the light and color sit, and how much each part matters.
    private var target: [(part: KeyPath<Grade, Float>, at: Float, width: Float)] {
        switch self {
        case .calm: [(\.contrast, 0.14, 0.07), (\.chroma, 0.04, 0.04), (\.middle, 0.68, 0.2)]
        case .cozy: [(\.warmth, 0.08, 0.05), (\.middle, 0.52, 0.2)]
        case .dreamy: [(\.black, 0.38, 0.14), (\.contrast, 0.13, 0.06), (\.middle, 0.72, 0.18)]
        case .moody: [(\.middle, 0.34, 0.15), (\.black, 0.08, 0.14), (\.chroma, 0.04, 0.05)]
        case .bold: [(\.chroma, 0.14, 0.05), (\.contrast, 0.26, 0.08)]
        case .playful: [(\.chroma, 0.12, 0.05), (\.middle, 0.7, 0.18)]
        case .nostalgic: [(\.black, 0.32, 0.12), (\.warmth, 0.05, 0.05), (\.white, 0.88, 0.1)]
        case .minimal: [(\.chroma, 0.02, 0.03), (\.middle, 0.8, 0.2), (\.contrast, 0.12, 0.08)]
        case .romantic: [(\.warmth, 0.09, 0.05), (\.contrast, 0.17, 0.08)]
        case .adventurous: [(\.contrast, 0.22, 0.09), (\.chroma, 0.07, 0.05)]
        case .polished: [(\.contrast, 0.24, 0.08), (\.chroma, 0.04, 0.04), (\.white, 0.97, 0.08)]
        case .candid: [(\.chroma, 0.06, 0.05), (\.contrast, 0.2, 0.09)]
        }
    }

    func fit(_ g: Grade) -> Float {
        let sum = target.reduce(Float(0)) { $0 + powf((g[keyPath: $1.part] - $1.at) / $1.width, 2) }
        return expf(-0.5 * sum / Float(target.count))
    }

    var look: Look {
        switch self {
        case .calm: Look(contrast: -0.2, fade: 0.15, color: -0.15)
        case .cozy: Look(warmth: 0.4, fade: 0.1)
        case .dreamy: Look(warmth: 0.05, contrast: -0.3, fade: 0.45, color: -0.1)
        case .moody: Look(warmth: -0.1, contrast: 0.35, color: -0.25)
        case .bold: Look(contrast: 0.45, color: 0.3)
        case .playful: Look(warmth: 0.1, contrast: 0.1, color: 0.3)
        case .nostalgic: Look(warmth: 0.25, contrast: -0.1, fade: 0.5, color: -0.15)
        case .minimal: Look(contrast: -0.1, fade: 0.1, color: -0.35)
        case .romantic: Look(warmth: 0.45, contrast: -0.1, fade: 0.2, color: 0.05)
        case .adventurous: Look(contrast: 0.25, color: 0.15)
        case .polished: Look(contrast: 0.25, color: -0.1)
        case .candid: Look(contrast: 0.05, fade: 0.1)
        }
    }

    var mood: Mood {
        switch self {
        case .calm, .minimal: .quiet
        case .cozy, .nostalgic, .romantic: .golden
        case .dreamy: .dreamy
        case .moody: .moody
        case .bold: .vivid
        case .playful, .candid: .sunny
        case .adventurous, .polished: .cool
        }
    }
}
