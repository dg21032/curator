import Foundation

/// A trip, a week or a month in the order it happened. Here photos don't have to match. They should each add something.
enum Story {
    /// Stretches of time with photos and no long pause. Newest first.
    static func chapters(_ photos: [PhotoTraits], pause: TimeInterval = 2.5 * 86400) -> [[PhotoTraits]] {
        let all = photos.filter { $0.date != nil }.sorted { ($0.date!, $0.id) < ($1.date!, $1.id) }
        var found: [[PhotoTraits]] = []
        for p in all {
            if let last = found.last?.last?.date, p.date!.timeIntervalSince(last) < pause { found[found.count - 1].append(p) } else { found.append([p]) }
        }
        return found.reversed()
    }

    /// Chapters somebody would want to tell: more photos than needed, over more than an afternoon. Ones not told before come
    /// first, newest first. When all have been told, where it starts changes with `roll`.
    static func best(_ photos: [PhotoTraits], count: Int, earlier: [Set<String>], roll: UInt64) -> [[PhotoTraits]] {
        let used = earlier.reduce(into: Set<String>()) { $0.formUnion($1) }
        let all = chapters(photos).filter { $0.count >= max(SetBuilder.smallest, count) && $0.last!.date!.timeIntervalSince($0[0].date!) > 20 * 3600 }
        let fresh = all.filter { chapter in chapter.count(where: { used.contains($0.id) }) < SetBuilder.smallest }
        if !fresh.isEmpty { return Array(fresh.prefix(6)) }
        let first = Array(all.prefix(6)), at = first.isEmpty ? 0 : Int(roll % UInt64(first.count))
        return Array(first[at...] + first[..<at])
    }

    /// One photo at a time: good, unlike the others, and from a part of the time that has none yet.
    static func pick(_ pool: [PhotoTraits], count: Int, seeds: [PhotoTraits], wished: [String: Float], vibe: [String: Float] = [:], isRepeat: (PhotoTraits, PhotoTraits) -> Bool) -> [PhotoTraits]? {
        let dated = pool.filter { $0.date != nil }
        guard let first = dated.compactMap(\.date).min(), let last = dated.compactMap(\.date).max() else { return nil }
        let share = max(last.timeIntervalSince(first) / Double(count), 600)
        func worth(_ p: PhotoTraits) -> Float {
            let asked: Float = wished[p.id] ?? 0, felt: Float = vibe[p.id] ?? 0, people: Float = p.faces > 0 ? 0.05 : 0
            return 0.7 * p.quality + 0.8 * asked + 0.4 * felt + people
        }
        var set = seeds
        var rest = dated.filter { p in !set.contains { isRepeat($0, p) } }.map { p in
            (photo: p, like: set.map { Similarity.content($0, p) }.max() ?? 0, near: set.compactMap { $0.date.map { abs($0.timeIntervalSince(p.date!)) } }.min() ?? .infinity)
        }
        while set.count < count, !rest.isEmpty {
            func score(_ r: (photo: PhotoTraits, like: Float, near: TimeInterval)) -> Float { worth(r.photo) - 0.9 * r.like + 0.8 * Float(min(r.near / share, 1)) }
            let i = rest.indices.max { score(rest[$0]) < score(rest[$1]) }!
            let pick = rest.remove(at: i).photo
            if set.contains(where: { isRepeat($0, pick) }) { continue }
            set.append(pick)
            for k in rest.indices {
                rest[k].like = max(rest[k].like, Similarity.content(pick, rest[k].photo))
                rest[k].near = min(rest[k].near, abs(pick.date!.timeIntervalSince(rest[k].photo.date!)))
            }
        }
        return set.count >= SetBuilder.smallest ? set.sorted { ($0.date ?? .distantPast, $0.id) < ($1.date ?? .distantPast, $1.id) } : nil
    }
}
