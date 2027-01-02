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
    /// Nil in sets from before there was more than `matchEdit`.
    var look: Look?
    /// Crops that were moved by hand.
    var frames: [String: Framing]?

    var style: Look {
        get { look ?? Look(match: matchEdit) }
        set { look = newValue }
    }
}

/// What's kept between launches, apart from the measurements.
struct Saved: Codable {
    var sets: [PhotoSet] = []
    var never: Set<String> = []
    var feed: [String] = []
}

@MainActor
@Observable
final class AppModel {
    enum Access { case unknown, denied, limited, full }
    enum Page: Hashable { case sets, browse, feed, settings }

    let pro = ProStore()
    private(set) var access = Access.unknown
    var tab = Page.sets
    var path: [UUID] = []
    var browsing: [Gallery] = []
    var paywall: ProReason?
    var problem: String?
    /// Shown on the New set page, which covers the alert above.
    var notFound: String?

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

    /// Opens the Pro page once the sheet in front has closed. iOS drops it otherwise.
    func showPro(_ reason: ProReason) {
        Task {
            try? await Task.sleep(for: .seconds(0.6))
            paywall = reason
        }
    }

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
        if access == .full || access == .limited { await open() }
    }

    private func open() async {
        if !loaded {
            loaded = true
            weekly = Keychain.load(WeeklySets.self, "weekly") ?? WeeklySets()
            saved = Disk.load(Saved.self, "saved") ?? Saved()
        }
        scanner.start()
        #if DEBUG
        await showForPictures()
        #endif
    }

    #if DEBUG
    /// Opens a page with sample sets in it, for pictures: -show set, sets or feed.
    func showForPictures() async {
        if UserDefaults.standard.bool(forKey: "sampleAlbums") { await Library.makeSampleAlbums() }
        guard let page = UserDefaults.standard.string(forKey: "show") else { return }
        while !isReady || !scanner.isDone { try? await Task.sleep(for: .seconds(0.3)) }
        if saved.sets.isEmpty { for lens in [Lens.color, .edit, .blend, .moment] { _ = await makeSet(lens: lens, count: 7, format: .portrait) } }
        if page == "feed" { saved.feed = Array(scanner.order.prefix(6)); tab = .feed }
        if page == "browse" || page == "gallery" { tab = .browse }
        if page == "set", let first = saved.sets.last { path = [first.id] }
    }
    #endif

    // MARK: Saving

    func save() {
        guard loaded else { return }
        Disk.save(saved, "saved")
    }

    // MARK: Sets

    private var builder: SetBuilder {
        SetBuilder(photos: scanner.photos())
    }

    /// Posted photos don't come back, and neither do the ones someone turned down.
    var excluded: Set<String> {
        saved.sets.filter { $0.posted != nil }.reduce(into: saved.never) { $0.formUnion($1.photos) }.union(saved.feed)
    }

    /// What's already on someone's profile: posted sets, then the photos they picked. Newest first.
    var feed: [String] {
        saved.sets.filter { $0.posted != nil }.sorted { $0.posted! > $1.posted! }.compactMap(\.photos.first) + saved.feed
    }

    func makeSet(lens: Lens, count: Int, format: Format, seed: String? = nil, source: [String]? = nil, wish text: String = "", fitFeed: Bool = false) async -> PhotoSet? {
        guard !isMaking else { return nil }
        guard setsLeft != 0 else { return nil }
        notFound = nil
        isMaking = true
        defer { isMaking = false }
        if let seed { await scanner.prepare([seed], seconds: 5) }
        if let source {
            preparing = (0, source.count)
            await scanner.prepare(source, seconds: 12) { preparing = ($0, source.count) }
            preparing = nil
        }
        let wish = Wish(text, here: scanner.here)
        let wished = await wishes(wish, among: source ?? scanner.order)
        if !wish.isEmpty {
            let fits = SetBuilder.fitting(scanner.photos(source).filter { !excluded.contains($0.id) }, wished, isLoose: wish.isLoose).count
            guard fits >= SetBuilder.smallest else {
                if !wish.places.isEmpty, !(source ?? scanner.order).contains(where: { id in scanner.spots[id].map { spot in wish.places.contains { $0.contains(spot) } } ?? false }) {
                    notFound = "None of your photos say they were taken in \(wish.places.map(\.name).joined(separator: " or ")). \(scanner.spots.count.formatted()) of \(scanner.total.formatted()) have a location."
                    return nil
                }
                notFound = (fits == 0 ? "No photos fit" : fits == 1 ? "Only 1 photo fits" : "Only \(fits) photos fit") + " “\(text.trimmingCharacters(in: .whitespaces))”" + (source == nil ? "" : " here") + ". " + (wish.needsPhrase && !scanner.isDone ? "Curator has looked closely at \(scanner.judged.formatted()) of \(scanner.total.formatted()) photos so far, so try again in a while." : "Try fewer or other words.")
                return nil
            }
        }
        var request = SetRequest(lens: lens, count: count, seed: seed, excluded: excluded, earlier: saved.sets.map { Set($0.photos) },
                                 feed: fitFeed ? feed.prefix(12).compactMap { traits[$0] } : [], wished: wished, roll: UInt64(Date().timeIntervalSince1970 * 10))
        request.isLoose = wish.isLoose
        let wanted = request
        let builder = source.map { ids in SetBuilder(photos: scanner.photos(ids + (seed.map { ids.contains($0) ? [] : [$0] } ?? []))) } ?? self.builder
        guard let built = await Task.detached(priority: .userInitiated, operation: { builder.build(wanted) }).value else {
            notFound = !wish.isEmpty ? "The photos that fit those words don't look alike enough for a set. Try another kind, or other words." : seed == nil ? "Curator couldn't find a new set like that. Try another kind, or fewer photos."
                : "Nothing else in your library goes with that photo closely enough. Try another kind of match."
            return nil // nothing found, nothing counted
        }
        await scanner.detail(built.ids)
        var set = PhotoSet(title: Words.title(for: built.ids.compactMap { traits[$0] }, lens: lens), lens: lens, photos: built.ids, match: built.match, format: format)
        if !wish.isEmpty {
            let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
            set.wish = words
            set.title = words.prefix(1).uppercased() + words.dropFirst().prefix(48)
        }
        saved.sets.insert(set, at: 0)
        if !pro.isPro, !built.isRepeat {
            weekly.use()
            Keychain.save(weekly, "weekly")
        }
        save()
        return set
    }

    /// How well photos fit what was typed.
    private func wishes(_ wish: Wish, among ids: [String]) async -> [String: Float] {
        guard !wish.isEmpty else { return [:] }
        async let words = Task.detached { Meanings.of(wish.subjects) }.value
        async let read = Task.detached { wish.needsPhrase ? Topic.phrase(wish.phrase) : nil }.value
        let (meanings, phrase) = await (words, read)
        if wish.needsPhrase {
            // What's in a photo is only known after the second pass, so the ones from the right time go first.
            let facts = wish.facts
            let waiting = ids.filter { id in traits[id].map { !$0.isCurrent && (facts.isEmpty || facts.score($0, spot: scanner.spots[id], meanings: [:]) ?? 0 > 0) } ?? false }
            await scanner.prepare(Array(waiting.prefix(1500)), seconds: 10)
        }
        return Dictionary(ids.compactMap { id in traits[id].flatMap { t in wish.score(t, spot: scanner.spots[id], match: phrase.flatMap { Topic.match(t, $0) }, meanings: meanings) }.map { (id, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    func set(_ id: UUID) -> PhotoSet? { saved.sets.first { $0.id == id } }

    func change(_ id: UUID, _ edit: (inout PhotoSet) -> Void) {
        guard let i = saved.sets.firstIndex(where: { $0.id == id }) else { return }
        let before = saved.sets[i].photos
        edit(&saved.sets[i])
        if saved.sets[i].photos != before { saved.sets[i].match = SetBuilder(photos: photos(saved.sets[i])).match(of: saved.sets[i].photos) }
        save()
    }

    /// Puts a set back the way it was.
    func restore(_ set: PhotoSet) {
        guard let i = saved.sets.firstIndex(where: { $0.id == set.id }) else { return }
        saved.sets[i] = set
        save()
    }

    func delete(_ id: UUID) {
        path.removeAll { $0 == id }
        saved.sets.removeAll { $0.id == id }
        save()
    }

    func photos(_ set: PhotoSet) -> [PhotoTraits] { set.photos.compactMap { traits[$0] } }

    func alternatives(for photo: String, in set: PhotoSet, limit: Int = 12) async -> [PhotoTraits] {
        var builder = self.builder
        let excluded = self.excluded
        if let text = set.wish {
            let wish = Wish(text, here: scanner.here)
            let fitting = SetBuilder.fitting(builder.photos, await wishes(wish, among: scanner.order), isLoose: wish.isLoose), here = Set(fitting.map(\.id))
            builder = SetBuilder(photos: fitting + set.photos.filter { !here.contains($0) }.compactMap { traits[$0] })
        }
        let found = builder
        return await Task.detached(priority: .userInitiated) { found.alternatives(for: photo, in: set.photos, lens: set.lens, excluded: excluded, limit: limit) }.value
    }

    func neverSuggest(_ photo: String) { saved.never.insert(photo); save() }

    func styling(for photo: String, in set: PhotoSet, includingMatch: Bool = true) -> Styling {
        let look = set.style
        let shift = includingMatch && look.match > 0 ? traits[photo].map { GradeShift(from: $0.grade, toward: photos(set).map(\.grade), strength: look.match) } : nil
        return Styling(shift: shift, look: look)
    }

    /// Where a photo is cropped: where it was put, or around its subject.
    func framing(for photo: String, in set: PhotoSet) -> Framing {
        set.frames?[photo] ?? Framing(x: Double(traits[photo]?.focusX ?? 0.5), y: Double(traits[photo]?.focusY ?? 0.5))
    }

    // MARK: Export

    /// Writes the finished pictures to a temporary folder, in order.
    func export(_ set: PhotoSet, progress: @escaping (Int) -> Void) async -> [URL] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(set.id)", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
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
