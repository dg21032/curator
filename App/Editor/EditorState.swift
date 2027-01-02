import CuratorCore
import Observation
import SwiftUI

/// What the editor is doing. It lives above the layouts, so opening or closing an iPhone Duo never loses a selection, a step
/// to undo or a song.
@MainActor
@Observable
final class EditorState {
    enum Tool: String, CaseIterable, Identifiable {
        case arrange, crop, style, caption, songs
        /// The photos only remind of what it's for.
        var isForPost: Bool { self == .caption || self == .songs }
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .arrange: "square.grid.2x2"
            case .crop: "crop"
            case .style: "camera.filters"
            case .caption: "text.quote"
            case .songs: "music.note"
            }
        }
    }

    /// Sets this one showed before, so trying another never brings one back.
    @ObservationIgnored var tried: [Set<String>] = []
    var isTrying = false
    var tool = Tool.arrange
    /// One photo up close, or all of them.
    var isOpen = false
    var isZoomed = false
    /// Tapping chooses photos, for doing something with several.
    var isSelecting = false
    var picks: Set<String> = []
    /// The photos that also fit are showing.
    var isAdding = false
    /// The next tap says whose look to copy.
    var isChoosingSource = false

    func open(_ id: String) {
        selected = id
        isZoomed = false
        isAdding = false
        withAnimation(.snappy(duration: 0.25)) { isOpen = true }
    }
    func close() {
        isZoomed = false
        isAdding = false
        withAnimation(.snappy(duration: 0.25)) { isOpen = false }
    }

    /// The photos a style change is for. Nil for all of them.
    func scope(_ set: PhotoSet) -> [String]? {
        if isOpen { return (selected.flatMap { set.photos.contains($0) ? $0 : nil } ?? set.photos.first).map { [$0] } }
        let some = set.photos.filter(picks.contains)
        return some.isEmpty || some.count == set.photos.count ? nil : some
    }
    func look(_ set: PhotoSet) -> Look { scope(set)?.first.map(set.style(of:)) ?? set.style }
    func apply(_ look: Look, to set: inout PhotoSet) {
        guard let some = scope(set) else { set.style = look; return }
        var looks = set.looks ?? [:]
        for id in some { looks[id] = look }
        set.looks = looks
    }

    func remove(_ ids: [String], from set: PhotoSet, _ edit: ((inout PhotoSet) -> Void) -> Void) {
        guard set.photos.count - ids.count >= SetBuilder.smallest else { say("A set needs at least \(SetBuilder.smallest) photos"); return }
        let at = ids.first.flatMap { set.photos.firstIndex(of: $0) } ?? 0, rest = set.photos.filter { !ids.contains($0) }
        withAnimation(.snappy) {
            edit { $0.photos = rest }
            if isOpen { selected = rest[min(at, rest.count - 1)] }
            picks.subtract(ids)
        }
        say(ids.count == 1 ? "Removed. Undo brings it back." : "Removed \(ids.count). Undo brings them back.")
    }
    var selected: String?
    var isComparing = false
    /// The look while a ruler is moving. It becomes the set's own when the finger leaves.
    var live: Look?
    /// Where the other photos are. Only letting go in there takes a photo out.
    var tray = CGRect.zero
    /// A line that says what just happened, for a moment.
    private(set) var note: String?
    @ObservationIgnored private var noting: Task<Void, Never>?

    func say(_ words: String) {
        note = words
        AccessibilityNotification.Announcement(words).post()
        noting?.cancel()
        noting = Task { try? await Task.sleep(for: .seconds(2.2)); if !Task.isCancelled { note = nil } }
    }
    var adjustment = Adjustment.match
    /// Ready-made looks, or one ruler. Both at once would leave no room for the photo on a closed phone.
    var showsLooks = true
    /// The next best photos for this set, a handful at a time.
    private(set) var spares: [String] = []
    private(set) var isLooking = false
    var page = 0
    let songs = SongBox()
    var ideas: [String] = []

    private(set) var undos: [PhotoSet] = []
    private(set) var redos: [PhotoSet] = []

    init() {
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: "mode") {
            if let tool = Tool(rawValue: name) { self.tool = tool }
            isOpen = name == "open"
        }
        #endif
    }

    // MARK: Dragging

    struct Drag: Equatable {
        var id: String
        var isSpare: Bool
        /// Where the finger is, and how far from the middle of the tile it took hold.
        var location: CGPoint
        var grip: CGSize
        var size: CGSize
        /// Where it would land. Nil over the spares, where a photo is taken out.
        var slot: Int?
    }
    var drag: Drag?

    /// The photos as they'd be if the finger let go now.
    func shown(_ photos: [String]) -> [String] {
        guard let drag else { return photos }
        if let slot = drag.slot { return Board.moved(photos, drag.id, to: slot) }
        return photos.filter { $0 != drag.id }
    }

    // MARK: Changes that can be undone

    /// Call before a change, once for a whole drag.
    func remember(_ set: PhotoSet) {
        guard undos.last != set else { return }
        undos.append(set)
        if undos.count > 60 { undos.removeFirst() }
        redos = []
    }

    func undo(_ current: PhotoSet) -> PhotoSet? {
        guard let last = undos.popLast() else { return nil }
        redos.append(current)
        return last
    }

    func redo(_ current: PhotoSet) -> PhotoSet? {
        guard let next = redos.popLast() else { return nil }
        undos.append(current)
        return next
    }

    func findSpares(_ set: PhotoSet, _ model: AppModel) async {
        isLooking = true
        try? await Task.sleep(for: .seconds(0.25)) // several changes in a row only need one search
        // Right after launch there's nothing to choose from yet.
        while !model.scanner.hasListed || (model.traits.isEmpty && model.scanner.isScanning) { try? await Task.sleep(for: .seconds(0.3)); if Task.isCancelled { return } }
        guard !Task.isCancelled else { return }
        let found = await model.alternatives(for: "", in: set, limit: 30).map(\.id)
        guard !Task.isCancelled else { return }
        // The ones already on screen stay where they are.
        let known = Set(spares), still = Set(found)
        spares = spares.filter(still.contains) + found.filter { !known.contains($0) }
        isLooking = false
    }

    enum Adjustment: String, CaseIterable, Identifiable {
        case match, warmth, contrast, fade, color
        var id: String { rawValue }
        var title: String { self == .match ? "Copy look" : rawValue.capitalized }
        /// What moving it does, in a line.
        var detail: String {
            switch self {
            case .match: "Gives photos the light and color of one you choose."
            case .warmth: "Left is cooler, right is warmer."
            case .contrast: "Left is softer, right is punchier."
            case .fade: "Lifts the blacks, like a print that saw some sun."
            case .color: "All the way left is black and white."
            }
        }
        var range: ClosedRange<Float> { self == .match || self == .fade ? 0...1 : -1...1 }
        var path: WritableKeyPath<Look, Float> {
            switch self {
            case .match: \.match
            case .warmth: \.warmth
            case .contrast: \.contrast
            case .fade: \.fade
            case .color: \.color
            }
        }
    }
}
