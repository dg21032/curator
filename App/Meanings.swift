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

    static func labels(for word: String) -> [String: Float] {
        let forms = singular(word)
        var found: [String: Float] = [:]
        for label in labels {
            if !forms.isDisjoint(with: label.parts) || forms.contains(label.parts.joined(separator: " ")) { found[label.id] = 1; continue }
            guard let vectors else { continue }
            // The closest word in the label, a little less when the label has others too.
            var near = Double.infinity
            for form in forms where vectors.contains(form) { for part in label.parts where vectors.contains(part) { near = min(near, vectors.distance(between: form, and: part)) } }
            let strength = Float((closeEnough - near) / 0.3) * (label.parts.count > 1 ? 0.85 : 1)
            if strength > 0.3 { found[label.id] = min(strength, 0.95) }
        }
        return found
    }

    /// See tools/words_check.swift for how words and labels spread out.
    private static let closeEnough = 0.95

    private static func singular(_ word: String) -> Set<String> {
        var forms: Set<String> = [word]
        if word.hasSuffix("ies"), word.count > 4 { forms.insert(word.dropLast(3) + "y") }
        if word.hasSuffix("es"), word.count > 4 { forms.insert(String(word.dropLast(2))) }
        if word.hasSuffix("s"), word.count > 3 { forms.insert(String(word.dropLast())) }
        return forms
    }
}
