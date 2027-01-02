import Foundation

/// What someone typed they'd like, such as "moody beach at sunset last summer". Colors, light and dates are checked against
/// what was measured. Every other word is matched to what Vision saw in the photos.
public struct Wish: Sendable, Equatable {
    public enum Light: String, Sendable, CaseIterable { case dark, bright, moody, soft, vivid, muted, faded, contrast, warm, cool, mono }

    /// Apple has no label for rain, so weather is what usually shows with it, or else how the light looks.
    public enum Weather: String, Sendable, CaseIterable {
        case rainy, stormy, cloudy, foggy, snowy, sunny

        var labels: Set<String> {
            switch self {
            case .rainy: ["umbrella", "storm", "thunderstorm", "poncho"]
            case .stormy: ["storm", "thunderstorm", "lightning"]
            case .cloudy: ["cloudy", "storm", "haze"]
            case .foggy: ["haze"]
            case .snowy: ["snow", "blizzard", "snowman", "ice", "glacier", "skiing", "snowshoe"]
            case .sunny: ["blue_sky", "sun", "sunbathing"]
            }
        }
    }

    public private(set) var colors: [String] = []
    public private(set) var light: [Light] = []
    /// Hours of the day, 0 to 23.
    public private(set) var hours: Set<Int> = []
    public private(set) var timeName: String?
    public private(set) var months: Set<Int> = []
    public private(set) var monthName: String?
    public private(set) var years: Set<Int> = []
    public private(set) var wantsPeople = false
    public private(set) var places: [NamedPlace] = []
    public private(set) var weather: [Weather] = []
    /// What's left without places and dates, in the order it was typed, for the phrase model: "dog in the snow".
    public private(set) var phrase = ""
    /// Words about what's in the photo.
    public private(set) var subjects: [String] = []

    public var isEmpty: Bool { colors.isEmpty && light.isEmpty && hours.isEmpty && months.isEmpty && years.isEmpty && subjects.isEmpty && !wantsPeople && places.isEmpty && weather.isEmpty }
    /// Asks for a time or a place and nothing that has to be in the picture, so the closest photos there are will do.
    public var isLoose: Bool { subjects.isEmpty && (!places.isEmpty || !years.isEmpty || !months.isEmpty) }

    /// `here` is where the person's photos were taken. It helps tell places from ordinary words.
    public init(_ text: String, here: Set<Spot> = [], now: Date = Date(), calendar: Calendar = .current) {
        let typed = text.lowercased().replacingOccurrences(of: "’", with: "'").split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
        let (found, left) = Atlas.shared.places(in: typed, here: here)
        places = found
        var words = left
        let all = " " + words.joined(separator: " ") + " "
        func take(_ phrase: String) -> Bool {
            guard all.contains(" \(phrase) ") else { return false }
            let parts = phrase.split(separator: " ").map(String.init)
            if let i = words.indices.first(where: { i in i + parts.count <= words.count && Array(words[i..<i + parts.count]) == parts }) { words.removeSubrange(i..<i + parts.count) }
            return true
        }
        let year = calendar.component(.year, from: now)
        if take("last year") { years.insert(year - 1) }
        if take("this year") { years.insert(year) }
        for season in Self.seasons {
            for (phrase, offset) in [("last \(season.name)", -1), ("this \(season.name)", 0), (season.name, nil as Int?)] where months.isEmpty && take(phrase) {
                months = season.months
                monthName = season.name
                // "Last summer" is the newest one that's over.
                if let offset {
                    let month = calendar.component(.month, from: now), isOver = month > (season.months.max() ?? 12)
                    years.insert(offset == 0 ? year : isOver ? year : year - 1)
                }
            }
        }
        for phrase in ["black and white", "b w", "monochrome", "grayscale", "greyscale"] where take(phrase) { light.append(.mono); break }
        for (phrase, name, range) in Self.times where take(phrase) {
            hours.formUnion(range)
            if timeName == nil { timeName = name }
            if phrase == "golden hour" { light.append(.warm) }
        }
        for (i, month) in Self.months.enumerated() where take(month) || (month != "may" && take(String(month.prefix(3)))) {
            months.insert(i + 1)
            monthName = month.capitalized
        }
        phrase = Self.phrase(from: typed, without: Set(typed).subtracting(words).subtracting(Self.keep), places: places)
        for word in words {
            if let w = Self.weathers[word] { if !weather.contains(w) { weather.append(w) } }
            else if let n = Int(word), (1990...year + 1).contains(n) { years.insert(n) }
            else if let l = Self.lights[word] { if !light.contains(l) { light.append(l) } }
            else if let color = Self.colors[word] { if !colors.contains(color) { colors.append(color) } }
            else if Self.people.contains(word) { wantsPeople = true; subjects.append(word) }
            else if word.count > 2, !Self.filler.contains(word), !subjects.contains(word) { subjects.append(word) }
        }
    }

    /// Only the place and the dates, to know which photos are worth looking at first.
    public var facts: Wish {
        var w = Wish("")
        w.places = places
        w.months = months
        w.years = years
        return w
    }

    /// The phrase model decides whenever something has to be in the picture. Colors and light alone are measured better.
    public var needsPhrase: Bool { !phrase.isEmpty && (!subjects.isEmpty || !weather.isEmpty) }

    /// Time and look words stay, because "city at night" isn't just a city. Leading and trailing small words go.
    private static let keep: Set<String> = ["sunset", "sunrise", "dawn", "dusk", "night", "nights", "golden", "hour", "black", "and", "white", "monochrome"]
    private static let small: Set<String> = ["the", "a", "an", "and", "or", "of", "in", "at", "on", "with", "from", "for", "to", "by", "near", "around", "my", "our", "some", "all", "only", "just", "me", "us", "show", "make", "give", "find", "want", "i", "please", "last", "this", "during", "taken"]
    private static let padding: Set<String> = ["photo", "photos", "picture", "pictures", "pics", "pic", "shots", "shot", "images", "image", "set", "post", "carousel", "instagram", "vibe", "vibes", "aesthetic", "feel", "trip", "vacation", "holiday"]

    private static func phrase(from typed: [String], without gone: Set<String>, places: [NamedPlace]) -> String {
        let named = Set(places.flatMap { $0.name.lowercased().split(separator: " ").map(String.init) })
        var words = typed.filter { !gone.contains($0) && !padding.contains($0) && !named.contains($0) && Int($0) == nil }
        while let first = words.first, small.contains(first) { words.removeFirst() }
        while let last = words.last, small.contains(last) { words.removeLast() }
        return words.joined(separator: " ")
    }

    /// 0 to 1 from how much closer a photo is to the phrase than to ordinary descriptions. On 1,000 labeled photos, most
    /// real matches were 0.08 or more apart, and 99 in 100 wrong ones were less. See tools/model/build.py.
    public static func match(_ margin: Float) -> Float { min(max((margin - 0.035) / 0.075, 0), 1) }

    /// What was understood, to show before a set is made.
    public var summary: [String] {
        var all: [String] = subjects
        all += weather.map { $0.rawValue }
        all += colors
        for l in light { all.append(l == .mono ? "black and white" : l == .contrast ? "high contrast" : l.rawValue) }
        if let timeName { all.append(timeName) }
        if let monthName { all.append(monthName) }
        all += years.sorted().map { String($0) }
        all += places.map { "in " + $0.name }
        return all
    }

    /// 0 to 1, or nil when nothing was asked for. `meanings` says how well each of Vision's labels fits each subject word.
    /// `match` is how well the phrase model says it fits, when it has seen the photo.
    public func score(_ photo: PhotoTraits, spot: Spot? = nil, match: Float? = nil, meanings: [String: [String: Float]], calendar: Calendar = .current) -> Float? {
        guard !isEmpty else { return nil }
        var total: Float = 0, weight: Float = 0
        func add(_ value: Float, _ w: Float) { total += min(max(value, 0), 1) * w; weight += w }
        // Places and dates are facts, so a photo from another time doesn't fit at all.
        if !places.isEmpty {
            guard let spot, places.contains(where: { $0.contains(spot) }) else { return 0 }
        }
        if !months.isEmpty || !years.isEmpty {
            guard let date = photo.date else { return 0 }
            let parts = calendar.dateComponents([.year, .month], from: date)
            if !months.isEmpty, !months.contains(parts.month ?? 0) { return 0 }
            if !years.isEmpty, !years.contains(parts.year ?? 0) { return 0 }
        }
        if !hours.isEmpty {
            guard let date = photo.date else { return 0 }
            add(hours.contains(calendar.component(.hour, from: date)) ? 1 : 0, subjects.isEmpty ? 0.7 : 0.4)
        }
        // With a subject, how it looks only helps to choose between photos of it.
        let look: Float = subjects.isEmpty ? 1 : 0.5
        for l in light { add(Self.fit(l, photo.grade), look) }
        for w in weather where match == nil || subjects.isEmpty {
            let seen = max(photo.labels.contains(where: w.labels.contains) ? 1 : Self.fit(w, photo.grade) * 0.5, match ?? 0)
            add(seen, 1.6)
        }
        for name in colors { add(Self.fit(name, photo.palette), look) }
        // What's in the photo matters most. The phrase model reads it all at once, and a label that says the same helps.
        if let match, !subjects.isEmpty {
            let named = subjects.map { word in photo.labels.map { meanings[word]?[$0] ?? 0 }.max() ?? 0 }
            let labeled = named.reduce(0, +) / Float(named.count)
            add(max(match, min(1, labeled * 0.75 + match * 0.5)), 2.4)
        } else {
        for word in subjects {
            let known = meanings[word] ?? [:]
            var best = photo.labels.map { known[$0] ?? 0 }.max() ?? 0
            if Self.people.contains(word), photo.faces > 0 { best = 1 }
            add(best, 1.6)
        }
        }
        return weight > 0 ? total / weight : 1 // only a place or a time was asked for
    }

    private static func fit(_ weather: Weather, _ g: Grade) -> Float {
        if g.isBlackAndWhite { return 0.3 }
        let gray = (fit(.muted, g) + fit(.cool, g) + min(max((0.85 - g.white) / 0.25, 0), 1)) / 3
        switch weather {
        case .rainy, .stormy: return gray
        case .cloudy: return (gray + fit(.soft, g)) / 2
        case .foggy: return (fit(.soft, g) + fit(.faded, g) + fit(.muted, g)) / 3
        case .snowy: return fit(.bright, g) * fit(.muted, g)
        case .sunny: return (fit(.bright, g) + fit(.warm, g) + fit(.vivid, g)) / 3
        }
    }

    private static func fit(_ light: Light, _ g: Grade) -> Float {
        /// 0 at `low`, 1 at `high`, and the other way around when high is smaller.
        func ramp(_ v: Float, _ low: Float, _ high: Float) -> Float { min(max((v - low) / (high - low), 0), 1) }
        switch light {
        case .dark: return ramp(g.middle, 0.6, 0.35)
        case .bright: return ramp(g.middle, 0.55, 0.78)
        case .moody: return (ramp(g.middle, 0.68, 0.42) + ramp(g.chroma, 0.12, 0.05)) / 2
        case .soft: return (ramp(g.contrast, 0.28, 0.16) + ramp(g.chroma, 0.13, 0.07)) / 2
        case .vivid: return ramp(g.chroma, 0.05, 0.12)
        case .muted: return g.isBlackAndWhite ? 0.3 : ramp(g.chroma, 0.1, 0.045)
        case .faded: return (ramp(g.black, 0.15, 0.32) + ramp(g.contrast, 0.27, 0.17)) / 2
        case .contrast: return ramp(g.contrast, 0.17, 0.28)
        case .warm: return ramp(g.warmth, 0, 0.07)
        case .cool: return ramp(g.warmth, 0.01, -0.05)
        case .mono: return g.isBlackAndWhite ? 1 : 0
        }
    }

    /// The share of the photo in that color. A third of it is plenty.
    private static func fit(_ name: String, _ palette: [Swatch]) -> Float {
        let share = palette.reduce(Float(0)) { $0 + (isColor(name, $1.color) ? $1.weight : 0) }
        return min(share / 0.33, 1)
    }

    static func isColor(_ name: String, _ c: Lab) -> Bool {
        let hue = c.hue, colorful = c.chroma > 0.035
        switch name {
        case "black": return c.l < 0.28 && c.chroma < 0.05
        case "white": return c.l > 0.88 && c.chroma < 0.04
        case "gray": return c.chroma < 0.03 && (0.3...0.88).contains(c.l)
        case "red": return colorful && (hue < 40 || hue > 350) && c.l < 0.75
        case "pink": return colorful && (hue < 35 || hue > 325) && c.l > 0.6
        case "orange": return colorful && (40..<78).contains(hue) && c.l > 0.5
        case "brown": return c.chroma > 0.025 && (35..<95).contains(hue) && c.l < 0.58
        case "beige": return (0.015..<0.09).contains(c.chroma) && (45..<110).contains(hue) && c.l > 0.7
        case "yellow": return colorful && (78..<115).contains(hue) && c.l > 0.6
        case "green": return c.chroma > 0.025 && (115..<175).contains(hue)
        case "teal": return colorful && (175..<225).contains(hue)
        case "blue": return colorful && (215..<285).contains(hue)
        case "purple": return colorful && (285..<335).contains(hue)
        default: return false
        }
    }

    private static let colors: [String: String] = [
        "black": "black", "white": "white", "gray": "gray", "grey": "gray", "silver": "gray", "red": "red", "crimson": "red", "burgundy": "red", "pink": "pink", "blush": "pink", "rose": "pink",
        "orange": "orange", "terracotta": "orange", "rust": "orange", "amber": "orange", "peach": "orange", "brown": "brown", "earthy": "brown", "earth": "brown", "beige": "beige", "cream": "beige", "sand": "beige", "tan": "beige", "neutral": "beige",
        "yellow": "yellow", "gold": "yellow", "green": "green", "olive": "green", "sage": "green", "teal": "teal", "turquoise": "teal", "cyan": "teal", "blue": "blue", "navy": "blue", "purple": "purple", "violet": "purple", "lilac": "purple", "lavender": "purple",
    ]
    private static let lights: [String: Light] = [
        "dark": .dark, "dim": .dark, "shadowy": .dark, "bright": .bright, "light": .bright, "airy": .bright, "moody": .moody, "gloomy": .moody, "dramatic": .contrast, "soft": .soft, "dreamy": .soft, "gentle": .soft, "calm": .soft,
        "vivid": .vivid, "colorful": .vivid, "colourful": .vivid, "vibrant": .vivid, "bold": .vivid, "muted": .muted, "minimal": .muted, "subtle": .muted, "faded": .faded, "film": .faded, "vintage": .faded, "retro": .faded,
        "contrast": .contrast, "contrasty": .contrast, "punchy": .contrast, "warm": .warm, "golden": .warm, "cozy": .warm, "cool": .cool, "cold": .cool, "icy": .cool, "mono": .mono, "bw": .mono,
    ]
    private static let weathers: [String: Weather] = [
        "rain": .rainy, "rainy": .rainy, "raining": .rainy, "rainfall": .rainy, "wet": .rainy, "drizzle": .rainy, "drizzly": .rainy, "storm": .stormy, "stormy": .stormy, "thunder": .stormy, "cloudy": .cloudy, "overcast": .cloudy, "clouds": .cloudy,
        "fog": .foggy, "foggy": .foggy, "mist": .foggy, "misty": .foggy, "hazy": .foggy, "snow": .snowy, "snowy": .snowy, "sunny": .sunny, "sunshine": .sunny,
    ]
    private static let times: [(String, String, Set<Int>)] = [
        ("golden hour", "golden hour", [6, 7, 17, 18, 19, 20]), ("sunrise", "sunrise", [5, 6, 7]), ("dawn", "dawn", [4, 5, 6, 7]), ("sunset", "sunset", [17, 18, 19, 20, 21]), ("dusk", "dusk", [18, 19, 20, 21]),
        ("morning", "morning", [5, 6, 7, 8, 9, 10, 11]), ("afternoon", "afternoon", [12, 13, 14, 15, 16, 17]), ("evening", "evening", [17, 18, 19, 20, 21, 22]), ("night", "night", [20, 21, 22, 23, 0, 1, 2, 3, 4]), ("nights", "night", [20, 21, 22, 23, 0, 1, 2, 3, 4]),
    ]
    private static let seasons: [(name: String, months: Set<Int>)] = [("spring", [3, 4, 5]), ("summer", [6, 7, 8]), ("fall", [9, 10, 11]), ("autumn", [9, 10, 11]), ("winter", [12, 1, 2])]
    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    static let people: Set<String> = ["people", "person", "portrait", "portraits", "selfie", "selfies", "friends", "family", "faces", "face", "me", "us"]
    private static let filler: Set<String> = [
        "the", "and", "with", "from", "for", "that", "this", "some", "photo", "photos", "picture", "pictures", "pics", "shots", "shot", "images", "image", "set", "vibe", "vibes", "vibey", "feel", "feeling", "look", "looks", "looking", "aesthetic", "mood",
        "style", "tone", "tones", "toned", "color", "colors", "colour", "colours", "like", "want", "give", "make", "post", "carousel", "instagram", "where", "when", "are", "have", "has", "very", "really", "kind", "type", "lots", "all", "only", "just", "not", "nice", "good", "best", "cool-looking",
        "last", "hour", "time", "taken", "please", "something", "mostly", "high", "low", "but", "into", "over", "about", "around", "near", "one", "two", "any", "more", "in", "at", "on", "to", "day", "days", "trip", "trips", "travel", "vacation", "holiday", "weather", "while", "during",
    ]
}
