import CuratorCore
import SwiftUI

typealias Edit = ((inout PhotoSet) -> Void) -> Void

/// A row of choices, one of them on.
struct Choices<Value: Hashable>: View {
    let all: [(value: Value, title: String)]
    let current: Value?
    /// A mark on the ones that have been changed.
    var marked: Set<Value> = []
    let pick: (Value) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(all, id: \.value) { one in
                let isOn = one.value == current
                Button { pick(one.value) } label: {
                    Text(one.title).marking(isOn ? .black : Kit.bone).lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(isOn ? Kit.bone : .clear)
                        .overlay(alignment: .topTrailing) { if marked.contains(one.value), !isOn { Rectangle().fill(Kit.signal).frame(width: 5, height: 5).padding(5) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                if one.value != all.last?.value { Rectangle().fill(Kit.line).frame(width: 1, height: 44) }
            }
        }
        .overlay { Rectangle().strokeBorder(Kit.line) }
    }
}

struct CropPanel: View {
    let set: PhotoSet
    let current: String?
    let edit: Edit

    private var isMoved: Bool { current.map { set.frames?[$0] != nil } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(set.format == .original ? "Every photo keeps its own shape." : "This photo: drag to move, pinch to zoom.").hint()
                Spacer()
                Button { edit { set in if let current { set.frames?[current] = nil } } } label: { Text("Reset").marking(isMoved ? Kit.bone : Kit.steel).frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(.rect) }.disabled(!isMoved)
            }
            Text("Shape of all photos").marking()
            Choices(all: Format.allCases.map { ($0, $0.title) }, current: set.format) { new in if new != set.format { edit { $0.format = new } } }
        }
    }
}

struct StylePanel: View {
    @Environment(AppModel.self) private var model
    @Environment(ProStore.self) private var pro
    let set: PhotoSet
    let state: EditorState
    let edit: Edit
    /// All the rulers at once when there's room.
    let showsAll: Bool

    private var leader: String { String(format: "%02d", (set.leader.flatMap { set.photos.firstIndex(of: $0) } ?? 0) + 1) }
    private var isLeading: Bool { (state.selected.flatMap { set.photos.contains($0) ? $0 : nil } ?? set.photos.first) == set.leader }

    /// Choosing a look keeps whatever is copied from another photo.
    private func isLike(_ look: Look) -> Bool {
        var own = set.style
        own.match = 0
        return own == look
    }

    private func value(_ one: EditorState.Adjustment) -> Binding<Float> {
        Binding(get: { set.style[keyPath: one.path] }, set: { new in
            var look = state.live ?? set.style
            look[keyPath: one.path] = new
            state.isComparing = false // or nothing would seem to happen
            state.live = look
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Look.starts, id: \.name) { start in
                        let isOn = isLike(start.look)
                        Button { state.isComparing = false; state.live = nil; edit { set in var look = start.look; look.match = set.style.match; set.style = look } } label: {
                            Text(start.name).marking(isOn ? .black : Kit.bone).padding(.horizontal, 12).frame(minHeight: 44).background(isOn ? Kit.bone : Kit.raised).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                        .accessibilityIdentifier("look-\(start.name)")
                    }
                }
            }
            .scrollIndicators(.hidden)
            if showsAll {
                ForEach(EditorState.Adjustment.allCases) { ruler($0) }
            } else {
                Choices(all: EditorState.Adjustment.allCases.map { ($0, $0.title) }, current: state.adjustment, marked: Set(EditorState.Adjustment.allCases.filter { set.style[keyPath: $0.path] != 0 })) { state.adjustment = $0 }
                ruler(state.adjustment)
            }
            if set.style.match > 0, !pro.isPro {
                Button { model.paywall = .matchEdit } label: { Text("Copying a look is a preview here. Saving it is part of Pro.").font(Kit.text(13, .footnote)).underline().foregroundStyle(Kit.steel) }
            }
        }
    }

    private func ruler(_ one: EditorState.Adjustment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
        Ruler(name: one == .match ? "Copy photo \(leader)" : one.title, id: one.rawValue, value: value(one), range: one.range) {
            guard let look = state.live else { return }
            state.live = nil
            edit {
                $0.style = look
                if look.match > 0, $0.lead == nil { $0.lead = $0.leader } // so a new order doesn't change whose look it is
            }
        }
        Text(one == .match && !state.showsAll && isLeading ? "This is the photo being copied, so it doesn't change." : one.detail).hint()
        }
    }
}

// MARK: Sound

struct SoundPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(ProStore.self) private var pro
    @Environment(\.openURL) private var openURL
    let set: PhotoSet
    let state: EditorState
    @State private var isWriting = false
    @State private var caption = ""

    private var box: SongBox { state.songs }
    private var mood: Mood { Mood(photos: model.photos(set)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            songs
            captions
        }
        .padding(16)
        .task(id: box.roll) { await box.load(mood, first: Int(set.id.uuid.0 % 7)) }
    }

    private var songs: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("Songs", mood.title, box.songs == nil ? nil : "More songs") { box.roll += 1 }
            Hairline()
            if let songs = box.songs, songs.isEmpty {
                Text("Songs need an internet connection.").font(Kit.text(15, .subheadline)).foregroundStyle(Kit.steel)
                Button("Try again") { box.roll += 1 }.buttonStyle(KitButton())
            } else if let songs = box.songs {
                ForEach(songs.prefix(9)) { row($0) }
                Text("Previews courtesy of iTunes. The arrow opens a song in Apple Music. To use one, add it in the app you post with. Business accounts can often use fewer songs.").font(Kit.text(13, .footnote)).foregroundStyle(Kit.steel)
            } else {
                ProgressView().tint(Kit.bone).frame(maxWidth: .infinity, minHeight: 120)
            }
        }
    }

    private func heading(_ title: String, _ detail: String?, _ action: String?, run: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(Kit.text(22, .title2)).foregroundStyle(Kit.bone).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).marking() }
            Spacer()
            if let action { Button(action: run) { Text(action).marking(Kit.bone).frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(.rect) } }
        }
    }

    private func row(_ song: Song) -> some View {
        let isOn = box.playing == song.id
        return HStack(spacing: 12) {
            Button { box.toggle(song) } label: {
                HStack(spacing: 12) {
                    AsyncImage(url: song.artworkUrl100) { $0.resizable() } placeholder: { Kit.raised }
                        .frame(width: 48, height: 48)
                        .overlay { Color.black.opacity(0.35) }
                        .overlay { Image(systemName: isOn ? "pause.fill" : "play.fill").foregroundStyle(isOn ? Kit.signal : .white) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.trackName).font(Kit.text(15, .subheadline, medium: true)).foregroundStyle(isOn ? Kit.signal : Kit.bone)
                        Text(song.artistName).font(Kit.text(14, .subheadline)).foregroundStyle(Kit.steel)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOn ? "Stop \(song.trackName)" : "Play a preview of \(song.trackName) by \(song.artistName)")
            if let link = song.trackViewUrl { Button { openURL(link) } label: { Image(systemName: "arrow.up.right").foregroundStyle(Kit.bone).frame(width: 44, height: 44).contentShape(.rect) }.accessibilityLabel("Listen on Apple Music") }
        }
    }

    private var captions: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("Caption", nil, state.ideas.isEmpty ? nil : "Other ideas") { write() }
            Hairline()
            TextField("Write a caption", text: $caption, axis: .vertical)
                .font(Kit.text(16)).foregroundStyle(Kit.bone).lineLimit(2...6).padding(12)
                .overlay { Rectangle().strokeBorder(Kit.line) }
                .onAppear { caption = set.caption ?? "" }
                .onChange(of: caption) { _, new in model.change(set.id) { $0.caption = new.isEmpty ? nil : new } }
                .accessibilityIdentifier("caption")
            ForEach(state.ideas, id: \.self) { idea in
                Button { caption = idea } label: {
                    HStack {
                        Text(idea).font(Kit.text(16)).multilineTextAlignment(.leading)
                        Spacer()
                        Text(caption == idea ? "Chosen" : "Use").marking(caption == idea ? Kit.signal : Kit.steel)
                    }
                    .foregroundStyle(Kit.bone).frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            if Captions.isAvailable, state.ideas.isEmpty { Button(isWriting ? "Writing" : "Suggest some") { write() }.buttonStyle(KitButton()).disabled(isWriting) }
        }
    }

    private func write() {
        guard pro.isPro else { model.paywall = .captions; return }
        isWriting = true
        Task {
            state.ideas = await Captions.ideas(for: model.photos(set), title: set.title, place: model.place(of: set.photos), wish: set.wish)
            isWriting = false
            if state.ideas.isEmpty { model.problem = "No captions came back. Try again in a moment." }
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let files: [URL]
    /// Only when they really went somewhere.
    var shared: () -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: files, applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, isDone, _, _ in if isDone { shared() } }
        return sheet
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
