import CuratorCore
import NaturalLanguage
import Vision

/// Which of Vision's labels a typed word could mean: "sea" finds ocean, "pup" finds dog. Uses the word vectors built into
/// iOS, so nothing is sent anywhere.
enum Meanings {
    private static let labels: [(id: String, parts: [String])] = ((try? VNClassifyImageRequest().supportedIdentifiers()) ?? []).map { ($0, $0.split(separator: "_").map(String.init)) }
    private static let vectors = NLEmbedding.wordEmbedding(for: .english)

    static func of(_ words: [String]) -> [String: [String: Float]] {
        Dictionary(uniqueKeysWithValues: words.map { ($0, labels(for: $0)) })
    }

    /// A label with the word in it is best. Then what people usually mean by it. Only then the closest words, and strictly,
    /// because vectors put a puppy nearer to a kitten than to a dog. tools/words_check.swift shows the numbers.
    static func labels(for word: String) -> [String: Float] {
        let forms = singular(word)
        var found: [String: Float] = [:]
        for label in labels where !forms.isDisjoint(with: label.parts) { found[label.id] = 1 }
        for form in forms { for other in meant[form] ?? [] { for label in labels where label.parts.contains(other) || label.id == other { found[label.id] = max(found[label.id] ?? 0, 0.95) } } }
        guard found.isEmpty, let vectors else { return found }
        for label in labels where label.parts.count == 1 {
            let near = forms.filter { vectors.contains($0) }.map { vectors.distance(between: $0, and: label.id) }.min() ?? 2
            if near < 0.88 { found[label.id] = Float(min(0.9, 0.6 + (0.88 - near) * 2)) }
        }
        return found
    }

    private static let meant: [String: [String]] = [
        "sea": ["ocean", "shore", "beach", "water_body", "sailboat"], "ocean": ["shore", "water_body"], "seaside": ["ocean", "shore", "beach"], "coast": ["ocean", "shore", "beach", "cliff"], "lake": ["water_body", "shore"], "water": ["ocean", "waterfall", "river", "lake"],
        "puppy": ["dog"], "pup": ["dog"], "kitten": ["cat"], "pet": ["dog", "cat"], "animal": ["dog", "cat", "bird", "horse", "mammal"],
        "city": ["cityscape", "skyscraper", "building", "street"], "urban": ["cityscape", "skyscraper", "building", "street", "alley"], "downtown": ["cityscape", "skyscraper", "street"], "skyline": ["cityscape", "skyscraper"],
        "architecture": ["building", "skyscraper", "tower", "bridge", "arch", "dome", "stairs", "house"], "brutalist": ["building", "skyscraper"], "interior": ["interior_room", "living_room", "bedroom", "furniture"], "home": ["interior_room", "living_room", "bedroom", "house"],
        "nature": ["forest", "mountain", "waterfall", "flower", "foliage", "tree", "grass", "river"], "landscape": ["mountain", "hill", "forest", "desert", "ocean", "canyon", "grass"], "woods": ["forest", "tree"], "tree": ["forest"], "plant": ["foliage", "flower", "houseplant"], "garden": ["flower", "foliage"],
        "sky": ["blue_sky", "night_sky", "cloudy", "sunset_sunrise"], "cloud": ["cloudy"], "star": ["night_sky"], "fog": ["haze"], "mist": ["haze"], "sun": ["sunset_sunrise"],
        "cafe": ["coffee", "restaurant"], "brunch": ["food", "coffee"], "dinner": ["food", "restaurant", "wine"], "drink": ["cocktail", "wine", "beer"], "dessert": ["cake", "ice_cream", "chocolate"],
        "party": ["celebration", "balloon", "confetti", "nightclub", "cocktail"], "birthday": ["birthday_cake", "balloon", "celebration"], "concert": ["concert", "performance", "stage"], "music": ["concert", "musical_instrument", "guitar"],
        "travel": ["airplane", "airport", "luggage", "landmark"], "road": ["road", "street", "highway"], "street": ["sidewalk", "crosswalk", "alley"], "fashion": ["clothing", "dress", "shoes", "handbag"], "outfit": ["clothing", "dress", "shoes"],
        "gym": ["gym", "workout"], "fitness": ["gym", "workout"], "baby": ["baby", "child"], "kid": ["child"], "children": ["child"], "couple": ["wedding", "people"], "art": ["painting", "sculpture", "graffiti"], "car": ["automobile"],
    ]

    private static func singular(_ word: String) -> Set<String> {
        var forms: Set<String> = [word]
        if word.hasSuffix("ies"), word.count > 4 { forms.insert(word.dropLast(3) + "y") }
        if word.hasSuffix("es"), word.count > 4 { forms.insert(String(word.dropLast(2))) }
        if word.hasSuffix("s"), word.count > 3 { forms.insert(String(word.dropLast())) }
        return forms
    }
}
