import CuratorCore
import SwiftUI

/// A button with a picture and a word, big enough to hit without looking.
struct ActionButton: View {
    let title: String
    let symbol: String
    var color = Kit.bone
    let run: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: run) { ActionLabel(title: title, symbol: symbol, color: color) }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1 : 0.35)
            .accessibilityLabel(title)
            .accessibilityIdentifier("action-\(title)")
    }
}

struct ActionLabel: View {
    let title: String
    let symbol: String
    var color = Kit.bone

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 20)).frame(height: 24)
            Text(title).font(Kit.text(12, .caption)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(color)
        .frame(maxWidth: .infinity, minHeight: 60)
        .contentShape(.rect)
    }
}

/// What can be done with the photo that's open.
struct PhotoActions: View {
    @Environment(AppModel.self) private var model
    let set: PhotoSet
    let state: EditorState
    let edit: Edit
    let id: String
    /// The photos to swap in are already showing.
    var isBesideSpares = false
    let around: ([String]) -> Void

    private var at: Int { self.set.photos.firstIndex(of: id) ?? 0 }

    var body: some View {
        HStack(spacing: 0) {
            ActionButton(title: "Earlier", symbol: "arrow.left") { move(at - 1) }.disabled(at == 0)
            ActionButton(title: "Later", symbol: "arrow.right") { move(at + 1) }.disabled(at >= set.photos.count - 1)
            ActionButton(title: "Swap", symbol: "arrow.triangle.2.circlepath") { if isBesideSpares { state.say("Tap one of the photos below") } else { withAnimation(.snappy) { state.isAdding = true } } }
            ActionButton(title: "Remove", symbol: "trash", color: Kit.alert) { state.remove([id], from: set, edit) }
            Menu {
                Button("Make it the first", systemImage: "1.square") { move(0) }.disabled(at == 0)
                Button("Crop", systemImage: "crop") { state.tool = .crop }
                Button("Style only this one", systemImage: "camera.filters") { state.tool = .style }
                Button("Make a set around it", systemImage: "square.stack") { around([id]) }
                Button("Never suggest it", systemImage: "hand.raised", role: .destructive) {
                    model.neverSuggest(id)
                    if set.photos.count > SetBuilder.smallest { state.remove([id], from: set, edit) } else { state.say("Won't be suggested again. Swap it to take it out.") }
                }
            } label: { ActionLabel(title: "More", symbol: "ellipsis") }
            .accessibilityLabel("More for this photo")
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func move(_ to: Int) {
        withAnimation(.snappy) { edit { $0.photos = Board.moved($0.photos, id, to: to) } }
        state.say("Now photo \(to + 1) of \(set.photos.count)")
    }
}

/// What can be done with several at once.
struct SelectActions: View {
    let set: PhotoSet
    let state: EditorState
    let edit: Edit
    let around: ([String]) -> Void

    private var chosen: [String] { self.set.photos.filter(state.picks.contains) }

    var body: some View {
        HStack(spacing: 0) {
            ActionButton(title: "To start", symbol: "arrow.left.to.line") { gather(atStart: true) }
            ActionButton(title: "To end", symbol: "arrow.right.to.line") { gather(atStart: false) }
            ActionButton(title: "Style", symbol: "camera.filters") { state.isSelecting = false; state.tool = .style }
            ActionButton(title: "New set", symbol: "square.stack") { around(Array(chosen.prefix(6))) }
            ActionButton(title: "Remove", symbol: "trash", color: Kit.alert) { state.remove(chosen, from: set, edit) }
        }
        .disabled(chosen.isEmpty)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func gather(atStart: Bool) {
        let some = chosen
        withAnimation(.snappy) { edit { set in
            let rest = set.photos.filter { !some.contains($0) }
            set.photos = atStart ? some + rest : rest + some
        } }
    }
}

/// Photos at full width, one swipe apart.
struct Pager: View {
    let set: PhotoSet
    let state: EditorState
    let edit: Edit

    // A page view opens on the chosen photo every time. A scroll view with the same binding started at the first one.
    var body: some View {
        TabView(selection: Binding(get: { state.selected ?? set.photos.first ?? "" }, set: { if set.photos.contains($0) { state.selected = $0 } })) {
            ForEach(set.photos, id: \.self) { id in
                Stage(set: set, id: id, state: state, edit: edit).padding(.horizontal, 8).tag(id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
    }
}
