import CoreML
import CuratorCore
import Vision

/// Matches photos to phrases with TinyCLIP (Microsoft, MIT license), on the phone. Each photo is read once during the scan.
/// A phrase is read when somebody types one. tools/model/build.py measures and converts it.
enum Topic {
    private static func model(_ name: String) -> MLModel? {
        guard let file = Bundle.main.url(forResource: name, withExtension: "mlmodelc") else { return nil }
        let settings = MLModelConfiguration()
        #if targetEnvironment(simulator)
        settings.computeUnits = .cpuOnly
        #else
        settings.computeUnits = .cpuAndNeuralEngine // the graphics chip isn't allowed in the background
        #endif
        do { return try MLModel(contentsOf: file, configuration: settings) } catch {
            Analyzer.log.error("FAILED model \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static let photos = model("PhotoEncoder").flatMap { try? VNCoreMLModel(for: $0) }
    /// What ordinary descriptions have in common, like "a photo of an object". A phrase has to be closer than that.
    private static let plain: [Float] = Bundle.main.url(forResource: "plain", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([Float].self, from: $0) } ?? []
    private static let plainSize = plain.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()

    static var canRead: Bool { photos != nil }

    static func request() -> VNCoreMLRequest? {
        photos.map { model in
            let request = VNCoreMLRequest(model: model)
            request.imageCropAndScaleOption = .scaleFill // squashed, so nothing at the edges is missed
            return request
        }
    }

    static func numbers(_ request: VNCoreMLRequest?) -> ContentPrint? {
        guard let found = (request?.results?.first as? VNCoreMLFeatureValueObservation)?.featureValue.multiArrayValue else { return nil }
        return ContentPrint((0..<found.count).map { found[$0].floatValue })
    }

    /// The phrase in the same numbers as photos, averaged over a few ways to say it.
    static func phrase(_ text: String) -> [Float]? {
        guard let words = model("WordEncoder") else { return nil }
        var total: [Float] = []
        for way in [text, "a photo of \(text)", "a \(text) photo"] {
            guard let input = try? MLMultiArray(shape: [1, NSNumber(value: Tokenizer.length)], dataType: .int32) else { return nil }
            for (i, n) in Tokenizer.shared.encode(way).enumerated() { input[i] = NSNumber(value: n) }
            guard let features = try? MLDictionaryFeatureProvider(dictionary: ["ids": input]), let found = try? words.prediction(from: features).featureValue(for: "embedding")?.multiArrayValue else { return nil }
            let values = (0..<found.count).map { found[$0].floatValue }
            total = total.isEmpty ? values : zip(total, values).map(+)
        }
        return total
    }

    /// How close a photo is to a few phrases, for putting photos in order.
    static func near(_ photo: PhotoTraits, _ phrases: [[Float]]) -> Float? {
        guard !phrases.isEmpty, let topic = photo.topic, let ordinary = topic.cosine(plain) else { return nil }
        return phrases.compactMap { topic.cosine($0) }.max().map { $0 - ordinary * plainSize }
    }

    /// 0 to 1, or nil for a photo that hasn't been read.
    static func match(_ photo: PhotoTraits, _ phrase: [Float]) -> Float? {
        guard let topic = photo.topic, let near = topic.cosine(phrase), let ordinary = topic.cosine(plain) else { return nil }
        return Wish.match(near - ordinary * plainSize)
    }
}
