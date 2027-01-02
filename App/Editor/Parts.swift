import CuratorCore
import SwiftUI

/// One set: the carousel the way it will be posted, and everything that can be changed about it.
struct SetView: View {
    @Environment(AppModel.self) private var model
    @Environment(ProStore.self) private var pro
    let id: UUID
    @State private var current: String?
    @State private var swapping: PhotoID?
    @State private var around: PhotoID?
    @State private var exported = 0
    @State private var isExporting = false
    @State private var sharing: Shared?
    @State private var isRenaming = false
    @State private var newTitle = ""
    @State private var isSaved = false
    @State private var room = Room()
    // Kept here, above the two layouts, so opening or closing an iPhone Duo never stops a song or loses anything.
    @State private var songs = SongBox()
    @State private var ideas: [String] = []

    struct PhotoID: Identifiable { let id: String }
    struct Shared: Identifiable { let id = UUID(); let files: [URL] }

    var body: some View {
        if let set = model.set(id) { content(set) } else { ContentUnavailableView("This set was deleted", systemImage: "square.stack") }
    }

    private func content(_ set: PhotoSet) -> some View {
        Group {
            if room.isWide {
                Panes {
                    VStack(spacing: 16) {
                        pictures(set)
                        if !room.isShort { strip(set) }
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } secondary: {
                    ScrollView { details(set, showsStrip: room.isShort).padding(.vertical, 16) }
                        .safeAreaInset(edge: .bottom) { bar(set) }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        pictures(set)
                        details(set, showsStrip: true)
                    }
                    .padding(.bottom, 24)
                }
                .safeAreaInset(edge: .bottom) { bar(set) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .measures($room)
        .onDisappear { songs.stop() }
        .background(Color.paper)
        .navigationTitle(set.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { menu(set) }
        .sheet(item: $swapping) { SwapView(setID: id, photo: $0.id) { current = $0 } }
        .sheet(item: $around) { MakeSetView(seed: $0.id) }
        .sheet(item: $sharing) { ShareSheet(files: $0.files) }
        .alert("Rename set", isPresented: $isRenaming) {
            TextField("Name", text: $newTitle)
            Button("Save") { if !newTitle.trimmingCharacters(in: .whitespaces).isEmpty { model.change(id) { $0.title = newTitle } } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Saved to your Curator album", isPresented: $isSaved) {
            Button("Mark as posted") { model.change(id) { $0.posted = Date() } }
            Button("Not yet", role: .cancel) {}
        } message: { Text("The photos are in order and newest in your library. Posted photos won't be suggested again.") }
    }

    private func pictures(_ set: PhotoSet) -> some View {
        VStack(spacing: 0) {
            carousel(set)
            PaletteBar(palette: Palette.combined(model.photos(set).map(\.palette)), height: 12)
        }
    }

    private func details(_ set: PhotoSet, showsStrip: Bool) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            if showsStrip { strip(set) }
            shape(set)
            match(set)
            edit(set)
            SongsView(set: set, box: songs)
            if Captions.isAvailable { CaptionsView(set: set, ideas: $ideas) }
        }
    }

    // MARK: Photos

    private func carousel(_ set: PhotoSet) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(set.photos, id: \.self) { photo in
                    Photo(id: photo, format: set.format, side: 1200, shift: model.shift(for: photo, in: set))
                        .aspectRatio(set.format.aspect ?? 0.8, contentMode: .fit)
                        .clipped()
                        .containerRelativeFrame(.horizontal)
                        .id(photo)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $current)
        .scrollIndicators(.hidden)
        .clipped() // or the next photo shows under iPhone Duo's status bar
        .aspectRatio(set.format.aspect ?? 0.8, contentMode: .fit)
        .overlay(alignment: .topTrailing) {
            Text("\((set.photos.firstIndex(of: current ?? "") ?? 0) + 1)/\(set.photos.count)")
                .font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 5).background(.black.opacity(0.55), in: .capsule).padding(12)
                .accessibilityHidden(true)
        }
    }

    private func strip(_ set: PhotoSet) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(set.photos, id: \.self) { photo in
                        Photo(id: photo, side: 200)
                            .frame(width: 58, height: 72).clipped()
                            .overlay { Rectangle().strokeBorder(Color.ink, lineWidth: photo == (current ?? set.photos.first) ? 3 : 0) }
                            .contentShape(.rect)
                            .onTapGesture { withAnimation { current = photo } }
                            .contextMenu { actions(photo, set) }
                            .draggable(photo)
                            .dropDestination(for: String.self) { dropped, _ in
                                guard let moved = dropped.first else { return false }
                                move(moved, to: photo)
                                return true
                            }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction(named: "Move earlier") { shift(photo, by: -1) }
                            .accessibilityAction(named: "Move later") { shift(photo, by: 1) }
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
            HStack {
                Button("Swap this photo", systemImage: "arrow.triangle.2.circlepath") { swapping = (current ?? set.photos.first).map { PhotoID(id: $0) } }
                    .accessibilityIdentifier("swap")
                Spacer()
                Text("Hold and drag to reorder").foregroundStyle(.secondary)
            }
            .font(.footnote)
            .padding(.horizontal, 20)
        }
    }

    @ViewBuilder
    private func actions(_ photo: String, _ set: PhotoSet) -> some View {
        Button("Swap", systemImage: "arrow.triangle.2.circlepath") { swapping = PhotoID(id: photo) }
        Button("Make it first", systemImage: "arrow.left.to.line") { move(photo, to: set.photos[0]) }
        Button("Make a set around it", systemImage: "square.stack") { if model.setsLeft == 0 { model.paywall = .sets } else { around = PhotoID(id: photo) } }
        if set.photos.count > SetBuilder.smallest {
            Button("Take it out", systemImage: "minus.circle") { remove(photo) }
            Button("Never suggest it", systemImage: "hand.raised", role: .destructive) { model.neverSuggest(photo); remove(photo) }
        }
    }

    private func move(_ photo: String, to target: String) {
        withAnimation {
            model.change(id) { set in
                guard let from = set.photos.firstIndex(of: photo), let to = set.photos.firstIndex(of: target), from != to else { return }
                set.photos.remove(at: from)
                set.photos.insert(photo, at: to)
            }
        }
    }

    private func shift(_ photo: String, by step: Int) {
        guard let photos = model.set(id)?.photos, let i = photos.firstIndex(of: photo), photos.indices.contains(i + step) else { return }
        move(photo, to: photos[i + step])
    }

    private func remove(_ photo: String) {
        if current == photo { current = nil }
        withAnimation { model.change(id) { $0.photos.removeAll { $0 == photo } } }
    }

    // MARK: Details

    private func shape(_ set: PhotoSet) -> some View {
        Picker("Shape", selection: Binding(get: { set.format }, set: { new in model.change(id) { $0.format = new } })) {
            ForEach(Format.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 20)
    }

    private func match(_ set: PhotoSet) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Why these go together").font(.wallSmall)
            Measure(name: "Same colors", value: set.match.color)
            Measure(name: "Same edit", value: set.match.edit)
            Measure(name: "Variety", value: set.match.variety)
        }
        .padding(.horizontal, 20)
    }

    private func edit(_ set: PhotoSet) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Match the edit").font(.wallSmall)
            Text("Moves every photo toward the look they share. Your originals don't change.").font(.subheadline).foregroundStyle(.secondary)
            Slider(value: Binding(get: { set.matchEdit }, set: { new in model.change(id) { $0.matchEdit = new } }), in: 0...1, step: 0.05) { Text("Match the edit") }
                minimumValueLabel: { Text("Off").font(.footnote) } maximumValueLabel: { Text("Full").font(.footnote) }
                .accessibilityIdentifier("matchEdit")
            if set.matchEdit > 0, !pro.isPro {
                Button("This is a preview. Exporting it is part of Pro.") { model.paywall = .matchEdit }.font(.footnote).underline()
            }
        }
        .padding(.horizontal, 20)
    }

    private func menu(_ set: PhotoSet) -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu("More", systemImage: "ellipsis") {
                Button("Rename", systemImage: "pencil") { newTitle = set.title; isRenaming = true }
                Button("Best order", systemImage: "arrow.left.and.right") { withAnimation { model.change(id) { $0.photos = Sequencer.order(model.photos($0)).map(\.id) } } }
                Button(set.posted == nil ? "Mark as posted" : "Mark as not posted", systemImage: "checkmark") { model.change(id) { $0.posted = $0.posted == nil ? Date() : nil } }
                Button("Delete set", systemImage: "trash", role: .destructive) { model.delete(id) }
            }
        }
    }

    // MARK: Export

    private func bar(_ set: PhotoSet) -> some View {
        HStack(spacing: 10) {
            Button {
                run(set) { files in
                    do { try await Library.save(files); isSaved = true } catch { model.problem = "The photos couldn't be saved. \(error.localizedDescription)" }
                }
            } label: {
                if isExporting { Text("Preparing \(exported) of \(set.photos.count)").monospacedDigit() } else { Text("Save to Photos") }
            }
            .buttonStyle(BigButton())
            .accessibilityIdentifier("save")
            Button { run(set) { sharing = Shared(files: $0) } } label: {
                Image(systemName: "square.and.arrow.up").font(.title3).frame(width: 52, height: 52).background(Color.ink.opacity(0.1), in: .rect(cornerRadius: 14))
            }
            .accessibilityLabel("Share")
        }
        .disabled(isExporting)
        .frame(maxWidth: 600).frame(maxWidth: .infinity)
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(.bar)
    }

    private func run(_ set: PhotoSet, then finish: @escaping ([URL]) async -> Void) {
        isExporting = true
        exported = 0
        Task {
            let files = await model.export(set) { exported = $0 }
            isExporting = false
            if files.count < set.photos.count {
                model.problem = "\(set.photos.count - files.count) of \(set.photos.count) photos couldn't be opened. They may still be in iCloud. Check your connection and try again."
            } else {
                await finish(files)
            }
        }
    }
}

private struct Measure: View {
    let name: String
    let value: Float

    var body: some View {
        HStack(spacing: 12) {
            Text(name).font(.subheadline).frame(width: 110, alignment: .leading)
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.ink.opacity(0.12))
                    Rectangle().fill(Color.ink).frame(width: space.size.width * CGFloat(min(max(value, 0), 1)))
                }
            }
            .frame(height: 4)
            Text(Double(value), format: .percent.precision(.fractionLength(0))).font(.subheadline).monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The next best photos for one place in a set.
struct SwapView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let setID: UUID
    let photo: String
    var done: (String) -> Void
    @State private var found: [PhotoTraits]?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let found, found.isEmpty {
                    ContentUnavailableView("Nothing else fits this set", systemImage: "square.stack", description: Text("The rest of your photos are too different or already used."))
                } else if let found {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 2)], spacing: 2) {
                        ForEach(found) { one in
                            Button {
                                model.change(setID) { set in if let i = set.photos.firstIndex(of: photo) { set.photos[i] = one.id } }
                                done(one.id)
                                dismiss()
                            } label: {
                                Color.clear.aspectRatio(0.8, contentMode: .fit).overlay { Photo(id: one.id, side: 400) }.clipped().contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("alternative")
                        }
                    }
                } else {
                    ProgressView().padding(60)
                }
            }
            .background(Color.paper)
            .navigationTitle("Swap for")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .task { if let set = model.set(setID) { found = await model.alternatives(for: photo, in: set) } }
    }
}

struct SongsView: View {
    @Environment(AppModel.self) private var model
    @Environment(ProStore.self) private var pro
    @Environment(\.openURL) private var openURL
    let set: PhotoSet
    let box: SongBox

    private var mood: Mood { Mood(photos: model.photos(set)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Songs").font(.wallSmall)
                Text(mood.title).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("Other songs") { if pro.isPro { box.roll += 1 } else { model.paywall = .songs } }.font(.subheadline)
            }
            if let songs = box.songs, songs.isEmpty {
                Text("Songs need an internet connection.").font(.subheadline).foregroundStyle(.secondary)
            } else if let songs = box.songs {
                ForEach(songs.prefix(pro.isPro ? 9 : 3)) { row($0) }
                Text("Previews from Apple Music. To use a song, add it in the app you post with. Business accounts can often use fewer songs.").font(.footnote).foregroundStyle(.secondary)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .padding(.horizontal, 20)
        .task(id: box.roll) { await box.load(mood, first: Int(set.id.uuid.0 % 7)) }
    }

    private func row(_ song: Song) -> some View {
        HStack(spacing: 12) {
            Button { box.toggle(song) } label: {
                AsyncImage(url: song.artworkUrl100) { $0.resizable() } placeholder: { Color.ink.opacity(0.1) }
                    .frame(width: 48, height: 48)
                    .overlay { Image(systemName: box.playing == song.id ? "pause.fill" : "play.fill").foregroundStyle(.white).shadow(radius: 4) }
                    .clipShape(.rect(cornerRadius: 6))
            }
            .accessibilityLabel(box.playing == song.id ? "Stop \(song.trackName)" : "Play a preview of \(song.trackName)")
            VStack(alignment: .leading, spacing: 2) {
                Text(song.trackName).font(.subheadline.weight(.medium)).lineLimit(1)
                Text(song.artistName).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let link = song.trackViewUrl { Button("Apple Music") { openURL(link) }.font(.footnote.weight(.medium)).buttonStyle(.bordered) }
        }
    }
}

private struct CaptionsView: View {
    @Environment(AppModel.self) private var model
    @Environment(ProStore.self) private var pro
    let set: PhotoSet
    @Binding var ideas: [String]
    @State private var isWriting = false
    @State private var copied: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Caption ideas").font(.wallSmall)
            ForEach(ideas, id: \.self) { idea in
                Button { UIPasteboard.general.string = idea; copied = idea } label: {
                    HStack {
                        Text(idea).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: copied == idea ? "checkmark" : "doc.on.doc").foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint("Copies it")
            }
            Button(ideas.isEmpty ? "Write some" : "Write others") {
                guard pro.isPro else { model.paywall = .captions; return }
                isWriting = true
                Task {
                    ideas = await Captions.ideas(for: model.photos(set), title: set.title)
                    isWriting = false
                    if ideas.isEmpty { model.problem = "No captions came back. Try again in a moment." }
                }
            }
            .buttonStyle(.bordered)
            .disabled(isWriting)
        }
        .padding(.horizontal, 20)
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let files: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: files, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
