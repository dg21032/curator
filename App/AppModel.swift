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
    enum Page: Hashable { case sets, feed, settings }

    let pro = ProStore()
    private(set) var access = Access.unknown
    var tab = Page.sets
    var path: [UUID] = []
    var paywall: ProReason?
    var problem: String?
    /// Shown on the New set page, which covers the alert above.
    var notFound: String?

    private(set) var traits: [String: PhotoTraits] = [:]
    private(set) var total = 0
    private(set) var isReading = false
    private(set) var isMaking = false
    private(set) var weekly = WeeklySets()
    var saved = Saved()

    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var unreadable: Set<String> = []
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var loaded = false

    /// Enough photos to choose from before the first set.
    static let enough = 24

    var measured: Int { min(traits.count, total) }
    var isReady: Bool { measured >= SetBuilder.smallest && (measured >= Self.enough || !isReading) }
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
            let known = await Task.detached { Disk.load([PhotoTraits].self, "traits") ?? [] }.value
            traits = Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        read()
        #if DEBUG
        await showForPictures()
        #endif
    }

    /// Measures whatever is new, newest first. Stops and starts freely.
    func read() {
        guard reading == nil else { return }
        reading = Task {
            defer { reading = nil; isReading = false }
            let assets = await Task.detached { Library.photos() }.value
            let ids = Set(assets.map(\.localIdentifier))
            order = assets.map(\.localIdentifier)
            total = assets.count
            traits = traits.filter { ids.contains($0.key) }
            let new = assets.filter { traits[$0.localIdentifier] == nil && !unreadable.contains($0.localIdentifier) }
            guard !new.isEmpty else { return }
            isReading = true
            await withTaskGroup(of: (String, PhotoTraits?).self) { group in
                // A few at a time keeps the phone cool.
                var waiting = new.makeIterator()
                for _ in 0..<3 {
                    if let asset = waiting.next() { group.addTask { (asset.localIdentifier, await Analyzer.measure(asset)) } }
                }
                var found: [(String, PhotoTraits?)] = []
                var sinceSave = 0
                while let one = await group.next() {
                    if Task.isCancelled { return }
                    found.append(one)
                    if let asset = waiting.next() { group.addTask { (asset.localIdentifier, await Analyzer.measure(asset)) } }
                    // The screen updates every few photos. Every single one would be wasted work in a big library.
                    guard found.count >= 8 || group.isEmpty else { continue }
                    for (id, t) in found { if let t { traits[id] = t } else { unreadable.insert(id) } }
                    sinceSave += found.count
                    found = []
                    if sinceSave >= 500 { sinceSave = 0; saveTraits() }
                }
            }
            saveTraits()
        }
    }

    #if DEBUG
    /// Opens a page with sample sets in it, for pictures: -show set, sets or feed.
    func showForPictures() async {
        guard let page = UserDefaults.standard.string(forKey: "show") else { return }
        while !isReady || isReading { try? await Task.sleep(for: .seconds(0.3)) }
        if saved.sets.isEmpty { for lens in [Lens.color, .edit, .blend, .moment] { _ = await makeSet(lens: lens, count: 7, format: .portrait) } }
        if page == "feed" { saved.feed = Array(order.prefix(6)); tab = .feed }
        if page == "set", let first = saved.sets.last { path = [first.id] }
    }
    #endif

    // MARK: Saving

    func save() {
        guard loaded else { return }
        Disk.save(saved, "saved")
    }

    private func saveTraits() {
        let all = Array(traits.values)
        Task.detached(priority: .utility) { Disk.save(all, "traits") }
    }

    // MARK: Sets

    private var builder: SetBuilder {
        SetBuilder(photos: order.compactMap { traits[$0] })
    }

    /// Posted photos don't come back, and neither do the ones someone turned down.
    var excluded: Set<String> {
        saved.sets.filter { $0.posted != nil }.reduce(into: saved.never) { $0.formUnion($1.photos) }.union(saved.feed)
    }

    /// What's already on someone's profile: posted sets, then the photos they picked. Newest first.
    var feed: [String] {
        saved.sets.filter { $0.posted != nil }.sorted { $0.posted! > $1.posted! }.compactMap(\.photos.first) + saved.feed
    }

    func makeSet(lens: Lens, count: Int, format: Format, seed: String? = nil, fitFeed: Bool = false) async -> PhotoSet? {
        guard !isMaking else { return nil }
        guard setsLeft != 0 else { return nil }
        notFound = nil
        isMaking = true
        defer { isMaking = false }
        if let seed { await measureNow([seed]) }
        let request = SetRequest(lens: lens, count: count, seed: seed, excluded: excluded, earlier: saved.sets.map { Set($0.photos) },
                                 feed: fitFeed ? feed.prefix(12).compactMap { traits[$0] } : [], roll: UInt64(Date().timeIntervalSince1970 * 10))
        let builder = self.builder
        guard let built = await Task.detached(priority: .userInitiated, operation: { builder.build(request) }).value else {
            notFound = seed == nil ? "Curator couldn't find a new set like that. Try another kind, or fewer photos."
                : "Nothing else in your library goes with that photo closely enough. Try another kind of match."
            return nil // nothing found, nothing counted
        }
        let set = PhotoSet(title: Words.title(for: built.ids.compactMap { traits[$0] }, lens: lens), lens: lens, photos: built.ids, match: built.match, format: format)
        saved.sets.insert(set, at: 0)
        if !pro.isPro {
            weekly.use()
            Keychain.save(weekly, "weekly")
        }
        save()
        return set
    }

    /// Measures photos someone picked by hand, if their turn hasn't come yet.
    func measureNow(_ ids: [String]) async {
        for id in ids where traits[id] == nil {
            guard let asset = Library.asset(id), let found = await Analyzer.measure(asset) else { continue }
            traits[id] = found
            if !order.contains(id) { order.append(id) }
        }
    }

    func set(_ id: UUID) -> PhotoSet? { saved.sets.first { $0.id == id } }

    func change(_ id: UUID, _ edit: (inout PhotoSet) -> Void) {
        guard let i = saved.sets.firstIndex(where: { $0.id == id }) else { return }
        let before = saved.sets[i].photos
        edit(&saved.sets[i])
        if saved.sets[i].photos != before { saved.sets[i].match = SetBuilder(photos: photos(saved.sets[i])).match(of: saved.sets[i].photos) }
        save()
    }

    func delete(_ id: UUID) {
        path.removeAll { $0 == id }
        saved.sets.removeAll { $0.id == id }
        save()
    }

    func photos(_ set: PhotoSet) -> [PhotoTraits] { set.photos.compactMap { traits[$0] } }

    func alternatives(for photo: String, in set: PhotoSet) async -> [PhotoTraits] {
        let builder = self.builder, excluded = self.excluded
        return await Task.detached(priority: .userInitiated) { builder.alternatives(for: photo, in: set.photos, lens: set.lens, excluded: excluded) }.value
    }

    func neverSuggest(_ photo: String) { saved.never.insert(photo); save() }

    func shift(for photo: String, in set: PhotoSet) -> GradeShift? {
        guard set.matchEdit > 0, let own = traits[photo] else { return nil }
        return GradeShift(from: own.grade, toward: photos(set).map(\.grade), strength: set.matchEdit)
    }

    // MARK: Export

    /// Writes the finished pictures to a temporary folder, in order.
    func export(_ set: PhotoSet, progress: @escaping (Int) -> Void) async -> [URL] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(set.id)", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var files: [URL] = []
        for (i, id) in set.photos.enumerated() {
            let t = traits[id]
            let focus = CGPoint(x: CGFloat(t?.focusX ?? 0.5), y: CGFloat(t?.focusY ?? 0.5))
            if let file = await Renderer.export(id, number: i + 1, format: set.format, focus: focus, shift: pro.isPro ? shift(for: id, in: set) : nil, in: folder) { files.append(file) }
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
