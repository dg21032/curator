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
    @Environment(AppModel.self) private var model
    let set: PhotoSet
    let current: String?
    let edit: Edit

    private var isMoved: Bool { current.map { set.frames?[$0] != nil } ?? false }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(set.format == .original ? "Every photo keeps its own shape." : "Drag to move, pinch to zoom.").hint()
                Spacer()
                if set.format != .original {
                    Button { zoom(0.8) } label: { Image(systemName: "minus.magnifyingglass").foregroundStyle(Kit.bone).frame(width: 44, height: 44).contentShape(.rect) }.accessibilityLabel("Zoom out")
                    Button { zoom(1.25) } label: { Image(systemName: "plus.magnifyingglass").foregroundStyle(Kit.bone).frame(width: 44, height: 44).contentShape(.rect) }.accessibilityLabel("Zoom in")
                }
                Button { edit { set in if let current { set.frames?[current] = nil } } } label: { Text("Reset").link(isMoved ? Kit.bone : Kit.steel) }.disabled(!isMoved)
            }
            Text("Shape of all photos").hint()
            Choices(all: Format.allCases.map { ($0, $0.title) }, current: set.format) { new in if new != set.format { edit { $0.format = new } } }
        }
    }
}

extension CropPanel {
    private func zoom(_ by: Double) {
        guard let current, let aspect = model.traits[current]?.aspect else { return }
        let new = model.framing(for: current, in: set).moved(dx: 0, dy: 0, zoom: by, in: set.format, aspect: Double(aspect))
        withAnimation(.snappy) { edit { $0.frames = ($0.frames ?? [:]).merging([current: new]) { $1 } } }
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

    /// The profile's vibe comes first, as adjustments that push photos that way.
    private var starts: [(name: String, look: Look)] { (model.vibe?.look).map { [("My vibe", $0)] + Look.starts } ?? Look.starts }
    private var leader: String { String(format: "%02d", (set.leader.flatMap { set.photos.firstIndex(of: $0) } ?? 0) + 1) }
    private var look: Look { state.look(set) }
    private var scope: [String]? { state.scope(set) }
    private var isLeading: Bool { scope == set.leader.map { [$0] } }
    private var ownCount: Int { self.set.photos.count { self.set.looks?[$0] != nil } }

    /// Who the changes below are for, and the way back.
    @ViewBuilder
    private var who: some View {
        HStack(spacing: 8) {
            if let scope {
                Text(scope.count == 1 ? "Only photo \((set.photos.firstIndex(of: scope[0]) ?? 0) + 1)" : "Only the \(scope.count) you chose").hint(Kit.signal)
                Spacer()
                if scope.contains(where: { set.looks?[$0] != nil }) { Button { edit { set in scope.forEach { set.looks?[$0] = nil } } } label: { Text("Same as the rest").link() }.accessibilityIdentifier("sameAsRest") }
                if scope.count > 1 { Button { state.picks = [] } label: { Text("All photos").link() } }
            } else if ownCount > 0 {
                Text("All photos, except \(ownCount) with a style of \(ownCount == 1 ? "its" : "their") own").hint()
                Spacer()
                Button { edit { $0.looks = nil } } label: { Text("Include").link() }
            } else {
                Text("All photos. Tap one to style it alone.").hint()
                Spacer()
            }
        }
        .frame(minHeight: 44)
    }

    /// Choosing a look keeps whatever is copied from another photo.
    private func isLike(_ look: Look) -> Bool {
        var own = self.look
        own.match = 0
        return own == look
    }

    private func value(_ one: EditorState.Adjustment) -> Binding<Float> {
        Binding(get: { look[keyPath: one.path] }, set: { new in
            var changed = state.live ?? look
            changed[keyPath: one.path] = new
            state.isComparing = false // or nothing would seem to happen
            state.live = changed
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            who
            if showsAll {
                looks
                ForEach(EditorState.Adjustment.allCases) { ruler($0) }
            } else {
                chips
                if state.showsLooks { looks.frame(minHeight: 66) } else { ruler(state.adjustment) }
            }
            if set.copiesLook, !pro.isPro {
                Button { model.paywall = .matchEdit } label: { Text("Copying a look is a preview here. Saving it is part of Pro.").font(Kit.text(13, .footnote)).underline().foregroundStyle(Kit.steel) }
            }
        }
    }

    private var looks: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(starts, id: \.name) { start in
                    let isOn = isLike(start.look)
                    Button { state.isComparing = false; state.live = nil; edit { set in var new = start.look; new.match = state.look(set).match; state.apply(new, to: &set) } } label: {
                        Text(start.name).marking(isOn ? .black : Kit.bone).padding(.horizontal, 12).frame(minHeight: 44).background(isOn ? Kit.bone : Kit.raised).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .accessibilityIdentifier("look-\(start.name)")
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    /// Looks first, then each thing that can be adjusted.
    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 20) {
                chip("Looks", id: "looks", isOn: state.showsLooks, isMarked: false) { state.showsLooks = true }
                ForEach(EditorState.Adjustment.allCases) { one in
                    chip(one.title, id: one.rawValue, isOn: !state.showsLooks && state.adjustment == one, isMarked: look[keyPath: one.path] != 0) { state.showsLooks = false; state.adjustment = one }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ title: String, id: String, isOn: Bool, isMarked: Bool, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 5) {
                Text(title).link(isOn ? Kit.bone : Kit.steel)
                if isMarked { Circle().fill(Kit.signal).frame(width: 5, height: 5) }
            }
            .overlay(alignment: .bottom) { if isOn { Rectangle().fill(Kit.signal).frame(height: 2) } }
        }
        .buttonStyle(.plain)
        .accessibilityValue(isMarked ? "Changed" : "")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("adjust-\(id)")
    }

    private func ruler(_ one: EditorState.Adjustment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
        Ruler(name: one.title, id: one.rawValue, value: value(one), range: one.range) {
            guard let look = state.live else { return }
            state.live = nil
            edit {
                state.apply(look, to: &$0)
                if look.match > 0, $0.lead == nil { $0.lead = $0.leader } // so a new order doesn't change whose look it is
            }
        }
            if one == .match {
                HStack {
                    Text(isLeading ? "This is the photo being copied, so it doesn't change." : "Gives photos the light and color of photo \(leader).").hint().fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { state.close(); state.isChoosingSource = true; state.say("Tap the photo whose look you want") } label: { Text("Choose photo").link() }.accessibilityIdentifier("chooseSource")
                }
            } else if showsAll { Text(one.detail).hint() }
        }
    }
}

// MARK: Caption and songs

/// What goes with the photos in a post: the words, or the songs.
struct PostPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(ProStore.self) private var pro
    @Environment(\.openURL) private var openURL
    let set: PhotoSet
    let state: EditorState
    @State private var isWriting = false
    @State private var caption = ""

    private var box: SongBox { state.songs }
    private var mood: Mood { (set.fitsVibe == true ? model.vibe : nil)?.mood(for: model.photos(set)) ?? Mood(photos: model.photos(set)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            if state.tool == .caption { captions } else { songs }
        }
        .padding(16)
        .task(id: "\(box.roll)|\(state.tool == .songs)") { if state.tool == .songs { await box.load(mood, first: Int(set.id.uuid.0 % 7)) } }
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
            heading("Caption", nil, state.ideas.isEmpty ? nil : isWriting ? "Writing" : "Other ideas") { write() }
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
        guard !isWriting else { return }
        guard pro.isPro else { model.paywall = .captions; return }
        isWriting = true
        Task {
            state.ideas = await Captions.ideas(for: model.photos(set), title: set.title, place: model.place(of: set.photos), wish: set.wish, vibe: model.vibe?.title)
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
