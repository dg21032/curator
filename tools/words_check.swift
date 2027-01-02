// Shows which of Vision's labels each word gets, to set the limit in App/Meanings.swift. Runs on a Mac.
import NaturalLanguage
import Vision
let labels = (try? VNClassifyImageRequest().supportedIdentifiers()) ?? []
let vectors = NLEmbedding.wordEmbedding(for: .english)!
print("labels", labels.count)
print("ALL", labels.joined(separator: " "))
for word in ["sea", "beach", "sunset", "puppy", "coffee", "street", "architecture", "forest", "snow", "party", "wedding", "food", "car", "flowers", "city", "hiking", "giraffe", "brutalist", "cafe", "skateboarding"] {
    var near: [(String, Double)] = []
    for label in labels {
        let parts = label.split(separator: "_").map(String.init)
        var d = Double.infinity
        for p in parts where vectors.contains(p) && vectors.contains(word) { d = min(d, vectors.distance(between: word, and: p)) }
        near.append((label, d))
    }
    near.sort { $0.1 < $1.1 }
    print(word, near.prefix(9).map { "\($0.0) \(String(format: "%.2f", $0.1))" }.joined(separator: ", "))
}
