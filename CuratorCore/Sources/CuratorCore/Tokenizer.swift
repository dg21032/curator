import Foundation

/// Turns words into the numbers CLIP models read: byte pair encoding, the same as OpenAI's original (MIT license).
public final class Tokenizer: Sendable {
    public static let shared = Tokenizer()
    public static let length = 77
    private static let start = 49406, end = 49407

    private let letters: [UInt8: String]
    private let ranks: [String: Int]
    private let numbers: [String: Int]

    private init() {
        // Every byte gets a character that can be printed.
        var letters: [UInt8: String] = [:], list: [String] = [], extra: UInt32 = 0
        for b in Array(UInt8(33)...126) + Array(161...172) + Array(174...255) { let s = String(UnicodeScalar(UInt32(b))!); letters[b] = s; list.append(s) }
        for b in UInt8(0)...255 where letters[b] == nil { let s = String(UnicodeScalar(256 + extra)!); letters[b] = s; list.append(s); extra += 1 }
        self.letters = letters
        var words = list + list.map { $0 + "</w>" }, ranks: [String: Int] = [:]
        if let file = Bundle.module.url(forResource: "merges", withExtension: "txt"), let text = try? String(contentsOf: file, encoding: .utf8) {
            for (i, line) in text.split(separator: "\n").dropFirst().prefix(49152 - 256 - 2).enumerated() {
                ranks[String(line)] = i
                words.append(line.replacingOccurrences(of: " ", with: ""))
            }
        }
        self.ranks = ranks
        numbers = Dictionary(words.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// How common a whole word is in English picture captions, lower is more common. Nil for words that aren't.
    func rank(_ word: String) -> Int? { numbers[word + "</w>"] }

    /// Plenty of right words aren't in the list, like peonies, so only very common words are ever suggested.
    private static let common = 12_000

    /// The most common word one slip away from a misspelled one: a letter missing, added, wrong, or two switched.
    public func corrected(_ word: String) -> String? {
        let c = Array(word)
        guard c.count >= 5, rank(word) == nil, c.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        // "Poodles" isn't in the list, and "poodle" is.
        for (ending, other) in [("s", ""), ("es", ""), ("ies", "y")] where word.hasSuffix(ending) { if rank(word.dropLast(ending.count) + other) != nil { return nil } }
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz")
        var best: (word: String, rank: Int)?
        func look(_ letters: [Character]) {
            let one = String(letters)
            if let r = rank(one), r < (best?.rank ?? Self.common) { best = (one, r) }
        }
        for i in c.indices {
            var less = c; less.remove(at: i); look(less)
            if i + 1 < c.count { var turned = c; turned.swapAt(i, i + 1); look(turned) }
            if c.count > 5 { for a in alphabet where a != c[i] { var other = c; other[i] = a; look(other) } }
        }
        for i in 0...c.count { for a in alphabet { var more = c; more.insert(a, at: i); look(more) } }
        return best?.word
    }

    /// Always 77 numbers, padded with the end mark.
    public func encode(_ text: String) -> [Int32] {
        var found = [Self.start]
        for piece in Self.pieces(text.lowercased()) { for part in merged(piece) { if let n = numbers[part] { found.append(n) } } }
        found = Array(found.prefix(Self.length - 1)) + [Self.end]
        return (found + Array(repeating: Self.end, count: Self.length - found.count)).map(Int32.init)
    }

    /// Runs of letters, single digits, and runs of anything else. Short endings like 's stand alone.
    private static func pieces(_ text: String) -> [String] {
        var all: [String] = []
        let c = Array(text)
        var i = 0
        while i < c.count {
            if c[i].isWhitespace { i += 1; continue }
            if c[i] == "'", let ending = ["re", "ve", "ll", "s", "t", "m", "d"].first(where: { e in i + e.count < c.count && String(c[(i + 1)...(i + e.count)]) == e }) {
                all.append("'" + ending)
                i += 1 + ending.count
            } else if c[i].isLetter {
                let from = i
                while i < c.count, c[i].isLetter { i += 1 }
                all.append(String(c[from..<i]))
            } else if c[i].isNumber {
                all.append(String(c[i]))
                i += 1
            } else {
                let from = i
                while i < c.count, !c[i].isLetter, !c[i].isNumber, !c[i].isWhitespace { i += 1 }
                all.append(String(c[from..<i]))
            }
        }
        return all
    }

    private func merged(_ word: String) -> [String] {
        var parts = word.precomposedStringWithCanonicalMapping.utf8.map { letters[$0]! }
        guard let last = parts.popLast() else { return [] }
        parts.append(last + "</w>")
        while parts.count > 1 {
            var best = Int.max, at = 0
            for i in 0..<parts.count - 1 { if let r = ranks[parts[i] + " " + parts[i + 1]], r < best { best = r; at = i } }
            guard best < .max else { break }
            let pair = (parts[at], parts[at + 1])
            var next: [String] = [], i = 0
            while i < parts.count {
                if i + 1 < parts.count, parts[i] == pair.0, parts[i + 1] == pair.1 { next.append(pair.0 + pair.1); i += 2 } else { next.append(parts[i]); i += 1 }
            }
            parts = next
        }
        return parts
    }
}
