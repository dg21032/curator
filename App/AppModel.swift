import CuratorCore
import Observation
import Photos
import SwiftUI

struct PhotoSet: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var lens: Lens
    var photos: [String]
    var match: SetMatch
    var made = Date()
    var format = Format.portrait
    /// How far each photo's edit moves toward the shared look. 0 is off.
    var matchEdit: Float = 0
    var posted: Date?
    /// What was typed when it was made.
    var wish: String?
    /// False until it's saved or shared for the first time, which is what the free plan counts. Nil in sets from before that,
    /// which were counted when they were made.
    var isCounted: Bool?
    var caption: String?
    /// Whether it was made to suit the vibe of the profile.
    var fitsVibe: Bool?
    /// Nil in sets from before there was more than `matchEdit`.
    var look: Look?
    /// Photos with a style of their own.
    var looks: [String: Look]?
    /// Crops that were moved by hand.
    var frames: [String: Framing]?
    /// Made, but nobody said to keep it yet.
    var isDraft: Bool?
    /// What it was made from, so another one can be made the same way.
    var seeds: [String]?
    var source: [String]?
    /// The photo the others take their look from. The first one until somebody chooses.
    var lead: String?
    var leader: String? { lead.flatMap { photos.contains($0) ? $0 : nil } ?? photos.first }

    var style: Look {
        get { look ?? Look() } // `matchEdit` from older versions did next to nothing, so it's left out
        set { look = newValue }
    }
    func style(of photo: String) -> Look { looks?[photo] ?? style }
    var copiesLook: Bool { photos.contains { style(of: $0).match > 0 } }
}

/// What's kept between launches, apart from the measurements.
struct Saved: Codable {
    var sets: [PhotoSet] = []
    var never: Set<String> = []
    var feed: [String] = []
    /// Sets that are going to be posted, the way a profile will show them: the last one here goes up first.
    var plan: [UUID] = []
    var postDay: PostDay?
    /// Sets Curator made by itself, and the week it did.
    var ready: [PhotoSet] = []
    var readyWeek: Int?
    /// What was suggested before, newest last, so others really are others.
    var shown: [[String]] = []
    /// The steps at the top of Browse were read and closed.
    var knowsHow: Bool?
    /// What all posts should feel like. Nil until somebody was asked.
    var vibe: Vibe?

    var readyKey: String { ready.first?.id.uuidString ?? "" }

    init() {}

    /// Reads whatever it can. One set that can't be read never costs the others.
    init(from decoder: Decoder) throws {
        struct Maybe: Decodable {
            var set: PhotoSet?
            init(from decoder: Decoder) throws { set = try? PhotoSet(from: decoder) }
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sets = (try c.decodeIfPresent([Maybe].self, forKey: .sets) ?? []).compactMap(\.set)
        never = (try? c.decodeIfPresent(Set<String>.self, forKey: .never)) ?? []
        feed = (try? c.decodeIfPresent([String].self, forKey: .feed)) ?? []
        plan = (try? c.decodeIfPresent([UUID].self, forKey: .plan)) ?? []
        postDay = try? c.decodeIfPresent(PostDay.self, forKey: .postDay)
        ready = ((try? c.decodeIfPresent([Maybe].self, forKey: .ready)) ?? []).compactMap(\.set)
        vibe = try? c.decodeIfPresent(Vibe.self, forKey: .vibe)
        shown = (try? c.decodeIfPresent([[String]].self, forKey: .shown)) ?? []
        knowsHow = try? c.decodeIfPresent(Bool.self, forKey: .knowsHow)
        readyWeek = try? c.decodeIfPresent(Int.self, forKey: .readyWeek)
    }
}

@MainActor
@Observable
final class AppModel {
    enum Access { case unknown, denied, limited, full }
    enum Page: Hashable { case sets, browse, feed, settings }

    let pro = ProStore()
    private(set) var access = Access.unknown
    var tab = Page.browse
    var path: [UUID] = []
    var browsing: [Gallery] = []
    var paywall: ProReason?
    var problem: String?
    /// The New set page, and words for it from Siri or Shortcuts.
    struct Request: Identifiable { let id = UUID(); var words = "" }
    var request: Request?
    var isAskingVibe = false
    /// The guide, at one topic or at its list.
    struct Help: Identifiable { let id = UUID(); var topic: String? }
    var help: Help?
    var isWalking = false
    @ObservationIgnored var asksVibe = false
    /// What the editor should show, when the guide sends somebody there.
    var wantedTool: EditorState.Tool?

    private func openEditor(_ tool: EditorState.Tool) {
        if path.isEmpty, let newest = saved.sets.first { path = [newest.id] }
        wantedTool = tool
        tab = .sets
    }

    /// Opens what a topic in the guide is about, once the guide is out of the way.
    func go(to place: GuideTopic.Place) {
        help = nil
        isWalking = false
        Task {
            try? await Task.sleep(for: .seconds(0.7)) // a page that's still closing would swallow the next one
            switch place {
            case .browse: browsing = []; tab = .browse
            case .allPhotos:
                tab = .browse
                browsing = scanner.order.first.map { [Gallery(id: "all", title: "All photos", count: scanner.total, cover: $0, source: .all)] } ?? []
            case .describe: request = .init()
            case .arrange: openEditor(.arrange)
            case .crop: openEditor(.crop)
            case .style: openEditor(.style)
            case .caption: openEditor(.caption)
            case .songs: openEditor(.songs)
            case .feed: tab = .feed
            case .vibe: isAskingVibe = true
            case .profile: tab = .settings
            case .pro: paywall = .look
            }
        }
    }
    /// Shown on the New set page, which covers the alert above.
    var notFound: String?
    /// Nothing clearly shows what was asked for, but there are photos that come closest.
    var hasCloser = false

    let scanner = Scanner.shared
    var traits: [String: PhotoTraits] { scanner.traits }
    private(set) var isMaking = false
    private(set) var weekly = WeeklySets()
    var saved = Saved()

    @ObservationIgnored private var loaded = false

    /// Enough photos to choose from before the first set.
    static let enough = 24

    var isReady: Bool { traits.count >= SetBuilder.smallest && (traits.count >= Self.enough || !scanner.isScanning) }
    /// Counts up while a set from an album or a trip gets its photos ready.
    private(set) var preparing: (done: Int, of: Int)?
    var setsLeft: Int? { pro.isPro ? nil : weekly.left() }

    // MARK: Starting

    func becameActive() {
        pro.start()
        checkAccess()
        if access == .full || access == .limited { Task { await open() } }
    }

    private func checkAccess() {
        access = switch Library.access {
        case .authorized: .full
        case .limited: .limited
        case .denied, .restricted: .denied
        default: .unknown
        }
    }

    func askForAccess() async {
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        checkAccess()
        if access == .full || access == .limited {
            await open()
            if saved.knowsHow != true { asksVibe = saved.vibe == nil; isWalking = true } else if saved.vibe == nil { isAskingVibe = true }
        }
    }

    /// From a reminder that was tapped. Waits until the sets are loaded.
    func openFromOutside() {
        guard loaded, let id = Reminders.shared.opened else { return }
        Reminders.shared.opened = nil
        if set(id) != nil { paywall = nil; request = nil; tab = .sets; path = [id] }
    }

    private func open() async {
        if !loaded {
            loaded = true
            weekly = Keychain.load(WeeklySets.self, "weekly") ?? WeeklySets()
            if let old = Disk.load(Saved.self, "saved") {
                saved = old
                // Left behind when iOS closed the app in the middle of things. The newest few are enough.
                let old = Set(drafts.dropFirst(3).map(\.id))
                saved.sets.removeAll { old.contains($0.id) }
            } else { Disk.keepCopy("saved") }
            #if DEBUG
            if UserDefaults.standard.object(forKey: "used") != nil { weekly = WeeklySets(); for _ in 0..<UserDefaults.standard.integer(forKey: "used") { weekly.use() } }
            #endif
            scanner.alsoNeeded = { [weak self] in self.map { Set($0.saved.sets.flatMap(\.photos)).union($0.saved.feed).union($0.saved.ready.flatMap(\.photos)) } ?? [] }
        }
        Reminders.shared.lookAgain()
        remind()
        openFromOutside()
        scanner.start()
        if getting == nil { getting = Task { await getReady(); getting = nil } }
        #if DEBUG
        await showForPictures()
        #endif
    }

    #if DEBUG
    /// Opens a page with sample sets in it, for pictures: -show set, sets or feed. -used 3 starts with the week's free sets gone.
    func showForPictures() async {
        if UserDefaults.standard.bool(forKey: "sampleAlbums") { await Library.makeSampleAlbums() }
        guard let page = UserDefaults.standard.string(forKey: "show") else { return }
        while !isReady || !scanner.isDone { try? await Task.sleep(for: .seconds(0.3)) }
        if saved.sets.isEmpty { for lens in [Lens.color, .edit, .blend, .moment] { _ = await makeSet(lens: lens, count: 7, format: .portrait) }; saved.sets.indices.forEach { saved.sets[$0].isDraft = nil } }
        if page == "feed" { saved.feed = Array(scanner.order.prefix(6)); tab = .feed }
        if page == "walkthrough" { isWalking = true }
        if page == "guide" { help = Help(topic: UserDefaults.standard.string(forKey: "topic")) }
        if page == "browse" || page == "gallery" { tab = .browse }
        if page == "feed" { saved.plan = saved.sets.prefix(4).map(\.id) }
        if page == "set" || page == "sets" { tab = .sets }
        if page == "set", let first = saved.sets.last { path = [first.id] }
    }
    #endif

    // MARK: Saving

    @ObservationIgnored private var waiting: Task<Void, Never>?

    /// For changes that come quickly after each other. Leaving the app saves right away.
    private func saveSoon() {
        waiting?.cancel()
        waiting = Task { try? await Task.sleep(for: .seconds(0.6)); if !Task.isCancelled { save() } }
    }

    func save() {
        guard loaded else { return }
        waiting?.cancel()
        Disk.save(saved, "saved")
        remind()
    }

    // MARK: Sets

    /// The whole library, or some of it, and any photo that was picked by hand from outside it.
    private func builder(_ ids: [String]? = nil, with more: [String] = []) async -> SetBuilder {
        let shelf = scanner.shelf
        return await Task.detached(priority: .userInitiated) {
            let all = shelf.photos(ids), known = more.isEmpty ? [] : Set(all.map(\.id))
            return SetBuilder(photos: all + shelf.photos(more.filter { !known.contains($0) }))
        }.value
    }

    /// Posted photos don't come back, and neither do the ones someone turned down.
    var excluded: Set<String> {
        saved.sets.filter { $0.posted != nil }.reduce(into: saved.never) { $0.formUnion($1.photos) }.union(saved.feed)
    }

    /// What's already on someone's profile: posted sets, then the photos they picked. Newest first.
    var feed: [String] {
        saved.sets.filter { $0.posted != nil }.sorted { $0.posted! > $1.posted! }.compactMap(\.photos.first) + saved.feed
    }

    /// `anyway` takes the closest photos when nothing clearly shows what was asked for. Cancelling the task stops it.
    func makeSet(lens: Lens, count: Int, format: Format, seeds: [String] = [], source: [String]? = nil, wish text: String = "", fitFeed: Bool = false, fitVibe: Bool = true, anyway: Bool = false, besides: [Set<String>] = [], keeps: Bool = true) async -> PhotoSet? {
        guard !isMaking else { return nil }
        notFound = nil
        hasCloser = false
        isMaking = true
        defer { isMaking = false; preparing = nil }
        if !seeds.isEmpty { await scanner.prepare(seeds, seconds: 5) }
        if let source {
            preparing = (0, source.count)
            await scanner.prepare(source, seconds: 12) { preparing = ($0, source.count) }
            preparing = nil
        }
        if Task.isCancelled { return nil }
        let wish = Wish(text, here: scanner.here), quoted = "“\(text.trimmingCharacters(in: .whitespacesAndNewlines))”", excluded = self.excluded
        if wish.isUnclear { notFound = "\(quoted) doesn't say what to look for. Name a subject, a place, a color or a time."; return nil }
        if wish.isForeign { notFound = "Curator only understands English for now."; return nil }
        let (wished, sure) = await wishes(wish, among: source ?? scanner.order)
        if Task.isCancelled { return nil }
        let isLoose = wish.isLoose || anyway, hasSubject = !wish.subjects.isEmpty
        if !wish.isEmpty {
            let later = wish.needsPhrase && !scanner.isDone ? " Curator has looked closely at \(scanner.judged.formatted()) of \(scanner.total.formatted()) photos so far, so try again in a while." : ""
            let shelf = scanner.shelf
            let fits = await Task.detached { SetBuilder.fitting(shelf.photos(source).filter { !excluded.contains($0.id) }, wished, isLoose: isLoose, hasSubject: hasSubject).count }.value
            guard fits >= SetBuilder.smallest || (!wished.values.contains { $0 > 0.15 } ? false : hasSubject && !anyway) else {
                if !wish.places.isEmpty, !(source ?? scanner.order).contains(where: { id in scanner.spots[id].map { spot in wish.places.contains { $0.contains(spot) } } ?? false }) {
                    notFound = "None of your photos say they were taken in \(wish.places.map(\.name).joined(separator: " or ")). \(scanner.spots.count.formatted()) of \(scanner.total.formatted()) have a location."
                    return nil
                }
                notFound = (fits == 0 ? "No photos fit" : fits == 1 ? "Only 1 photo fits" : "Only \(fits) photos fit") + " \(quoted)" + (source == nil ? "" : " here") + "." + (later.isEmpty ? " Try fewer or other words." : later)
                return nil
            }
            if hasSubject, !anyway, sure < SetBuilder.smallest || fits < SetBuilder.smallest {
                notFound = (sure == 0 ? "No photo clearly shows" : sure == 1 ? "Only 1 photo clearly shows" : "Only \(sure) photos clearly show") + " \(quoted)." + later
                hasCloser = true
                return nil
            }
        }
        var request = SetRequest(lens: lens, count: count, seeds: seeds, excluded: excluded, earlier: saved.sets.map { Set($0.photos) } + besides,
                                 feed: fitFeed ? feed.prefix(12).compactMap { traits[$0] } : [], wished: wished, roll: UInt64(Date().timeIntervalSince1970 * 10))
        let isVibed = fitVibe && vibe != nil
        if isVibed { request.vibe = await vibeScores() }
        request.isLoose = isLoose
        request.hasSubject = hasSubject
        request.isWhole = source != nil || !wish.isEmpty
        let wanted = request
        let builder = await self.builder(source, with: seeds)
        let built = await Task.detached(priority: .userInitiated, operation: { builder.build(wanted) }).value
        if Task.isCancelled { return nil }
        guard let built else {
            notFound = lens == .story && wish.isEmpty && source == nil ? "Curator needs a few days with \(count) or more photos for a story. Try fewer photos."
                : !wish.isEmpty ? "The photos that fit those words don't \(lens == .story ? "make a story" : "look alike enough for a set"). Try \(lens == .story ? "fewer" : "Story, which doesn't need them to, or other") words."
                : seeds.isEmpty ? "Curator couldn't find a new set like that. Try another kind, or fewer photos."
                : "Nothing else in your library goes with \(seeds.count == 1 ? "that photo" : "those photos") closely enough. Try another kind of match."
            return nil
        }
        await scanner.detail(built.ids)
        if Task.isCancelled { return nil }
        var set = make(built, lens: lens, format: format)
        set.fitsVibe = isVibed
        if !wish.isEmpty {
            let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
            set.wish = words
            set.title = words.prefix(1).uppercased() + words.dropFirst().prefix(48)
        }
        if !seeds.isEmpty { set.seeds = seeds }
        set.source = source.map { Array($0.prefix(3000)) }
        guard keeps else { return set }
        set.isDraft = true
        saved.sets.insert(set, at: 0)
        save()
        return set
    }

    /// A set of exactly these, in the order that suits them.
    func gather(_ ids: [String], from source: [String]?, lens: Lens) async -> PhotoSet? {
        let ids = Array(ids.filter { Library.asset($0) != nil }.prefix(20))
        guard ids.count >= SetBuilder.smallest else { return nil }
        await scanner.prepare(ids, seconds: 5)
        await scanner.detail(ids)
        if Task.isCancelled { return nil }
        let known = ids.compactMap { traits[$0] }
        var set = PhotoSet(title: autoTitle(ids, lens), lens: lens, photos: ids, match: SetBuilder(photos: known).match(of: ids), isCounted: false)
        reorder(&set) { lens == .story ? $0.sorted { ($0.date ?? .distantPast, $0.id) < ($1.date ?? .distantPast, $1.id) } : Sequencer.order($0) }
        set.seeds = Array(ids.prefix(3))
        set.source = source.map { Array($0.prefix(3000)) }
        set.isDraft = true
        saved.sets.insert(set, at: 0)
        save()
        return set
    }

    /// The name a set gets by itself.
    func autoTitle(_ ids: [String], _ lens: Lens) -> String {
        let title = Words.title(for: ids.compactMap { traits[$0] }, lens: lens)
        return lens == .story ? place(of: ids).map { "\($0), \(title)" } ?? title : title
    }

    /// Other photos for the same request. Nil when nothing really different is left.
    func another(like set: PhotoSet, besides tried: [Set<String>]) async -> PhotoSet? {
        let seeds = (set.seeds ?? []).filter { !saved.never.contains($0) && Library.asset($0) != nil }
        let words = set.wish ?? "", count = max(set.photos.count, SetBuilder.smallest)
        for anyway in words.isEmpty ? [false] : [false, true] {
            if Task.isCancelled { return nil }
            guard let new = await makeSet(lens: set.lens, count: count, format: set.format, seeds: seeds, source: set.source, wish: words, fitVibe: set.fitsVibe == true, anyway: anyway, besides: tried, keeps: false) else { continue }
            let ids = Set(new.photos), old = tried + [Set(set.photos)]
            if old.allSatisfy({ Double($0.intersection(ids).count) < 0.8 * Double(ids.count) }) { return new }
        }
        return nil
    }

    private func make(_ built: BuiltSet, lens: Lens, format: Format) -> PhotoSet {
        PhotoSet(title: autoTitle(built.ids, lens), lens: lens, photos: built.ids, match: built.match, format: format, isCounted: false)
    }

    /// The town or country most of these are from.
    func place(of ids: [String]) -> String? {
        let spots = ids.compactMap { scanner.spots[$0] }
        return spots.count * 2 >= ids.count ? Atlas.shared.name(for: spots) : nil
    }

    /// Kept for swaps, which ask the same question again after every change.
    @ObservationIgnored private var keptWish: (text: String, judged: Int, total: Int, scores: [String: Float])?

    private func scores(for text: String, _ wish: Wish) async -> [String: Float] {
        if let keptWish, keptWish.text == text, keptWish.total == scanner.total, scanner.judged == keptWish.judged || (!scanner.isDone && scanner.judged - keptWish.judged < max(200, keptWish.judged / 10)) { return keptWish.scores }
        let found = await wishes(wish, among: scanner.order, waits: false).scores
        keptWish = (text, scanner.judged, scanner.total, found)
        return found
    }

    /// How well photos fit what was typed, and how many of them clearly show it.
    private func wishes(_ wish: Wish, among ids: [String], waits: Bool = true) async -> (scores: [String: Float], sure: Int) {
        guard !wish.isEmpty else { return ([:], 0) }
        async let words = Task.detached { Meanings.of(wish.subjects + wish.ruledOut.flatMap { $0.split(separator: " ").map(String.init) }) }.value
        async let read = Task.detached { wish.needsPhrase ? Topic.phrase(wish.phrase) : nil }.value
        async let out = Task.detached { wish.ruledOut.compactMap { Topic.phrase($0) } }.value
        let (meanings, phrase, against) = await (words, read, out)
        if waits, wish.needsPhrase || !wish.ruledOut.isEmpty {
            // What's in a photo is only known after the second pass, so the ones from the right time go first.
            let facts = wish.facts, known = traits, spots = scanner.spots
            let waiting = await Task.detached { ids.filter { id in known[id].map { !$0.isSettled() && (facts.isEmpty || facts.score($0, spot: spots[id], meanings: [:]) ?? 0 > 0) } ?? false } }.value
            await scanner.prepare(Array(waiting.prefix(1500)), seconds: 10)
        }
        let known = traits, spots = scanner.spots
        return await Task.detached(priority: .userInitiated) {
            var scores: [String: Float] = [:], sure = 0
            for id in ids {
                guard let t = known[id] else { continue }
                let match = phrase.flatMap { Topic.match(t, $0) }
                guard let score = wish.score(t, spot: spots[id], match: match, against: against.compactMap { Topic.match(t, $0) }.max(), meanings: meanings) else { continue }
                scores[id] = score
                if score > 0, wish.evidence(t, match: match, meanings: meanings) >= Wish.sure { sure += 1 }
            }
            return (scores, sure)
        }.value
    }

    // MARK: Vibe

    /// The feeling somebody chose, if they chose one.
    var vibe: Vibe? { saved.vibe.flatMap { $0.isEmpty ? nil : $0 } }

    func setVibe(_ new: Vibe) {
        let isNew = new != (saved.vibe ?? Vibe())
        saved.vibe = new
        keptVibe = nil
        save()
        guard isNew else { return }
        // The sets that are waiting were made for the old one.
        getting?.cancel()
        getting = Task {
            while scanner.judged < min(max(scanner.total, 1), 200) { try? await Task.sleep(for: .seconds(1)); if Task.isCancelled { return } }
            await refill(WeeklySets.number(of: Date()))
            if !Task.isCancelled { getting = nil }
        }
    }

    @ObservationIgnored private var keptVibe: (vibe: Vibe, judged: Int, total: Int, scores: [String: Float])?

    private func vibeScores() async -> [String: Float] {
        guard let vibe else { return [:] }
        if let keptVibe, keptVibe.vibe == vibe, keptVibe.total == scanner.total, scanner.judged == keptVibe.judged || (!scanner.isDone && scanner.judged - keptVibe.judged < max(200, keptVibe.judged / 10)) { return keptVibe.scores }
        let found = await scores(for: vibe)
        keptVibe = (vibe, scanner.judged, scanner.total, found)
        return found
    }

    private func scores(for vibe: Vibe) async -> [String: Float] {
        let shelf = scanner.shelf
        return await Task.detached(priority: .userInitiated) {
            let phrases = vibe.phrases.compactMap { Topic.phrase($0) }
            return vibe.scores(shelf.photos().map { (grade: $0.grade, id: $0.id, near: Topic.near($0, phrases)) })
        }.value
    }

    /// The photos that already feel like it, no two of them alike.
    func closest(to vibe: Vibe, count: Int) async -> [String] {
        guard !vibe.isEmpty else { return [] }
        let found = await scores(for: vibe), shelf = scanner.shelf, out = excluded
        return await Task.detached(priority: .userInitiated) {
            var chosen: [PhotoTraits] = []
            for p in shelf.photos().filter({ !$0.isUtility && !out.contains($0.id) }).sorted(by: { (found[$0.id] ?? 0) + 0.1 * $0.quality > (found[$1.id] ?? 0) + 0.1 * $1.quality }).prefix(400) {
                if chosen.contains(where: { Similarity.content($0, p) > 0.75 }) { continue }
                chosen.append(p)
                if chosen.count == count { break }
            }
            return chosen.map(\.id)
        }.value
    }

    // MARK: Sets that are ready

    @ObservationIgnored private var getting: Task<Void, Never>?
    @ObservationIgnored private var triedWith: Int?

    /// Makes a few sets once a week without being asked, as soon as enough is known about the newest photos.
    private func getReady() async {
        let week = WeeklySets.number(of: Date())
        guard saved.readyWeek != week else { return }
        if let triedWith, triedWith == scanner.total { return }
        while scanner.total == 0 || scanner.judged < min(scanner.total, 200) || isMaking { try? await Task.sleep(for: .seconds(1)); if Task.isCancelled || access == .denied { return } }
        await refill(week)
        // Too little was known, so it tries again once everything has been looked at.
        guard saved.readyWeek != week else { return }
        while !scanner.isDone { try? await Task.sleep(for: .seconds(2)); if Task.isCancelled { return } }
        await refill(week)
    }

    func newReady() {
        guard !isGettingReady else { return }
        getting?.cancel() // one that's still waiting for the scan
        let before = saved.ready.map(\.id)
        getting = Task {
            await refill(WeeklySets.number(of: Date()), isAsked: true)
            getting = nil
            if saved.ready.map(\.id) == before { problem = "There are no other sets to suggest right now. New photos bring new ones." }
        }
    }
    private(set) var isGettingReady = false

    private func refill(_ week: Int, isAsked: Bool = false) async {
        isGettingReady = true
        defer { isGettingReady = false }
        let shelf = scanner.shelf, out = excluded, vibe = await vibeScores()
        let past = saved.sets.map { Set($0.photos) }, now = saved.ready.map { Set($0.photos) }, before = saved.shown.map { Set($0) }
        let roll = UInt64(Date().timeIntervalSince1970 * 10)
        let found = await Task.detached(priority: isAsked ? .userInitiated : .utility) { () -> [(set: BuiltSet, lens: Lens)] in
            let known = shelf.photos().filter(\.isCurrent)
            // The week starts with what's new. Asking for others looks at everything.
            let builder = SetBuilder(photos: isAsked ? known : Array(known.prefix(3000)))
            let requests = [(Lens.story, 10), (.blend, 8), (.color, 8), (.subject, 7), (.edit, 8)].map { lens, count in
                var request = SetRequest(lens: lens, count: count, excluded: out, earlier: past, roll: roll)
                request.vibe = vibe
                request.isPicky = true
                return request
            }
            let new = builder.several(requests, count: 5, shown: now + before)
            // Once everything was shown, it starts over, but never with what's on the page.
            return new.count >= 3 || before.isEmpty ? new : builder.several(requests, count: 5, shown: now)
        }.value
        if Task.isCancelled { return }
        for (set, _) in found { await scanner.detail(set.ids) }
        guard !found.isEmpty else {
            if scanner.isDone { triedWith = scanner.total } // nothing more turns up until there are other photos
            return
        }
        saved.shown = Array((saved.shown + saved.ready.map(\.photos)).suffix(30))
        saved.ready = found.map { var set = make($0.set, lens: $0.lens, format: .portrait); set.fitsVibe = !vibe.isEmpty; return set }
        saved.readyWeek = week
        save()
    }

    /// Opening one doesn't keep it. Until it's saved, it also stays where it was.
    func look(at set: PhotoSet) {
        if self.set(set.id) == nil {
            var draft = set
            draft.isDraft = true
            saved.sets.insert(draft, at: 0)
            save()
        }
        show(set.id)
    }

    /// Where to go back to when a new set is thrown away.
    @ObservationIgnored private var origin = Page.browse

    func show(_ id: UUID) {
        origin = tab
        tab = .sets
        path = [id]
    }

    // MARK: Saving and deleting

    /// The sets somebody kept.
    var kept: [PhotoSet] { saved.sets.filter { $0.isDraft != true } }
    var drafts: [PhotoSet] { saved.sets.filter { $0.isDraft == true } }

    func keep(_ id: UUID) {
        guard let i = saved.sets.firstIndex(where: { $0.id == id }), saved.sets[i].isDraft == true else { return }
        saved.sets[i].isDraft = nil
        saved.ready.removeAll { $0.id == id }
        save()
    }

    /// Leaves the editor without the set.
    func discard(_ id: UUID) {
        path = []
        tab = origin
        saved.plan.removeAll { $0 == id }
        saved.sets.removeAll { $0.id == id }
        save()
    }

    /// What was just deleted, so it can come back.
    private(set) var deleted: [PhotoSet] = []
    @ObservationIgnored private var planBefore: [UUID] = []
    @ObservationIgnored private var forgetting: Task<Void, Never>?

    func delete(_ ids: Set<UUID>) {
        let gone = saved.sets.filter { ids.contains($0.id) }
        guard !gone.isEmpty else { return }
        planBefore = saved.plan
        deleted = gone
        path.removeAll(where: ids.contains)
        saved.plan.removeAll(where: ids.contains)
        saved.sets.removeAll { ids.contains($0.id) }
        save()
        forgetting?.cancel()
        forgetting = Task { try? await Task.sleep(for: .seconds(8)); if !Task.isCancelled { deleted = [] } }
    }

    func undelete() {
        forgetting?.cancel()
        let here = Set(saved.sets.map(\.id))
        saved.sets = (saved.sets + deleted.filter { !here.contains($0.id) }).sorted { $0.made > $1.made }
        let back = Set(deleted.map(\.id)), now = saved.plan
        saved.plan = planBefore.filter { back.contains($0) || now.contains($0) } + now.filter { !planBefore.contains($0) }
        deleted = []
        save()
    }

    func turnDown(_ set: PhotoSet) { saved.ready.removeAll { $0.id == set.id }; save() }

    // MARK: The free plan

    /// Saving the same set again is free.
    func canExport(_ set: PhotoSet) -> Bool { set.isCounted != false || setsLeft != 0 }

    func exported(_ id: UUID) {
        keep(id)
        guard set(id)?.isCounted == false else { return }
        change(id) { $0.isCounted = true }
        if !pro.isPro {
            weekly.use()
            Keychain.save(weekly, "weekly")
        }
        save() // right away, so a set is never counted twice
    }

    // MARK: The plan for the feed

    var planned: [PhotoSet] { saved.plan.compactMap { id in saved.sets.first { $0.id == id && $0.posted == nil } } }

    func plan(_ id: UUID, _ on: Bool) {
        saved.plan.removeAll { $0 == id }
        if on { keep(id); saved.plan.insert(id, at: 0) }
        save()
    }

    /// The one right above what's already posted.
    var nextUp: PhotoSet? { planned.last }

    private func remind() { Reminders.shared.sync(nextUp, saved.postDay, lastPosted: saved.sets.compactMap(\.posted).max()) }

    /// Puts planned sets where their covers go best with their neighbors. False if they already are.
    func arrangePlan() -> Bool {
        let sets = planned.filter { $0.photos.first.map { traits[$0] != nil } ?? false }
        /// The cover the way it will look, with its style.
        func cover(_ set: PhotoSet) -> PhotoTraits {
            var t = traits[set.photos[0]]!
            let styling = styling(for: t.id, in: set)
            if !styling.isPlain { t.palette = t.palette.map { Swatch(color: styling.apply($0.color), weight: $0.weight) } }
            return t
        }
        let order = FeedOrder.best(sets.map(cover), above: feed.prefix(3).compactMap { traits[$0] })
        guard order != Array(sets.indices) else { return false }
        let first = order.map { sets[$0].id }
        saved.plan = first + saved.plan.filter { !first.contains($0) }
        save()
        return true
    }

    func movePlanned(_ id: UUID, to target: UUID) {
        guard let to = saved.plan.firstIndex(of: target), saved.plan.contains(id) else { return }
        saved.plan = Board.moved(saved.plan, id, to: to)
        save()
    }

    // MARK: Changing sets

    func set(_ id: UUID) -> PhotoSet? { saved.sets.first { $0.id == id } }

    func change(_ id: UUID, _ edit: (inout PhotoSet) -> Void) {
        guard let i = saved.sets.firstIndex(where: { $0.id == id }) else { return }
        let before = saved.sets[i].photos
        edit(&saved.sets[i])
        if saved.sets[i].posted != nil { saved.sets[i].isDraft = nil }
        let now = saved.sets[i].photos, known = photos(saved.sets[i])
        if now != before {
            // Right after launch the measurements aren't loaded yet, and the old numbers are better than wrong ones.
            if known.count == now.count { saved.sets[i].match = SetBuilder(photos: known).match(of: now) }
            let new = now.filter { !before.contains($0) }
            if !new.isEmpty { Task { await scanner.detail(new) } } // where to crop
        }
        saveSoon()
    }

    /// Puts a set back the way it was.
    func restore(_ set: PhotoSet) {
        guard let i = saved.sets.firstIndex(where: { $0.id == set.id }) else { return }
        var old = set
        // Undo is for the photos and the style. What was saved and posted stays true.
        // Going back to photos that were paid for is free, and trying others doesn't make those free.
        let now = Set(saved.sets[i].photos), isSame = now.intersection(old.photos).count * 2 >= min(now.count, old.photos.count)
        if isSame { old.isCounted = saved.sets[i].isCounted }
        old.posted = saved.sets[i].posted
        old.isDraft = saved.sets[i].isDraft
        old.caption = saved.sets[i].caption
        saved.sets[i] = old
        saveSoon()
    }

    /// Photos that were deleted, or that Curator isn't allowed to see anymore.
    func gone(from set: PhotoSet) -> [String] { set.photos.filter { Library.asset($0) == nil } }

    func reorder(_ set: inout PhotoSet, by order: ([PhotoTraits]) -> [PhotoTraits]) {
        let sorted = order(photos(set)).map(\.id), known = Set(sorted)
        set.photos = sorted + set.photos.filter { !known.contains($0) } // never loses one that isn't measured yet
    }

    func photos(_ set: PhotoSet) -> [PhotoTraits] { set.photos.compactMap { traits[$0] } }

    func alternatives(for photo: String, in set: PhotoSet, limit: Int = 12) async -> [PhotoTraits] {
        var builder = await self.builder()
        let excluded = self.excluded
        if let text = set.wish {
            let wish = Wish(text, here: scanner.here)
            let fitting = SetBuilder.fitting(builder.photos, await scores(for: text, wish), isLoose: wish.isLoose, hasSubject: !wish.subjects.isEmpty), here = Set(fitting.map(\.id))
            builder = SetBuilder(photos: fitting + set.photos.filter { !here.contains($0) }.compactMap { traits[$0] })
        }
        let found = builder, vibe = set.fitsVibe == true ? await vibeScores() : [:]
        return await Task.detached(priority: .userInitiated) { found.alternatives(for: photo, in: set.photos, lens: set.lens, excluded: excluded, vibe: vibe, limit: limit) }.value
    }

    func neverSuggest(_ photo: String) { saved.never.insert(photo); save() }

    func styling(for photo: String, in set: PhotoSet, includingMatch: Bool = true) -> Styling {
        let look = set.style(of: photo)
        guard includingMatch, look.match > 0, let leader = set.leader, leader != photo, let own = traits[photo], let goal = traits[leader] else { return Styling(shift: nil, look: look) }
        return Styling(shift: GradeShift(from: own.grade, to: goal.grade, strength: look.match), look: look)
    }

    /// Where a photo is cropped: where it was put, or around its subject.
    func framing(for photo: String, in set: PhotoSet) -> Framing {
        set.frames?[photo] ?? Framing(x: Double(traits[photo]?.focusX ?? 0.5), y: Double(traits[photo]?.focusY ?? 0.5))
    }

    // MARK: Export

    /// Writes the finished pictures to a temporary folder, in order.
    func export(_ set: PhotoSet, progress: @escaping (Int) -> Void) async -> [URL] {
        // Each in its own folder, because Photos or another app may still be reading the last one.
        let all = FileManager.default.temporaryDirectory.appendingPathComponent("exports", isDirectory: true)
        for old in (try? FileManager.default.contentsOfDirectory(at: all, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            if let made = try? old.resourceValues(forKeys: [.creationDateKey]).creationDate, Date().timeIntervalSince(made) > 3600 { try? FileManager.default.removeItem(at: old) }
        }
        let folder = all.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var files: [URL] = []
        for (i, id) in set.photos.enumerated() {
            let styling = styling(for: id, in: set, includingMatch: pro.isPro)
            if let file = await Renderer.export(id, number: i + 1, format: set.format, framing: framing(for: id, in: set), styling: styling, in: folder) { files.append(file) }
            progress(i + 1)
        }
        return files
    }
}

/// Small files in the app's own folder.
enum Disk {
    private static func file(_ name: String) -> URL { URL.applicationSupportDirectory.appendingPathComponent(name + ".plist") }

    static func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        (try? Data(contentsOf: file(name))).flatMap { try? PropertyListDecoder().decode(type, from: $0) }
    }

    /// Sets a file aside that couldn't be read, so the next save doesn't replace it.
    static func keepCopy(_ name: String) {
        let old = file(name)
        guard FileManager.default.fileExists(atPath: old.path) else { return }
        try? FileManager.default.copyItem(at: old, to: URL.applicationSupportDirectory.appendingPathComponent("\(name)-\(Int(Date().timeIntervalSince1970)).plist"))
    }

    /// Keeps a file or folder out of iCloud and computer backups.
    static func staysHere(_ url: URL) {
        var url = url, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
    static func staysHere(_ name: String) { staysHere(file(name)) }

    static func save<T: Encodable>(_ value: T, _ name: String) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        if let data = try? encoder.encode(value) { try? data.write(to: file(name), options: .atomic) }
    }
}

/// The weekly count lives in the Keychain, so deleting the app doesn't reset it.
enum Keychain {
    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Curator", kSecAttrAccount as String: name]
    }

    static func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        var found: CFTypeRef?
        let wanted = query(name).merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(wanted as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, _ name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        let new = [kSecValueData as String: data]
        if SecItemUpdate(query(name) as CFDictionary, new as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query(name).merging(new) { $1 } as CFDictionary, nil)
        }
    }
}
