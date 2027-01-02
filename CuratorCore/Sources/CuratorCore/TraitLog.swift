import Foundation

/// Measurements on disk. New ones are added to the end of the file, so saving a few is quick however big the library is,
/// and closing the app halfway through loses nothing that was already added.
public struct TraitLog: Sendable {
    public let file: URL

    public init(file: URL) { self.file = file }

    /// Each part is its length in 4 bytes, then a property list.
    public func add(_ traits: [PhotoTraits]) throws {
        guard !traits.isEmpty else { return }
        let data = try Self.part(traits)
        if !FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            return
        }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        do { try handle.write(contentsOf: data) } catch {
            try? handle.truncate(atOffset: end) // half a part would hide everything written after it
            throw error
        }
    }

    /// The newest measurement of each photo, and how many are in the file. A part cut short by a crash is left out.
    /// It's also cut off the file, or nothing added later could be found.
    public func load() -> (traits: [String: PhotoTraits], written: Int) {
        let (found, written, good, size) = read()
        if good < size, let handle = try? FileHandle(forWritingTo: file) {
            try? handle.truncate(atOffset: UInt64(good))
            try? handle.close()
        }
        return (found, written)
    }

    private func read() -> (traits: [String: PhotoTraits], written: Int, good: Int, size: Int) {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return ([:], 0, 0, 0) }
        let decoder = PropertyListDecoder()
        var found: [String: PhotoTraits] = [:]
        var written = 0
        var at = data.startIndex, good = at
        while at + 4 <= data.endIndex {
            let length = data[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            at += 4
            guard length > 0, at + length <= data.endIndex else { break }
            if let part = try? decoder.decode([PhotoTraits].self, from: data.subdata(in: at..<at + length)) {
                for t in part { found[t.id] = t }
                written += part.count
            }
            at += length
            good = at
        }
        return (found, written, good - data.startIndex, data.count)
    }

    /// Writes only what's current. Worth it once half the file is out of date, or after a crash.
    public func rewrite(_ traits: [PhotoTraits]) throws {
        var data = Data()
        for start in stride(from: 0, to: traits.count, by: 500) { data.append(try Self.part(Array(traits[start..<min(start + 500, traits.count)]))) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    private static func part(_ traits: [PhotoTraits]) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let body = try encoder.encode(traits)
        return Data([24, 16, 8, 0].map { UInt8(truncatingIfNeeded: body.count >> $0) }) + body
    }
}

/// Which photos to measure first.
public enum ScanOrder {
    /// The newest few hundred, then favorites, then an even spread over all the years that gets denser, so early sets
    /// can come from anywhere. `ids` is newest first.
    public static func order(_ ids: [String], favorites: Set<String>, newest: Int = 240) -> [String] {
        var order = Array(ids.prefix(newest))
        var taken = Set(order)
        for id in ids where favorites.contains(id) && taken.insert(id).inserted { order.append(id) }
        var step = 1
        while step * 2 < ids.count { step *= 2 }
        while step >= 1 {
            for i in stride(from: 0, to: ids.count, by: step) where taken.insert(ids[i]).inserted { order.append(ids[i]) }
            step /= 2
        }
        return order
    }
}
