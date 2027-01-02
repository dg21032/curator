import Foundation

/// What a set should have in common.
public enum Lens: String, Codable, CaseIterable, Identifiable, Sendable {
    case blend, story, color, edit, subject, moment
    public var id: String { rawValue }

    /// How much color, edit and content each count.
    var weights: (color: Float, edit: Float, content: Float) {
        switch self {
        case .blend: (0.4, 0.35, 0.25)
        case .story: (0.35, 0.35, 0.3)
        case .color: (0.8, 0.2, 0)
        case .edit: (0.15, 0.85, 0)
        case .subject: (0.15, 0.15, 0.7)
        case .moment: (0.35, 0.35, 0.3)
        }
    }
}

public struct SetRequest: Sendable {
    public var lens: Lens
    public var count: Int
    /// Build around these photos.
    public var seeds: [String]
    /// Photos that can't be used: posted, or never to be suggested.
    public var excluded: Set<String>
    /// Sets made earlier, so a new one isn't the same again.
    public var earlier: [Set<String>]
    /// Lean toward these, such as the photos already in someone's feed.
    public var feed: [PhotoTraits]
    /// How well each photo fits what was asked for in words, 0 to 1. Empty when nothing was.
    public var wished: [String: Float]
    /// How well each photo suits the feeling somebody wants all their posts to have, 0 to 1. It leans, and never rules out.
    public var vibe: [String: Float] = [:]
    /// Only the better half of a library, for sets nobody asked for.
    public var isPicky = false
    public var isLoose = false
    /// Something has to be in the picture, so the looks may vary more.
    public var hasSubject = false
    /// The photos are already one trip, album or month, so a story uses all of it.
    public var isWhole = false
    public var roll: UInt64

    public init(lens: Lens, count: Int, seed: String? = nil, seeds: [String] = [], excluded: Set<String> = [], earlier: [Set<String>] = [], feed: [PhotoTraits] = [], wished: [String: Float] = [:], roll: UInt64 = 1) {
        self.lens = lens
        self.count = count
        self.seeds = seeds.isEmpty ? seed.map { [$0] } ?? [] : seeds
        self.excluded = excluded
        self.earlier = earlier
        self.feed = feed
        self.wished = wished
        self.roll = roll
    }
}

/// How well a set holds together, 0 to 1.
public struct SetMatch: Codable, Hashable, Sendable {
    public var color: Float
    public var edit: Float
    /// How different the photos are from each other. Low means they nearly repeat.
    public var variety: Float
}

public struct BuiltSet: Sendable {
    public var ids: [String]
    public var match: SetMatch
    /// Nearly the same photos as a set made before. Only when there was nothing newer that fits.
    public var isRepeat = false
}

public enum Similarity {
    /// Matching palettes are up to about 0.1 apart (0.68 here) and clearly different ones over 0.2 (0.21).
    public static func color(_ x: PhotoTraits, _ y: PhotoTraits) -> Float { expf(-powf(Palette.distance(x.palette, y.palette) / 0.16, 2)) }
    public static func edit(_ x: PhotoTraits, _ y: PhotoTraits) -> Float { expf(-0.5 * powf(x.grade.distance(to: y.grade), 2)) }
    public static func content(_ x: PhotoTraits, _ y: PhotoTraits) -> Float {
        if let x = x.content, let y = y.content, let s = x.similarity(to: y) {
            // Vision gives unrelated photos about 0.53, so that has to count as nearly nothing.
            return min(max((s - 0.45) / 0.5, 0), 1)
        }
        // Without the model's numbers, shared labels are the next best thing.
        let a = Set(x.labels), b = Set(y.labels)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        return Float(a.intersection(b).count) / Float(a.union(b).count)
    }

    public static func score(_ x: PhotoTraits, _ y: PhotoTraits, lens: Lens) -> Float {
        // One black and white photo among color ones looks like a mistake.
        if x.grade.isBlackAndWhite != y.grade.isBlackAndWhite { return 0 }
        let w = lens.weights
        var total = w.color * color(x, y) + w.edit * edit(x, y)
        if w.content > 0 { total += w.content * content(x, y) }
        return total
    }
}

public struct SetBuilder: Sendable {
    public var photos: [PhotoTraits]
    private let byID: [String: Int]

    public init(photos: [PhotoTraits]) {
        self.photos = photos
        byID = Dictionary(photos.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    public subscript(id: String) -> PhotoTraits? { byID[id].map { photos[$0] } }

    public static let smallest = 3

    /// The best new set for a request, in the order to post it. Nil when the library doesn't have one.
    public func build(_ request: SetRequest) -> BuiltSet? {
        let all = candidates(request)
        func overlap(_ set: Candidate) -> Float { Self.overlap(set.ids, request.earlier) }
        if let best = all.first(where: { overlap($0) < 0.8 }) { return finish(best, request.lens) }
        // Nearly the same as before beats nothing at all.
        guard let again = all.first else { return nil }
        var set = finish(again, request.lens)
        set.isRepeat = true
        return set
    }

    /// A few sets to choose from, best first, that share hardly any photos with each other or with what was shown before.
    public func several(_ requests: [SetRequest], count: Int, shown: [Set<String>] = []) -> [(set: BuiltSet, lens: Lens)] {
        var all = requests.flatMap { request in candidates(request).map { (set: $0, lens: request.lens, earlier: request.earlier) } }
        var chosen: [(set: BuiltSet, lens: Lens)] = [], taken: [Set<String>] = []
        while chosen.count < count {
            var best: (i: Int, score: Float)?
            for (i, one) in all.enumerated() {
                if Self.overlap(one.set.ids, taken) > 0.3 || Self.overlap(one.set.ids, shown) > 0.5 || Self.overlap(one.set.ids, one.earlier) > 0.6 { continue }
                // Another kind of set says more than a second one of the same.
                let score = one.set.score - 0.12 * Float(chosen.count { $0.lens == one.lens })
                if score > best?.score ?? -.infinity { best = (i, score) }
            }
            guard let best else { break }
            let pick = all.remove(at: best.i)
            chosen.append((finish(pick.set, pick.lens), pick.lens))
            taken.append(pick.set.ids)
        }
        return chosen
    }

    private struct Candidate {
        var photos: [PhotoTraits]
        var score: Float
        var ids: Set<String>
        init(_ photos: [PhotoTraits], _ score: Float) { self.photos = photos; self.score = score; ids = Set(photos.map(\.id)) }
    }

    private static func overlap(_ ids: Set<String>, _ others: [Set<String>]) -> Float { others.map { Float($0.intersection(ids).count) / Float(max(ids.count, 1)) }.max() ?? 0 }

    private func finish(_ set: Candidate, _ lens: Lens) -> BuiltSet { lens == .story ? BuiltSet(ids: set.photos.map(\.id), match: match(set.photos)) : finish(set.photos) }

    /// Every set worth showing for a request, best first.
    private func candidates(_ request: SetRequest) -> [Candidate] {
        // With words to go by, the weakest photos stay in: one blurry dog is better than none.
        var pool = usable(excluding: request.excluded, keepsWeak: !request.wished.isEmpty)
        if request.isPicky, pool.count > 200 {
            let ranked = pool.map(\.quality).sorted(), floor = ranked[pool.count / 2]
            pool.removeAll { $0.quality < floor }
        }
        // Without the models there's no telling what a photo shows.
        if request.lens == .subject { pool.removeAll { $0.content == nil && $0.labels.isEmpty } }
        if !request.wished.isEmpty {
            pool = Self.fitting(pool, request.wished, isLoose: request.isLoose, hasSubject: request.hasSubject)
        }
        // Photos chosen by hand are always allowed.
        let start = request.seeds.compactMap { self[$0] }
        guard start.count == request.seeds.count else { return [] }
        pool.removeAll { p in start.contains { $0.id == p.id || isRepeat($0, p) } }
        if request.lens == .story {
            var chapters = [pool]
            if let date = start.compactMap(\.date).first { chapters = [Story.chapters(pool + start).first { $0.contains { $0.date == date } } ?? pool] }
            else if !request.isWhole { chapters = Story.best(pool, count: request.count, earlier: request.earlier, roll: request.roll) }
            return chapters.enumerated().compactMap { i, chapter in
                guard let set = Story.pick(chapter, count: request.count, seeds: start, wished: request.wished, vibe: request.vibe, isRepeat: isRepeat) else { return nil }
                // The newest first, unless a later one is clearly better.
                return Candidate(set, 0.75 + worth(set, request) - 0.04 * Float(i))
            }.sorted { $0.score > $1.score }
        }
        if !start.isEmpty { return grow(from: start, pool: pool, request: request).map { [Candidate($0, 1)] } ?? [] }
        guard pool.count >= Self.smallest else { return [] }
        let starts = seeds(pool, request: request), all = pool, grown = Grown(starts.count)
        DispatchQueue.concurrentPerform(iterations: starts.count) { i in
            grown.set(i, grow(from: [starts[i]], pool: all, request: request))
        }
        return grown.all.compactMap { $0 }.map { set in
            let size = Float(set.count)
            var score: Float = coherence(set, lens: request.lens) + worth(set, request)
            score -= Self.overlap(Set(set.map(\.id)), request.earlier) * 1.5
            score -= (1 - size / Float(request.count)) * 0.25 // a smaller set that matches beats a full one that doesn't
            return Candidate(set, score)
        }.sorted { $0.score > $1.score }
    }

    /// What makes a set good besides matching: good photos, and whatever somebody asked for.
    private func worth(_ set: [PhotoTraits], _ request: SetRequest) -> Float {
        let size = Float(max(set.count, 1))
        var score: Float = 0.25 * set.reduce(Float(0)) { $0 + $1.quality } / size
        if !request.feed.isEmpty { score += 0.8 * set.reduce(Float(0)) { $0 + fit($1, feed: request.feed) } / size }
        if !request.vibe.isEmpty { score += 0.7 * set.reduce(Float(0)) { $0 + (request.vibe[$1.id] ?? 0.5) } / size }
        if !request.wished.isEmpty { score += 1.5 * set.reduce(Float(0)) { $0 + (request.wished[$1.id] ?? 0) } / size }
        return score
    }

    /// Photos that could take the place of one in a set, best first.
    public func alternatives(for id: String, in ids: [String], lens: Lens, excluded: Set<String>, vibe: [String: Float] = [:], limit: Int = 12) -> [PhotoTraits] {
        let rest = ids.filter { $0 != id }.compactMap { self[$0] }
        guard !rest.isEmpty else { return [] }
        let taken = Set(ids)
        let near = lens == .moment || lens == .story ? rest.compactMap(\.date) : []
        let span = lens == .story ? 12 * 3600 : Self.momentSpan
        var found: [(photo: PhotoTraits, score: Float)] = []
        for p in usable(excluding: excluded) where !taken.contains(p.id) {
            if rest.contains(where: { isRepeat(p, $0) }) { continue }
            if lens == .moment || lens == .story {
                guard let low = near.min(), let high = near.max(), let date = p.date else { continue }
                if date < low.addingTimeInterval(-span) || date > high.addingTimeInterval(span) { continue }
            }
            if lens == .story {
                found.append((photo: p, score: p.quality + 0.3 * (vibe[p.id] ?? 0) - (rest.map { Similarity.content(p, $0) }.max() ?? 0)))
                continue
            }
            var total: Float = 0
            for r in rest { total += Similarity.score(p, r, lens: lens) }
            // A swap can be a little looser than the set itself, but it still has to belong.
            guard total / Float(rest.count) > Self.floor(lens) * 0.95 else { continue }
            found.append((photo: p, score: total / Float(rest.count) + 0.1 * p.quality + 0.15 * (vibe[p.id] ?? 0)))
        }
        found.sort { $0.score > $1.score }
        return found.prefix(limit).map(\.photo)
    }

    /// Photos that fit what was asked for: at least a fair match, and close to the best one there is.
    /// `isLoose` takes the closest ones there are, for rain in a place where nobody photographed an umbrella.
    public static func fitting(_ photos: [PhotoTraits], _ wished: [String: Float], isLoose: Bool = false, hasSubject: Bool = false) -> [PhotoTraits] {
        let scores = photos.compactMap { wished[$0.id] }.sorted(by: >)
        guard let best = scores.first else { return [] }
        // One perfect match must not shut out the next 27.
        let floor = max(isLoose ? 0.15 : hasSubject ? 0.55 : 0.45, min(best * 0.75, scores[min(27, scores.count - 1)]))
        return photos.filter { (wished[$0.id] ?? 0) >= floor }
    }

    public func match(of ids: [String]) -> SetMatch { match(ids.compactMap { self[$0] }) }

    private final class Grown: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var all: [[PhotoTraits]?]
        init(_ count: Int) { all = Array(repeating: nil, count: count) }
        func set(_ i: Int, _ photos: [PhotoTraits]?) { lock.lock(); all[i] = photos; lock.unlock() }
    }

    // MARK: Picking

    /// A day either side still counts as the same moment.
    static let momentSpan: TimeInterval = 36 * 3600

    /// Good photos only, and one from each burst.
    func usable(excluding: Set<String>, keepsWeak: Bool = false) -> [PhotoTraits] {
        let allowed = photos.filter { !$0.isUtility && !excluding.contains($0.id) && !$0.palette.isEmpty }
        guard !allowed.isEmpty else { return [] }
        // Leaves out the weakest fifth, unless the library is small.
        let ranked = allowed.map(\.quality).sorted()
        let floor = allowed.count > 60 && !keepsWeak ? ranked[allowed.count / 5] : -.infinity
        let sorted = allowed.filter { $0.quality >= floor }.sorted { ($0.date ?? .distantPast, $0.id) < ($1.date ?? .distantPast, $1.id) }
        var kept: [PhotoTraits] = []
        for p in sorted {
            // Repeats sit close together in time, so only the last few need a look.
            if let i = kept.indices.suffix(8).first(where: { isRepeat(kept[$0], p) }) {
                if p.quality > kept[i].quality { kept[i] = p }
            } else {
                kept.append(p)
            }
        }
        return kept
    }

    func isRepeat(_ x: PhotoTraits, _ y: PhotoTraits) -> Bool {
        if x.id == y.id { return true }
        guard let a = x.content, let b = y.content, let same = a.similarity(to: b) else {
            guard let d = x.date, let e = y.date else { return false }
            return abs(d.timeIntervalSince(e)) < 4 && Similarity.color(x, y) > 0.9
        }
        guard let d = x.date, let e = y.date, abs(d.timeIntervalSince(e)) < 600 else { return same > 0.985 }
        return same > 0.93
    }

    /// Starting photos spread over the whole library, so sets aren't always built around the same few.
    private func seeds(_ pool: [PhotoTraits], request: SetRequest) -> [PhotoTraits] {
        var random = Dice(seed: request.roll)
        let used = request.earlier.reduce(into: Set<String>()) { $0.formUnion($1) }
        let wanted = min(28, pool.count)
        var chosen: [PhotoTraits] = []
        let size = Float(pool.count) / Float(wanted)
        for i in 0..<wanted {
            // Three tries in each stretch of time, and the best looking one wins.
            let low = Int(Float(i) * size), high = max(low + 1, min(pool.count, Int(Float(i + 1) * size)))
            let tries = (0..<3).map { _ in pool[low + Int(random.next() % UInt64(high - low))] }
            func worth(_ p: PhotoTraits) -> Float {
                p.quality + 2 * (request.wished[p.id] ?? 0) + (request.vibe[p.id] ?? 0) - (used.contains(p.id) ? 0.6 : 0) + (request.feed.isEmpty ? 0 : fit(p, feed: request.feed))
            }
            if let best = tries.max(by: { worth($0) < worth($1) }) { chosen.append(best) }
        }
        return chosen
    }

    private func fit(_ p: PhotoTraits, feed: [PhotoTraits]) -> Float {
        feed.reduce(Float(0)) { $0 + Similarity.score(p, $1, lens: .blend) } / Float(feed.count)
    }

    /// Adds one photo at a time. Each has to match everything already chosen, without repeating any of it.
    private func grow(from seeds: [PhotoTraits], pool: [PhotoTraits], request: SetRequest) -> [PhotoTraits]? {
        guard let seed = seeds.first else { return nil }
        let lens = request.lens
        var floor = Self.floor(lens)
        if request.hasSubject { floor *= 0.6 } // dogs come in more than one color
        // Photos picked by hand say how close is close enough.
        if seeds.count > 1 { floor = min(floor, pairs(seeds) { Similarity.score($0, $1, lens: lens) } * 0.85) }
        // At most a third from one afternoon, when there's anything else as good.
        let crowd = max(2, (request.count + 2) / 3)
        func isNear(_ x: PhotoTraits, _ y: PhotoTraits) -> Bool { if let a = x.date, let b = y.date { abs(a.timeIntervalSince(b)) < 6 * 3600 } else { false } }
        var near = pool
        if lens == .moment {
            guard let date = seed.date else { return nil }
            near = pool.filter { $0.date.map { abs($0.timeIntervalSince(date)) < Self.momentSpan } ?? false }
        }
        let chosen = Set(seeds.map(\.id))
        var close: [(i: Int, score: Float)] = []
        for (i, p) in near.enumerated() {
            let score = seeds.reduce(Float(0)) { $0 + Similarity.score($1, p, lens: lens) } / Float(seeds.count)
            if score > floor, !chosen.contains(p.id) { close.append((i, score)) }
        }
        close.sort { $0.score > $1.score }
        // Only the closest hundred or so matter, which keeps big libraries fast.
        var rest = close.prefix(max(100, request.count * 10)).map { i, score in
            let p = near[i]
            return (photo: p, sum: score * Float(seeds.count), worst: seeds.map { Similarity.score($0, p, lens: lens) }.min()!, closest: seeds.map { Similarity.content($0, p) }.max()!, near: seeds.count { isNear($0, p) })
        }
        var set = seeds
        while set.count < request.count, !rest.isEmpty {
            var best = -1
            var bestScore = -Float.infinity
            for (i, r) in rest.enumerated() {
                let together = r.sum / Float(set.count)
                // Sets about a subject are meant to look alike. The others need something new in each photo.
                let repeats = lens == .subject ? max(0, r.closest - 0.9) * 4 : max(0, r.closest - 0.6) * 0.9
                let bonus = request.feed.isEmpty ? 0 : 0.3 * fit(r.photo, feed: request.feed)
                let leaning = 0.3 * (request.vibe[r.photo.id] ?? 0)
                let crowded = lens == .moment ? 0 : 0.15 * Float(max(0, r.near + 1 - crowd))
                let score = together - repeats - crowded + 0.12 * r.photo.quality + bonus + 0.5 * (request.wished[r.photo.id] ?? 0) + leaning
                if score > bestScore { bestScore = score; best = i }
            }
            let pick = rest.remove(at: best)
            if set.contains(where: { isRepeat($0, pick.photo) }) { continue }
            guard pick.sum / Float(set.count) > floor, pick.worst > floor * 0.75 else { continue }
            set.append(pick.photo)
            for i in rest.indices {
                let score = Similarity.score(pick.photo, rest[i].photo, lens: lens)
                rest[i].sum += score
                rest[i].worst = min(rest[i].worst, score)
                rest[i].closest = max(rest[i].closest, Similarity.content(pick.photo, rest[i].photo))
                if isNear(pick.photo, rest[i].photo) { rest[i].near += 1 }
            }
        }
        return set.count >= Self.smallest ? set : nil
    }

    /// Below this, photos don't look like they belong together.
    private static func floor(_ lens: Lens) -> Float {
        switch lens {
        case .blend: 0.45
        case .color: 0.5
        case .edit: 0.55
        case .subject: 0.4
        case .moment: 0.15
        case .story: 0
        }
    }

    private func pairs(_ set: [PhotoTraits], _ score: (PhotoTraits, PhotoTraits) -> Float) -> Float {
        guard set.count > 1 else { return 1 }
        var total: Float = 0
        var n: Float = 0
        for i in set.indices { for j in set.indices where j > i { total += score(set[i], set[j]); n += 1 } }
        return total / n
    }

    private func coherence(_ set: [PhotoTraits], lens: Lens) -> Float { pairs(set) { Similarity.score($0, $1, lens: lens) } }

    private func match(_ set: [PhotoTraits]) -> SetMatch {
        SetMatch(color: pairs(set, Similarity.color), edit: pairs(set, Similarity.edit), variety: 1 - pairs(set, Similarity.content))
    }

    private func finish(_ set: [PhotoTraits]) -> BuiltSet { BuiltSet(ids: Sequencer.order(set).map(\.id), match: match(set)) }
}

/// The same numbers every time for the same start.
struct Dice {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}

public enum Sequencer {
    /// The strongest photo first, because it's the one people stop for. Then each next photo is close in color and light.
    public static func order(_ set: [PhotoTraits]) -> [PhotoTraits] {
        guard set.count > 2, let lead = set.max(by: { strength($0) < strength($1) }) else { return set }
        var path = [lead]
        var rest = set.filter { $0.id != lead.id }
        while !rest.isEmpty {
            let last = path[path.count - 1]
            let i = rest.indices.min { step(last, rest[$0]) < step(last, rest[$1]) }!
            path.append(rest.remove(at: i))
        }
        // Undoes crossings: turns a stretch around whenever that makes the whole path smoother.
        var better = true
        var rounds = 0
        while better, rounds < 20 {
            better = false
            rounds += 1
            for i in 1..<(path.count - 1) {
                for j in (i + 1)..<path.count {
                    let before = step(path[i - 1], path[i]) + (j + 1 < path.count ? step(path[j], path[j + 1]) : 0)
                    let after = step(path[i - 1], path[j]) + (j + 1 < path.count ? step(path[i], path[j + 1]) : 0)
                    if after + 0.0001 < before {
                        path[i...j].reverse()
                        better = true
                    }
                }
            }
        }
        return path
    }

    static func strength(_ p: PhotoTraits) -> Float { p.quality + (p.faces > 0 ? 0.1 : 0) + p.grade.contrast * 0.5 }
    static func step(_ x: PhotoTraits, _ y: PhotoTraits) -> Float {
        Palette.distance(x.palette, y.palette) + 0.5 * abs(x.grade.middle - y.grade.middle)
    }
}
