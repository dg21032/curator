import CuratorCore
import Observation
import UIKit
import Vision
#if canImport(MediaIntelligence)
import MediaIntelligence
#endif

struct Person: Identifiable, Hashable {
    var id: String
    var name: String?
    var photos: [String]
    /// The face to show: its photo, and where it is, counted from the bottom left.
    var cover: String
    var bounds: CGRect
    var faces: Set<String>
}

/// Groups photos by who is in them, on the phone, with iOS 27's face grouping. Off until someone turns it on. Apple doesn't
/// share the People album or its names, so names are given again here.
@MainActor
@Observable
final class People {
    static let shared = People()

    private(set) var isOn = UserDefaults.standard.bool(forKey: "people")
    private(set) var people: [Person] = []
    private(set) var done = 0
    private(set) var total = 0
    private(set) var isWorking = false
    private(set) var didFail = false

    /// Group numbers can change when photos are added, so a name belongs to the faces that had it.
    private struct Name: Codable { var name: String; var faces: Set<String> }
    private struct Record: Codable { var seen: Set<String> = []; var names: [Name] = [] }
    @ObservationIgnored private var record = Disk.load(Record.self, "people") ?? Record()

    static var isSupported: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        if #available(iOS 27, *) { return true }
        return false
        #endif
    }

    nonisolated private static var folder: URL { URL.applicationSupportDirectory.appendingPathComponent("Faces", isDirectory: true) }

    func turnOn() {
        isOn = true
        didFail = false
        UserDefaults.standard.set(true, forKey: "people")
        Scanner.shared.start()
    }

    /// Deletes every face, group and name.
    func turnOff() async {
        isOn = false
        UserDefaults.standard.set(false, forKey: "people")
        await Scanner.shared.stop()
        #if canImport(MediaIntelligence) && !targetEnvironment(simulator)
        if #available(iOS 27, *) { try? await FaceGroupAnalyzer.purge(workingDirectory: Self.folder) }
        #endif
        try? FileManager.default.removeItem(at: Self.folder)
        record = Record()
        Disk.save(record, "people")
        people = []
        done = 0
        Scanner.shared.start()
    }

    func rename(_ person: Person, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        record.names.removeAll { !$0.faces.isDisjoint(with: person.faces) }
        if !name.isEmpty { record.names.append(Name(name: name, faces: person.faces)) }
        Disk.save(record, "people")
        if let i = people.firstIndex(where: { $0.id == person.id }) { people[i].name = name.isEmpty ? nil : name }
    }

    /// Looks for faces in photos it hasn't seen, newest first, then groups them. Called at the end of every scan.
    func find(in order: [String]) async {
        guard isOn, Self.isSupported else { return }
        #if canImport(MediaIntelligence) && !targetEnvironment(simulator)
        guard #available(iOS 27, *) else { return }
        isWorking = true
        defer { isWorking = false; Disk.save(record, "people"); Disk.staysHere("people") }
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            Disk.staysHere(Self.folder)
            let analyzer = try FaceGroupAnalyzer(workingDirectory: Self.folder)
            let here = Set(order), gone = record.seen.subtracting(here)
            if !gone.isEmpty {
                try await Self.remove(Array(gone), from: analyzer)
                record.seen.subtract(gone)
            }
            if people.isEmpty, !record.seen.isEmpty { show(try await Self.groups(analyzer)) }
            let new = order.filter { !record.seen.contains($0) }
            total = order.count
            done = order.count - new.count
            for start in stride(from: 0, to: new.count, by: 8) {
                if Task.isCancelled { return }
                let part = Array(new[start..<min(start + 8, new.count)])
                let added = await Self.add(part, to: analyzer)
                record.seen.formUnion(added)
                done += added.count
                if Task.isCancelled { return }
                // Shows people early, then less and less often, because grouping gets slower as the library grows.
                let batch = start / 8 + 1
                if batch.nonzeroBitCount == 1, batch >= 8 { show(try await Self.groups(analyzer)); Disk.save(record, "people") }
            }
            if !new.isEmpty || !gone.isEmpty || people.isEmpty { show(try await Self.groups(analyzer)) }
        } catch {
            didFail = people.isEmpty
            Analyzer.log.error("FAILED people: \(error.localizedDescription, privacy: .public)")
        }
        #endif
    }

    private func show(_ found: [Person]) {
        people = found.map { person in
            var p = person
            if let i = record.names.indices.max(by: { record.names[$0].faces.intersection(p.faces).count < record.names[$1].faces.intersection(p.faces).count }),
               !record.names[i].faces.isDisjoint(with: p.faces) {
                p.name = record.names[i].name
                record.names[i].faces.formUnion(p.faces)
            }
            return p
        }
    }

    #if canImport(MediaIntelligence) && !targetEnvironment(simulator)
    @available(iOS 27, *)
    nonisolated private static func remove(_ ids: [String], from analyzer: FaceGroupAnalyzer) async throws {
        try await Task.detached { try await analyzer.deleteAssets(ids.map { MediaIntelligenceImageAsset.ID($0) }) }.value
    }

    /// The analyzer reads files, so each photo with a face is written out small, added and deleted again. They go in one at
    /// a time, because a single bad file makes it drop everything it was given with it.
    @available(iOS 27, *)
    nonisolated private static func add(_ ids: [String], to analyzer: FaceGroupAnalyzer) async -> [String] {
        let work = Task.detached(priority: .utility) { () -> [String] in
            var added: [String] = []
            for id in ids {
                if Task.isCancelled { break }
                added.append(id)
                guard let asset = Library.asset(id), let small = await Library.thumbnail(asset, side: 360), await Analyzer.hasFace(small),
                      let image = await Library.thumbnail(asset, side: 1200), let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.85) else { continue }
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
                defer { try? FileManager.default.removeItem(at: file) }
                do {
                    try data.write(to: file)
                    for try await _ in try await analyzer.insertOrUpdateAssets([MediaIntelligenceImageAsset(id: .init(id), kind: .url(file))]) {}
                } catch { Analyzer.log.error("FAILED face: \(error.localizedDescription, privacy: .public)") }
            }
            return added
        }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }

    /// Everyone in at least 3 photos, most photos first.
    @available(iOS 27, *)
    nonisolated private static func groups(_ analyzer: FaceGroupAnalyzer) async throws -> [Person] {
        try await Task.detached(priority: .utility) {
            if await analyzer.state != .ready { try await analyzer.update() }
            var found: [Person] = []
            for try await (entity, faces) in analyzer.allFacesByEntityID {
                var seen = Set<String>()
                let photos = faces.map(\.assetID.rawValue).filter { seen.insert($0).inserted }
                guard photos.count >= 3, let best = faces.max(by: { $0.bounds.width < $1.bounds.width }) else { continue }
                found.append(Person(id: entity.rawValue, name: nil, photos: photos, cover: best.assetID.rawValue, bounds: best.bounds, faces: Set(faces.map(\.id.rawValue))))
            }
            return found.sorted { ($0.photos.count, $1.id) > ($1.photos.count, $0.id) }
        }.value
    }
    #endif
}
