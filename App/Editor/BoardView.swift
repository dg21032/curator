import CuratorCore
import PhotosUI
import SwiftUI

/// Every photo in the set at once. Touch one and move it: nothing to hold first, and the rest make room as it goes. It all
/// fits without scrolling, so a drag is never mistaken for a scroll.
struct BoardView: View {
    @Environment(AppModel.self) private var model
    let set: PhotoSet
    let state: EditorState
    let edit: ((inout PhotoSet) -> Void) -> Void
    /// Where the board is, so the spares can tell where a photo is dropped.
    @Binding var frame: CGRect
    /// Only for looking, while styling.
    var isFixed = false
    @GestureState private var isTouching = false
    /// While a finger slides over photos to choose them: whether it adds or takes away.
    @State private var sliding: Bool?
    private let gap: CGFloat = 6

    var body: some View {
        GeometryReader { space in
            let order = state.shown(set.photos)
            // While a spare is over the board there's one more to fit.
            let fit = Board.fit(max(order.count, 1), width: space.size.width, height: space.size.height, aspect: set.format.aspect ?? 0.8, gap: gap)
            let rows = CGFloat((order.count + fit.columns - 1) / fit.columns), wide = CGFloat(fit.width), tall = CGFloat(fit.height)
            let left = (space.size.width - wide * CGFloat(fit.columns) - gap * CGFloat(fit.columns - 1)) / 2
            let top = max(0, (space.size.height - tall * rows - gap * (rows - 1)) / 2)
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(set.photos, id: \.self) { id in
                    let slot = order.firstIndex(of: id)
                    let isHeld = state.drag?.id == id
                    tile(id, number: (slot ?? 0) + 1)
                        .frame(width: wide, height: tall)
                        .opacity(isHeld ? 0.001 : 1) // the one under the finger is drawn above everything
                        .offset(x: left + CGFloat((slot ?? 0) % fit.columns) * (wide + gap), y: top + CGFloat((slot ?? 0) / fit.columns) * (tall + gap))
                        .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("editor")).updating($isTouching) { _, on, _ in on = true }.onChanged { drag in
                            if state.isSelecting {
                                let at = Board.slot(x: drag.location.x - frame.minX - left, y: drag.location.y - frame.minY - top, count: set.photos.count, columns: fit.columns, width: fit.width, height: fit.height, gap: gap)
                                if sliding == nil { sliding = !state.picks.contains(id); choose(id) }
                                if set.photos.indices.contains(at) { choose(set.photos[at]) }
                                return
                            }
                            if state.drag == nil {
                                let origin = CGPoint(x: frame.minX + left + CGFloat((slot ?? 0) % fit.columns) * (wide + gap) + wide / 2, y: frame.minY + top + CGFloat((slot ?? 0) / fit.columns) * (tall + gap) + tall / 2)
                                state.drag = .init(id: id, isSpare: false, location: drag.location, grip: CGSize(width: origin.x - drag.startLocation.x, height: origin.y - drag.startLocation.y), size: CGSize(width: wide, height: tall), slot: slot)
                                state.selected = id
                            }
                            guard state.drag?.id == id else { return }
                            state.drag?.location = drag.location
                            let now = target(drag.location, left: left, top: top, fit: fit)
                            if now != state.drag?.slot { withAnimation(.snappy(duration: 0.22)) { state.drag?.slot = now } }
                        }.onEnded { _ in sliding = nil; drop() }, including: isFixed ? .none : .all)
                        .onTapGesture { tap(id) }
                        .accessibilityAction(named: "Move earlier") { move(id, by: -1) }
                        .accessibilityAction(named: "Move later") { move(id, by: 1) }
                        .accessibilityAction(named: "Take out") { takeOut(id) }
                }
                if state.drag?.isSpare == true, let slot = state.drag?.slot {
                    Rectangle().strokeBorder(Kit.signal, style: StrokeStyle(lineWidth: 2, dash: [6, 4])).frame(width: wide, height: tall)
                        .offset(x: left + CGFloat(slot % fit.columns) * (wide + gap), y: top + CGFloat(slot / fit.columns) * (tall + gap))
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("editor")) } action: { frame = $0 }
        }
        // A call or a fold can take the finger's place without the drag ever ending.
        .onChange(of: isTouching) { _, on in if !on { Task { @MainActor in try? await Task.sleep(for: .seconds(0.1)); if !isTouching, state.drag?.isSpare == false { state.drag = nil } } } }
        .sensoryFeedback(.selection, trigger: state.drag?.slot)
        .sensoryFeedback(.impact(weight: .light), trigger: state.drag == nil)
    }

    private func choose(_ id: String) { if sliding == true { state.picks.insert(id) } else { state.picks.remove(id) } }

    private func tap(_ id: String) {
        if state.isSelecting {
            if state.picks.contains(id) { state.picks.remove(id) } else { state.picks.insert(id) }
        } else if state.isChoosingSource {
            state.isChoosingSource = false
            edit { $0.lead = id }
            state.say("Copying photo \((set.photos.firstIndex(of: id) ?? 0) + 1)")
        } else if !state.tool.isForPost {
            state.open(id)
        }
    }

    /// Photos a style change leaves alone.
    private func isAside(_ id: String) -> Bool { self.state.tool == .style && !self.state.isChoosingSource && !(self.state.scope(self.set)?.contains(id) ?? true) }

    private var isMarking: Bool { self.state.tool == .style && self.set.copiesLook }

    private func tile(_ id: String, number: Int) -> some View {
        Photo(id: id, format: set.format, side: 420, styling: state.isComparing ? nil : model.styling(for: id, in: set), framing: model.framing(for: id, in: set))
            .overlay(alignment: .topLeading) {
                Text(String(format: "%02d", number)).readout(.white).padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.7))
            }
            .overlay(alignment: .bottom) {
                if isFixed, set.leader == id, isMarking { Text("Copied").marking(.black).lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 3).frame(maxWidth: .infinity, minHeight: 18).background(Kit.signal) }
            }
            .overlay(alignment: .topTrailing) {
                if state.isSelecting {
                    Image(systemName: state.picks.contains(id) ? "checkmark.circle.fill" : "circle").font(.system(size: 24)).symbolRenderingMode(.palette)
                        .foregroundStyle(state.picks.contains(id) ? .black : .white, state.picks.contains(id) ? Kit.signal : .black.opacity(0.3)).shadow(color: .black.opacity(0.5), radius: 2).padding(6)
                } else if set.looks?[id] != nil, isFixed {
                    Image(systemName: "camera.filters").font(.system(size: 12)).foregroundStyle(.white).padding(5).background(.black.opacity(0.7))
                }
            }
            .opacity(isAside(id) ? 0.35 : 1)
            .overlay { Rectangle().strokeBorder(Kit.signal, lineWidth: state.isSelecting ? (state.picks.contains(id) ? 3 : 0) : isMarking && set.leader == id ? 2 : 0) }
            .contentShape(.rect)
            .accessibilityLabel("Photo \(number) of \(set.photos.count)")
            .accessibilityValue(isMarking && set.leader == id ? "Its look is copied" : "")
            .accessibilityHint(state.isSelecting ? "Chooses it" : state.isChoosingSource ? "Copies its look" : state.tool.isForPost ? "" : "Opens it")
            .accessibilityAddTraits(state.isSelecting && state.picks.contains(id) ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("tile-" + id.prefix(8))
    }

    private func target(_ at: CGPoint, left: CGFloat, top: CGFloat, fit: (columns: Int, width: Double, height: Double)) -> Int? {
        // Only letting go below the board takes it out. Anywhere else, it goes to the nearest place.
        if state.tray.contains(at) { return nil }
        return Board.slot(x: at.x - frame.minX - left, y: at.y - frame.minY - top, count: set.photos.count, columns: fit.columns, width: fit.width, height: fit.height, gap: gap)
    }

    private func drop() {
        guard state.drag != nil else { return }
        withAnimation(.snappy(duration: 0.25)) {
            let order = state.shown(set.photos)
            state.drag = nil
            if order != set.photos, order.count >= SetBuilder.smallest { edit { $0.photos = order } }
        }
    }

    private func move(_ id: String, by step: Int) {
        guard let i = set.photos.firstIndex(of: id), set.photos.indices.contains(i + step) else { return }
        withAnimation(.snappy) { edit { $0.photos = Board.moved($0.photos, id, to: i + step) } }
    }

    private func takeOut(_ id: String) {
        guard set.photos.count > SetBuilder.smallest else { return }
        withAnimation(.snappy) { edit { $0.photos.removeAll { $0 == id } } }
    }
}

/// The next best photos. Drag one onto the board to add it, or tap it to trade places with the selected photo. Photos dropped
/// here leave the set.
struct SparesView: View {
    @Environment(AppModel.self) private var model
    @GestureState private var isTouching = false
    @State private var picked: [PhotosPickerItem] = []
    let set: PhotoSet
    let state: EditorState
    let edit: ((inout PhotoSet) -> Void) -> Void
    let board: CGRect
    /// How many fit in a row, and how many rows.
    var columns = 5
    var rows = 1
    /// Nil when they're always there.
    var close: (() -> Void)?

    private var isLeaving: Bool { state.drag.map { !$0.isSpare && $0.slot == nil } ?? false }
    private var canLeave: Bool { self.set.photos.count > SetBuilder.smallest }
    private var size: Int { columns * rows }
    private var free: [String] { state.spares.filter { !set.photos.contains($0) } }
    private var shown: [String] {
        guard !free.isEmpty else { return [] }
        let pages = (free.count + size - 1) / size, page = state.page % pages
        return Array(free[(page * size)..<min(free.count, (page + 1) * size)])
    }
    private var hint: String {
        if isLeaving { return canLeave ? "Let go to take it out" : "A set needs \(SetBuilder.smallest) photos" }
        if free.isEmpty { return state.isLooking ? "Looking for more" : "No others match closely enough" }
        if state.isOpen { return "Tap one to trade places" }
        return set.photos.count < 20 ? "Tap or drag to add" : "20 is the most. Open a photo to swap it"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Also fits").font(Kit.text(15, .subheadline, medium: true)).foregroundStyle(Kit.bone)
                Text(hint).hint(isLeaving ? Kit.alert : Kit.steel).lineLimit(1).minimumScaleFactor(0.8).accessibilityIdentifier("hint")
                Spacer(minLength: 4)
                if free.count > size { Button { withAnimation(.snappy) { state.page += 1 } } label: { Text("More").link() } }
                PhotosPicker(selection: $picked, maxSelectionCount: state.isOpen ? 1 : max(1, 20 - set.photos.count), selectionBehavior: .ordered, matching: .images, photoLibrary: .shared()) {
                    Image(systemName: "plus").foregroundStyle(Kit.bone).frame(width: 44, height: 44).contentShape(.rect)
                }
                .disabled(set.photos.count >= 20 && !state.isOpen)
                .accessibilityLabel(state.isOpen ? "Swap with one from Photos" : "Add from Photos")
                if let close { Button(action: close) { Text("Done").link() }.accessibilityIdentifier("closeTray") }
            }
            .frame(minHeight: 44)
            .onChange(of: picked) { _, new in add(new.compactMap(\.itemIdentifier)) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
                ForEach(shown, id: \.self) { id in
                    Color.clear.aspectRatio(0.8, contentMode: .fit)
                        .overlay { Photo(id: id, format: .portrait, side: 260) }
                        .clipped()
                        .opacity(state.drag?.id == id ? 0.25 : 1)
                        .contentShape(.rect)
                        .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("editor")).updating($isTouching) { _, on, _ in on = true }.onChanged { drag in
                            guard set.photos.count < 20 else { return }
                            if state.drag == nil { state.drag = .init(id: id, isSpare: true, location: drag.location, grip: .zero, size: CGSize(width: 84, height: 105), slot: nil) }
                            guard state.drag?.id == id else { return }
                            state.drag?.location = drag.location
                            let now = slot(drag.location)
                            if now != state.drag?.slot { withAnimation(.snappy(duration: 0.22)) { state.drag?.slot = now } }
                        }.onEnded { _ in drop() })
                        .onTapGesture { swap(id) }
                        .accessibilityLabel("Another photo that fits")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("spare")
                }
            }
            .frame(minHeight: free.isEmpty && !state.isLooking ? 0 : 60, alignment: .top)
        }
        .onChange(of: isTouching) { _, on in if !on { Task { @MainActor in try? await Task.sleep(for: .seconds(0.1)); if !isTouching, state.drag?.isSpare == true { state.drag = nil } } } }
        .overlay { if isLeaving { Rectangle().strokeBorder(Kit.alert.opacity(canLeave ? 1 : 0.4), lineWidth: 1).padding(-8) } }
    }

    private func slot(_ at: CGPoint) -> Int? {
        guard board.contains(at) else { return nil }
        let count = set.photos.count + 1, fit = Board.fit(count, width: board.width, height: board.height, aspect: set.format.aspect ?? 0.8, gap: 6)
        let rows = CGFloat((count + fit.columns - 1) / fit.columns)
        let left = (board.width - fit.width * CGFloat(fit.columns) - 6 * CGFloat(fit.columns - 1)) / 2, top = max(0, (board.height - fit.height * rows - 6 * (rows - 1)) / 2)
        return Board.slot(x: at.x - board.minX - left, y: at.y - board.minY - top, count: count, columns: fit.columns, width: fit.width, height: fit.height, gap: 6)
    }

    private func drop() {
        guard let drag = state.drag else { return }
        withAnimation(.snappy(duration: 0.25)) {
            state.drag = nil
            if let slot = drag.slot {
                edit { $0.photos = Board.moved($0.photos, drag.id, to: slot) }
                state.selected = drag.id
            }
        }
    }

    /// Photos chosen by hand, whether or not they match.
    private func add(_ ids: [String]) {
        picked = []
        let new = ids.filter { Library.asset($0) != nil && !set.photos.contains($0) }
        if new.count < ids.count { state.say(new.isEmpty ? "Already in the set, or not shared with Curator" : "Some weren't added") }
        guard !new.isEmpty else { return }
        let target = state.isOpen ? state.selected : nil
        Task {
            state.say("Reading \(new.count == 1 ? "the photo" : "the photos")")
            await model.scanner.prepare(new, seconds: 5)
            if let target { if state.isOpen, state.selected == target { swap(new[0]) }; return }
            withAnimation(.snappy) { edit { set in set.photos = Array((set.photos + new.filter { !set.photos.contains($0) }).prefix(20)) } }
        }
    }

    private func swap(_ id: String) {
        withAnimation(.snappy) {
            if state.isOpen, let selected = state.selected, set.photos.contains(selected) {
                edit { set in
                    set.looks?[selected] = nil
                    if let i = set.photos.firstIndex(of: selected) { set.photos[i] = id }
                    if set.lead == selected { set.lead = id }
                }
            } else if set.photos.count < 20 {
                edit { $0.photos.append(id) }
            }
            state.selected = id
        }
        if state.isOpen {
            state.isAdding = false // back to the big photo, to see how it looks
            state.say("Swapped. Undo brings it back.")
        }
    }
}

/// The photo under the finger.
struct Held: View {
    @Environment(AppModel.self) private var model
    let drag: EditorState.Drag
    let set: PhotoSet

    var body: some View {
        Photo(id: drag.id, format: set.format, side: 420, styling: model.styling(for: drag.id, in: set), framing: model.framing(for: drag.id, in: set))
            .frame(width: drag.size.width, height: drag.size.height)
            .overlay { Rectangle().strokeBorder(drag.slot == nil && !drag.isSpare ? Kit.alert : Kit.signal, lineWidth: 2) }
            .scaleEffect(1.07)
            .position(x: drag.location.x + drag.grip.width, y: drag.location.y + drag.grip.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
