import CuratorCore
import Observation
import SwiftUI

/// What the editor is doing. It lives above the layouts, so opening or closing an iPhone Duo never loses a selection, a step
/// to undo or a song.
@MainActor
@Observable
final class EditorState {
    enum Tool: String, CaseIterable, Identifiable {
        case arrange, crop, style, sound
        var id: String { rawValue }
    }

    var tool = Tool.arrange
    /// While styling: the whole set, or one photo up close.
    var showsAll = true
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
        if let name = UserDefaults.standard.string(forKey: "mode"), let tool = Tool(rawValue: name) { self.tool = tool }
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
            case .match: "Gives the other photos the light and color of the marked one. Tap a photo to copy that one."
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
