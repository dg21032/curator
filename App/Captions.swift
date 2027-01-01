import CuratorCore
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Caption ideas from the language model built into newer iPhones. Nothing is sent anywhere.
enum Captions {
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    static func ideas(for photos: [PhotoTraits], title: String) async -> [String] {
        #if canImport(FoundationModels)
        guard #available(iOS 26, *), isAvailable else { return [] }
        var counts: [String: Int] = [:]
        for l in photos.flatMap(\.labels) { counts[l.replacingOccurrences(of: "_", with: " "), default: 0] += 1 }
        let seen = counts.sorted { $0.value > $1.value }.prefix(10).map(\.key).joined(separator: ", ")
        let session = LanguageModelSession(instructions: """
        You write short captions for photo posts. Each is under 12 words, plain and specific, in lowercase or sentence case. \
        No hashtags, no emoji, no quotation marks, no exclamation marks. Never invent names, places or events.
        """)
        let answer = try? await session.respond(to: "Write 4 different captions for one set of \(photos.count) photos. The look: \(title). The photos show: \(seen). One caption on each line, without numbers.")
        return (answer?.content ?? "").split(separator: "\n")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " -•*\"“”0123456789.")) }
            .filter { !$0.isEmpty }.prefix(4).map { $0 }
        #else
        return []
        #endif
    }
}
