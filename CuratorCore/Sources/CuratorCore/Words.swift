import Foundation

/// Names for what was measured, so a set is called what it looks like.
public enum Words {
    public static func name(of color: Lab) -> String {
        if color.chroma < 0.025 {
            switch color.l {
            case ..<0.3: return "Black"
            case ..<0.5: return "Charcoal"
            case ..<0.72: return "Gray"
            case ..<0.9: return "Silver"
            default: return "White"
            }
        }
        let dark = color.l < 0.45, light = color.l > 0.78, soft = color.chroma < 0.07
        switch color.hue {
        case 15..<45: return dark ? "Oxblood" : light ? "Blush" : soft ? "Dusty rose" : "Red"
        case 45..<65: return dark ? "Rust" : light ? "Peach" : soft ? "Clay" : "Orange"
        case 65..<90: return dark ? "Umber" : light ? "Sand" : soft ? "Tan" : "Amber"
        case 90..<115: return dark ? "Olive" : light ? "Cream" : soft ? "Khaki" : "Yellow"
        case 115..<160: return dark ? "Forest" : light ? "Pistachio" : soft ? "Sage" : "Green"
        case 160..<215: return dark ? "Deep teal" : light ? "Mint" : soft ? "Sea glass" : "Teal"
        case 215..<250: return dark ? "Petrol" : light ? "Pale blue" : soft ? "Slate" : "Sky"
        case 250..<280: return dark ? "Navy" : light ? "Ice blue" : soft ? "Steel" : "Blue"
        case 280..<320: return dark ? "Aubergine" : light ? "Lilac" : soft ? "Mauve" : "Violet"
        default: return dark ? "Plum" : light ? "Pink" : soft ? "Rose" : "Magenta"
        }
    }

    /// The color people would name first: not always the biggest area, because grays fade into the background.
    public static func leading(_ palette: [Swatch]) -> Lab? {
        palette.max { pull($0) < pull($1) }?.color
    }

    /// Light colors are noticed before dark ones: a sunset is named for its sky, not for the ground.
    private static func pull(_ s: Swatch) -> Float { s.weight * (0.03 + s.color.chroma) * (0.5 + s.color.l) }

    public static func light(of grades: [Grade]) -> String {
        guard !grades.isEmpty else { return "" }
        func mean(_ part: KeyPath<Grade, Float>) -> Float { grades.reduce(0) { $0 + $1[keyPath: part] } / Float(grades.count) }
        if mean(\.middle) < 0.38 { return "low light" }
        if mean(\.black) > 0.36, mean(\.white) < 0.93, mean(\.contrast) < 0.2 { return "faded" }
        if mean(\.contrast) > 0.26 { return "high contrast" }
        if mean(\.middle) > 0.78 { return "bright" }
        if mean(\.chroma) > 0.11 { return "vivid" }
        if mean(\.chroma) < 0.045 { return "muted" }
        return "soft light"
    }

    public static func title(for photos: [PhotoTraits], lens: Lens, calendar: Calendar = .current) -> String {
        let palette = Palette.combined(photos.map(\.palette))
        let mono = !photos.isEmpty && photos.allSatisfy(\.grade.isBlackAndWhite)
        let color = mono ? "Black and white" : leading(palette).map(name(of:)) ?? "Untitled"
        let light = light(of: photos.map(\.grade))
        switch lens {
        case .subject:
            if let label = commonLabel(photos) { return "\(label), \(mono ? "black and white" : color.lowercased())" }
        case .story:
            if let days = days(photos.compactMap(\.date), calendar: calendar) { return days }
        case .moment:
            if let date = photos.compactMap(\.date).min() {
                let style = DateFormatter()
                style.calendar = calendar
                style.timeZone = calendar.timeZone
                style.setLocalizedDateFormatFromTemplate("MMMMd")
                return "\(style.string(from: date)), \(mono ? "black and white" : color.lowercased())"
            }
        default: break
        }
        return "\(color), \(light)"
    }

    /// "October 3 – 9", "October 2026" or "2025 – 2026", whichever is as exact as it needs to be.
    public static func days(_ dates: [Date], calendar: Calendar = .current) -> String? {
        guard let first = dates.min(), let last = dates.max() else { return nil }
        let style = DateIntervalFormatter()
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        style.dateTemplate = last.timeIntervalSince(first) < 45 * 86400 ? "MMMMd" : "MMMMyyyy"
        return style.string(from: first, to: last)
    }

    /// Why a set holds together, in words.
    public static func reason(_ match: SetMatch, lens: Lens) -> String {
        if lens == .story { return "In the order it happened" }
        let color = match.color > 0.66, edit = match.edit > 0.72
        if color && edit { return "Close in color and edit" }
        if color { return "Held together by color" }
        if edit { return "Held together by the edit" }
        return lens == .subject ? "Same subject, looks vary" : lens == .moment ? "Same time, looks vary" : "A loose match"
    }

    /// Something Vision saw in most of the photos.
    public static func commonLabel(_ photos: [PhotoTraits]) -> String? { // labels come surest first
        var counts: [String: Int] = [:]
        for p in photos { for l in Set(p.labels) where !tooVague.contains(l) { counts[l, default: 0] += 1 } }
        guard let best = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), best.value * 2 >= photos.count else { return nil }
        let words = best.key.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    private static let tooVague: Set<String> = ["outdoor", "structure", "material", "land", "people", "adult", "indoor", "object", "conveyance", "machine", "textile", "container", "furniture", "wood_processed", "liquid", "raw_glass", "consumer_electronics", "clothing", "art", "decoration"]
}

/// What kind of song suits a set.
public enum Mood: String, Codable, CaseIterable, Sendable {
    case sunny, golden, dreamy, nocturnal, cool, vivid, quiet, moody, monochrome

    public init(photos: [PhotoTraits]) {
        guard !photos.isEmpty else { self = .quiet; return }
        let grades = photos.map(\.grade)
        func mean(_ part: KeyPath<Grade, Float>) -> Float { grades.reduce(0) { $0 + $1[keyPath: part] } / Float(grades.count) }
        let light = mean(\.middle), chroma = mean(\.chroma), warmth = mean(\.warmth), contrast = mean(\.contrast), black = mean(\.black)
        if chroma < 0.016 { self = .monochrome }
        else if light < 0.4 { self = chroma > 0.06 ? .nocturnal : .moody }
        else if chroma > 0.11 { self = warmth > 0.06 ? .sunny : .vivid }
        else if warmth > 0.045 { self = .golden }
        else if black > 0.28, contrast < 0.2 { self = .dreamy }
        else if warmth < -0.02 { self = .cool }
        else { self = light > 0.7 ? .sunny : .quiet }
    }

    public var title: String { self == .monochrome ? "Black and white" : rawValue.capitalized }

    /// Song catalogs can be searched by artist but not by mood, so each mood is a list of artists who sound like it.
    public var artists: [String] {
        switch self {
        case .sunny: ["Vampire Weekend", "Phoenix", "Poolside", "Parcels", "Surf Curse", "Rex Orange County", "Dayglow", "Wallows"]
        case .golden: ["Khruangbin", "Leon Bridges", "Men I Trust", "Mac DeMarco", "Kacey Musgraves", "Allah-Las", "Hermanos Gutiérrez", "Skinshape"]
        case .dreamy: ["Beach House", "Cigarettes After Sex", "Washed Out", "Cocteau Twins", "Alvvays", "Hazel English", "Mazzy Star", "Slowdive"]
        case .nocturnal: ["Kavinsky", "The xx", "Massive Attack", "Chromatics", "The Weeknd", "Jamie xx", "Röyksopp", "Burial"]
        case .cool: ["Tycho", "Bonobo", "ODESZA", "Four Tet", "Caribou", "Maribou State", "Rival Consoles", "Jon Hopkins"]
        case .vivid: ["Dua Lipa", "KAYTRANADA", "Jungle", "Roosevelt", "Little Dragon", "Magdalena Bay", "L'Impératrice", "Chappell Roan"]
        case .quiet: ["Bon Iver", "Novo Amor", "Nils Frahm", "Ólafur Arnalds", "Sufjan Stevens", "Adrianne Lenker", "José González", "Nick Drake"]
        case .moody: ["James Blake", "Lana Del Rey", "Daughter", "Radiohead", "London Grammar", "Portishead", "Keaton Henson", "Agnes Obel"]
        case .monochrome: ["Bill Evans", "Chet Baker", "Miles Davis", "Erik Satie", "Billie Holiday", "Laufey", "Nina Simone", "John Coltrane"]
        }
    }
}
