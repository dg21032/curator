import BackgroundTasks
import CuratorCore
import Observation
import Photos
import UIKit

/// Measures the library in two passes. The first takes color, edit and date from tiny thumbnails, which is enough for most
/// sets. The second runs two models on each photo. Labels, faces and crops wait until a photo is in a set.
@MainActor
@Observable
final class Scanner {
    static let shared = Scanner()

    private(set) var traits: [String: PhotoTraits] = [:]
    /// What Photos already knows, without opening a picture. Newest first.
    private(set) var order: [String] = []
    @ObservationIgnored private(set) var facts: [String: Facts] = [:]
    /// Kept, because looking each one up again takes longer than reading its thumbnail.
    @ObservationIgnored private var assets: [String: PHAsset] = [:]
    /// Where photos were taken, worked out on the phone. Ones from a camera get the place of the phone at the time.
    private(set) var spots: [String: Spot] = [:]
    /// The same, one for each ten kilometers or so, and the names of the most common ones.
    @ObservationIgnored private(set) var here: Set<Spot> = []
    private(set) var commonPlaces: [String] = []
    private(set) var looked = 0
    private(set) var judged = 0
    private(set) var isScanning = false
    /// Photos a second in each pass, measured on this iPhone.
    private(set) var lookRate = UserDefaults.standard.double(forKey: "lookRate")
    private(set) var judgeRate = UserDefaults.standard.double(forKey: "judgeRate")
    private(set) var isFinishing = false
    /// The list of photos has been read at least once.
    private(set) var hasListed = false
    /// Photos in sets and the feed. They're measured even if they aren't in the usual list, such as finished copies.
    @ObservationIgnored var alsoNeeded: () -> Set<String> = { [] }

    struct Facts: Sendable { var isFavorite: Bool; var rating: Int }

    @ObservationIgnored private let log = TraitLog(file: URL.applicationSupportDirectory.appendingPathComponent("traits.log"))
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var scan: Task<Void, Never>?
    @ObservationIgnored private var unsaved: [String: PhotoTraits] = [:]
    @ObservationIgnored private var savedAt = Date()
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var unreadable: Set<String> = []
    /// Photos without any picture on this iPhone, and when that was. Kept between launches, so they aren't asked for every time.
    @ObservationIgnored private var skipped: [String: Date] = [:]
    @ObservationIgnored private var skippedChanged = false

    /// What the last scan had to do, and why. Shown in Settings.
    struct Report: Codable { var date = Date(); var new = 0, edited = 0, unfinished = 0, updated = 0, retried = 0; var total: Int { new + edited + unfinished + updated + retried } }
    private(set) var report = UserDefaults.standard.data(forKey: "scanReport").flatMap { try? JSONDecoder().decode(Report.self, from: $0) }

    /// Photos someone is waiting for.
    @ObservationIgnored private var first: [String] = []
    @ObservationIgnored private var watcher: LibraryWatcher?

    var total: Int { order.count }
    var isDone: Bool { !order.isEmpty && judged >= total }

    // MARK: Scanning

    /// Safe to call at any time. It continues wherever the last scan stopped.
    func start() {
        guard scan == nil else { return }
        scan = Task {
            await load()
            await refresh()
            hasListed = true
            account()
            isScanning = looked < total || judged < total
            await pass(.look)
            let more = alsoNeeded().filter { traits[$0] == nil }
            if !more.isEmpty { await prepare(Array(more), seconds: 20) }
            await pass(.judge)
            await flush()
            isScanning = false
            #if DEBUG
            if judged >= total, total > 0, !traits.isEmpty { try? Data().write(to: URL.applicationSupportDirectory.appendingPathComponent("scanned")) }
            #endif
            await People.shared.find(in: order)
            scan = nil
        }
        if watcher == nil { watcher = LibraryWatcher { [weak self] in self?.restart() } }
    }

    func stop() async {
        scan?.cancel()
        await scan?.value
        await flush()
    }

    private func account() {
        var now = Report()
        for id in order where !unreadable.contains(id) {
            guard let t = traits[id] else { now.new += 1; continue }
            if stale.contains(id) { now.edited += 1 }
            if t.isSettled() { continue }
            if t.tried != nil { now.retried += 1 } else if (t.level ?? 2) < 1 { now.unfinished += 1 } else { now.updated += 1 }
        }
        guard now.total > 0 else { return }
        report = now
        UserDefaults.standard.set(try? JSONEncoder().encode(now), forKey: "scanReport")
        Analyzer.log.notice("SCAN needs new \(now.new, privacy: .public) edited \(now.edited, privacy: .public) unfinished \(now.unfinished, privacy: .public) updated \(now.updated, privacy: .public) retried \(now.retried, privacy: .public)")
    }

    /// Something was added, deleted or edited.
    private func restart() {
        Task {
            await stop()
            start()
        }
    }

    /// Returns once what was measured before is in memory.
    func load() async {
        if loading == nil {
            loading = Task {
                let log = log
                let old = URL.applicationSupportDirectory.appendingPathComponent("traits.plist")
                let (found, isWorn) = await Task.detached { () -> ([String: PhotoTraits], Bool) in
                    var (known, written) = log.load()
                    // The first version kept one big file.
                    if known.isEmpty, let all = Disk.load([PhotoTraits].self, "traits") {
                        known = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                        written = .max
                    }
                    return (known, written > known.count * 2 + 200)
                }.value
                traits = found
                skipped = Disk.load([String: Date].self, "skipped") ?? [:]
                // Tidied up afterwards, so nobody waits for it. Anything new is written after it.
                if isWorn {
                    saving = Task { await Task.detached(priority: .utility) { if (try? log.rewrite(Array(found.values))) != nil { try? FileManager.default.removeItem(at: old) } }.value }
                }
            }
        }
        await loading?.value
    }

    /// Reads the list of photos and what Photos knows about them. Quick, because no picture is opened.
    private func refresh() async {
        let (ids, assets, facts, edited) = await Task.detached { () -> ([String], [String: PHAsset], [String: Facts], [String: (date: Date, isAdjusted: Bool)]) in
            var ids: [String] = [], assets: [String: PHAsset] = [:], facts: [String: Facts] = [:], edited: [String: (date: Date, isAdjusted: Bool)] = [:]
            for asset in Library.photos() {
                ids.append(asset.localIdentifier)
                assets[asset.localIdentifier] = asset
                var rating = 0
                if #available(iOS 27, *) { rating = asset.rating.rawValue }
                if asset.isFavorite || rating > 0 { facts[asset.localIdentifier] = Facts(isFavorite: asset.isFavorite, rating: rating) }
                if let date = asset.modificationDate { edited[asset.localIdentifier] = (date, asset.hasAdjustments) }
            }
            return (ids, assets, facts, edited)
        }.value
        self.facts = facts
        self.assets = assets
        order = ids
        let here = Set(ids).union(alsoNeeded())
        // Only when everything can be seen does a missing photo mean it was deleted. Otherwise access may come back, and
        // measuring it again would be a waste.
        if Library.access == .authorized, !ids.isEmpty, traits.keys.contains(where: { !here.contains($0) }) { traits = traits.filter { here.contains($0.key) } }
        let known = spots, list = ids.compactMap { assets[$0] }
        (self.spots, self.here, self.commonPlaces) = await Task.detached { () -> ([String: Spot], Set<Spot>, [String]) in
            let atlas = Atlas.shared
            let places = list.compactMap { asset in asset.location.map { (id: asset.localIdentifier, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) } }
            var found = atlas.spots(places.filter { known[$0.id] == nil }), all: [(id: String, date: Date, spot: Spot?)] = []
            for one in places { if let old = known[one.id] { found[one.id] = old } }
            for asset in list {
                let id = asset.localIdentifier
                if let date = asset.creationDate { all.append((id, date, found[id])) }
            }
            found.merge(Atlas.fill(all)) { own, _ in own }
            let here = Dictionary(found.values.map { ([Int($0.latitude * 10), Int($0.longitude * 10)], $0) }, uniquingKeysWith: { first, _ in first }).values
            return (found, Set(here), atlas.common(Array(found.values)))
        }.value
        // Photos edited since they were measured need a new look. Going back to the original counts too.
        stale = Set(edited.compactMap { id, change in traits[id]?.needsLook(changed: change.date, isAdjusted: change.isAdjusted) == true ? id : nil })
        for (id, date) in skipped where Date().timeIntervalSince(date) < 14 * 86400 && (edited[id]?.date ?? .distantPast) < date { unreadable.insert(id) }
        count()
    }

    @ObservationIgnored private var stale: Set<String> = []

    private func count() {
        looked = order.count(where: { traits[$0] != nil || unreadable.contains($0) })
        let now = Date()
        judged = order.count(where: { traits[$0]?.isSettled(now) == true || unreadable.contains($0) })
    }

    private enum Pass: Sendable { case look, judge }

    private struct Job: Sendable {
        var id: String
        var asset: PHAsset?
        var old: PhotoTraits?

        func run(_ pass: Pass) async -> (String, PhotoTraits?) {
            (id, pass == .look ? await Analyzer.look(id, asset, old: old) : await Analyzer.judge(id, asset, old))
        }
    }

    private func needs(_ id: String, _ pass: Pass) -> Bool {
        if unreadable.contains(id) { return false }
        switch pass {
        case .look: return traits[id] == nil || stale.contains(id)
        case .judge: return traits[id].map { !$0.isSettled() } ?? false
        }
    }

    private func pass(_ pass: Pass) async {
        if Task.isCancelled { return }
        // Worked out away from the main thread, because going through a big library takes a moment even when nothing is new.
        let (list, known, loved, old, skipped, now) = (order, traits, Set(facts.keys), stale, unreadable, Date())
        let (all, neighbors) = await Task.detached { () -> ([String], [String: String]) in
            let waiting = ScanOrder.order(list, favorites: loved).filter { id in
                if skipped.contains(id) { return false }
                return pass == .look ? known[id] == nil || old.contains(id) : known[id].map { !$0.isSettled(now) } ?? false
            }
            return (waiting, pass == .judge && !waiting.isEmpty ? Dictionary(zip(list.dropFirst(), list), uniquingKeysWith: { first, _ in first }) : [:])
        }.value
        if all.isEmpty, first.isEmpty { count(); return }
        var at = 0
        var twins = 0
        let began = Date(), pause = total > 8000 ? 1.5 : 0.4 // counting a big library takes a while
        var done = 0, shown = Date()
        var batch: [(String, PhotoTraits?)] = [], later: [String] = []
        defer { if !later.isEmpty { first += later.reversed() } }

        func next() -> String? {
            while let id = first.popLast() {
                if needs(id, pass), !busy.contains(id) { return id }
                if pass == .look, needs(id, .judge) { later.append(id) } // its turn comes in the next pass
            }
            while at < all.count {
                let id = all[at]
                at += 1
                if needs(id, pass), !busy.contains(id) { return id }
            }
            return nil
        }
        func show() {
            for (id, t) in batch {
                if let t { traits[id] = t; unsaved[id] = t; stale.remove(id) }
                // A model failed, or the picture is only in iCloud. That's written down, or every launch would try again.
                if pass == .judge, t?.isCurrent != true, var left = t ?? traits[id] {
                    left.gaveUp()
                    traits[id] = left
                    unsaved[id] = left
                } else if t == nil {
                    unreadable.insert(id)
                    if traits[id] == nil { self.skipped[id] = Date(); skippedChanged = true }
                }
            }
            batch = []
            shown = Date()
            count()
            if unsaved.count >= 400 || Date().timeIntervalSince(savedAt) > 4 { Task { await flush() } }
        }

        /// The next photo that really needs work. Shots seconds apart share one judgment.
        func job() -> Job? {
            while let id = next() {
                if pass == .judge, let t = traits[id], let near = neighbors[id], let twin = traits[near], twin.isCurrent, twin.content != nil, t.isTwin(of: twin) {
                    var copy = t
                    copy.copyJudgment(of: twin)
                    traits[id] = copy
                    unsaved[id] = copy
                    twins += 1
                    continue
                }
                busy.insert(id)
                return Job(id: id, asset: assets[id], old: traits[id])
            }
            return nil
        }
        await withTaskGroup(of: (String, PhotoTraits?).self) { group in
            // Thumbnails are mostly waiting on the library, so more at once helps. The models share one chip, so it doesn't.
            for _ in 0..<(pass == .look ? 6 : 2) {
                if let job = job() { group.addTask { await job.run(pass) } }
            }
            while let one = await group.next() {
                busy.remove(one.0)
                batch.append(one)
                done += 1
                if Date().timeIntervalSince(shown) > pause || group.isEmpty { show() }
                if Task.isCancelled { continue } // let the ones in progress finish
                // A hot phone gets a rest.
                if ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue { try? await Task.sleep(for: .seconds(1)) }
                if let job = job() { group.addTask { await job.run(pass) } }
            }
            show()
        }
        let seconds = Date().timeIntervalSince(began)
        if done >= 30, seconds > 0.5 {
            let rate = Double(done) / seconds
            if pass == .look { lookRate = rate; UserDefaults.standard.set(rate, forKey: "lookRate") } else { judgeRate = rate; UserDefaults.standard.set(rate, forKey: "judgeRate") }
            Analyzer.log.notice("SCAN \(pass == .look ? "look" : "judge", privacy: .public) \(done, privacy: .public) photos \(seconds, format: .fixed(precision: 1), privacy: .public)s twins \(twins, privacy: .public)")
        }
    }

    @ObservationIgnored private var busy: Set<String> = []

    /// Adds what's new to the file.
    func flush() async {
        if skippedChanged { skippedChanged = false; Disk.save(skipped, "skipped") }
        guard !unsaved.isEmpty else { await saving?.value; return }
        let new = unsaved, log = log, before = saving
        unsaved = [:]
        savedAt = Date()
        // One after the other, because two writes at once would land on top of each other.
        let now = Task {
            await before?.value
            let isSaved = await Task.detached(priority: .utility) { (try? log.add(Array(new.values))) != nil }.value
            if !isSaved { unsaved.merge(new) { newer, _ in newer } } // the disk may be full
        }
        saving = now
        await now.value
    }

    // MARK: On demand

    /// Moves these to the front of the line.
    func prioritize(_ ids: [String]) { first = ids.reversed().filter { needs($0, .look) || needs($0, .judge) } } // taken from the end

    /// Measures exactly these photos now, for a set somebody is waiting for. Color first, then the models until time runs out.
    func prepare(_ ids: [String], seconds: Double, progress: (Int) -> Void = { _ in }) async {
        await load()
        let end = Date().addingTimeInterval(seconds)
        await each(ids.filter { needs($0, .look) }, at: 6, until: .distantFuture, progress: progress) { id, asset, old in await Analyzer.look(id, asset, old: old) }
        await each(ids.filter { needs($0, .judge) }, at: 2, until: end) { id, asset, old in await Analyzer.judge(id, asset, old) }
        await flush()
    }

    /// Labels, faces and crops for the photos of a finished set.
    func detail(_ ids: [String]) async {
        await each(ids.filter { traits[$0]?.isDetailed == false }, at: 3, until: Date().addingTimeInterval(8)) { id, asset, old in await Analyzer.detail(id, asset, old) }
        await flush()
    }

    private func each(_ ids: [String], at once: Int, until end: Date, progress: (Int) -> Void = { _ in }, work: @escaping @Sendable (String, PHAsset?, PhotoTraits?) async -> PhotoTraits?) async {
        var waiting = ids.makeIterator()
        var done = 0
        func job() -> Job? {
            guard Date() < end, !Task.isCancelled, let id = waiting.next() else { return nil }
            return Job(id: id, asset: assets[id], old: traits[id])
        }
        await withTaskGroup(of: (String, PhotoTraits?).self) { group in
            for _ in 0..<once {
                if let job = job() { group.addTask { (job.id, await work(job.id, job.asset, job.old)) } }
            }
            var batch: [(String, PhotoTraits)] = []
            while let (id, t) = await group.next() {
                if let t { batch.append((id, t)) }
                done += 1
                if batch.count >= 12 || group.isEmpty {
                    for (id, t) in batch { traits[id] = t; unsaved[id] = t }
                    batch = []
                    progress(done)
                }
                if let job = job() { group.addTask { (job.id, await work(job.id, job.asset, job.old)) } }
            }
            for (id, t) in batch { traits[id] = t; unsaved[id] = t }
        }
        count()
    }

    /// Everything a set builder needs, copied in no time. Going through it happens wherever it's used.
    struct Shelf: Sendable {
        var order: [String]
        var traits: [String: PhotoTraits]
        var facts: [String: Facts]

        /// Favorites and stars count toward how good a photo is.
        func photos(_ ids: [String]? = nil) -> [PhotoTraits] {
            (ids ?? order).compactMap { id in
                guard var t = traits[id] else { return nil }
                if let f = facts[id] { t.quality += (f.isFavorite ? 0.3 : 0) + (f.rating > 0 ? Float(f.rating - 3) * 0.2 : 0) }
                return t
            }
        }
    }
    var shelf: Shelf { Shelf(order: order, traits: traits, facts: facts) }

    // MARK: In the background

    nonisolated static let overnight = "com.dg21032.curator.scan"
    nonisolated static let finish = "com.dg21032.curator.finish"

    /// Has to run before the app finishes launching.
    nonisolated static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: overnight, using: .main) { task in
            MainActor.assumeIsolated { shared.run(task) }
        }
        if #available(iOS 26, *) {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: finish, using: .main) { task in
                MainActor.assumeIsolated { shared.run(task) }
            }
        }
    }

    /// Asks iOS for time while the phone charges. iOS decides when, and whether.
    func planOvernight() {
        let request = BGProcessingTaskRequest(identifier: Self.overnight)
        request.requiresExternalPower = true
        request.earliestBeginDate = Date().addingTimeInterval(isDone ? 12 * 3600 : 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    var canFinishInBackground: Bool {
        if #available(iOS 26, *) { return !isFinishing && isScanning && total - judged > 60 }
        return false
    }

    /// Keeps going after someone leaves the app, with iOS showing the progress. Only from a tap, as Apple requires.
    func finishInBackground() {
        guard #available(iOS 26, *) else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: Self.finish, title: "Looking at your photos", subtitle: "\(judged.formatted()) of \(total.formatted())")
        request.strategy = .fail
        do { try BGTaskScheduler.shared.submit(request); isFinishing = true } catch { isFinishing = false }
    }

    private func run(_ task: BGTask) {
        let work = Task {
            if Library.access == .authorized || Library.access == .limited {
                start()
                while scan != nil, !Task.isCancelled {
                    report(task)
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            if Task.isCancelled { await stop() } else { report(task) }
            if Task.isCancelled, UIApplication.shared.applicationState == .active { start() } // iOS wanted its time back, but the app is open
            isFinishing = false
            planOvernight()
            task.setTaskCompleted(success: !Task.isCancelled)
        }
        task.expirationHandler = { work.cancel() }
    }

    private func report(_ task: BGTask) {
        guard #available(iOS 26, *), let task = task as? BGContinuedProcessingTask else { return }
        // Both passes count, so the bar moves from the start.
        task.progress.totalUnitCount = Int64(max(total * 2, 1))
        task.progress.completedUnitCount = Int64(looked + judged)
        task.updateTitle("Looking at your photos", subtitle: "\(judged.formatted()) of \(total.formatted())")
    }

    /// A little time to save when the app closes.
    func leave() {
        planOvernight()
        let id = UIApplication.shared.beginBackgroundTask(expirationHandler: nil)
        Task {
            await flush()
            UIApplication.shared.endBackgroundTask(id)
        }
    }
}

/// Tells when photos are added, deleted or edited, at most every few seconds. Albums, people and syncing change the library all
/// the time without changing a photo, and those are left out.
private final class LibraryWatcher: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    private let changed: @MainActor () -> Void
    @MainActor private var waiting: Task<Void, Never>?
    private let lock = NSLock()
    private var images = PHAsset.fetchAssets(with: .image, options: nil)

    init(changed: @escaping @MainActor () -> Void) {
        self.changed = changed
        super.init()
        PHPhotoLibrary.shared().register(self)
    }

    func photoLibraryDidChange(_ change: PHChange) {
        lock.lock()
        let details = change.changeDetails(for: images)
        if let details { images = details.fetchResultAfterChanges }
        lock.unlock()
        guard let details, !details.hasIncrementalChanges || details.insertedIndexes?.isEmpty == false || details.removedIndexes?.isEmpty == false || details.changedIndexes?.isEmpty == false else { return }
        Task { @MainActor in
            waiting?.cancel()
            waiting = Task {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { changed() }
            }
        }
    }
}
