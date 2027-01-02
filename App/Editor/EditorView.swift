import CuratorCore
import SwiftUI

/// One set, and everything that can be changed about it: the order, each crop, the style and the sound.
struct EditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(ProStore.self) private var pro
    let id: UUID
    // Kept here, above the two layouts, so opening or closing an iPhone Duo loses nothing.
    @State private var state = EditorState()
    @State private var room = Room()
    @State private var board = CGRect.zero
    @State private var around: Around?
    @State private var isDeleting = false
    @State private var gone: [String] = []
    @State private var sharing: Shared?
    @State private var exported: Int?
    @State private var isRenaming = false
    @State private var newTitle = ""
    @State private var isSaved = false
    /// What to do with the files after the question about Pro.
    @State private var asking: Way?

    struct Around: Identifiable { let id = UUID(); let ids: [String]; var lens = Lens.blend }
    struct Shared: Identifiable { let id = UUID(); let files: [URL] }
    enum Way: String { case save, share }

    var body: some View {
        if let set = model.set(id) { page(shown(set)) } else { ContentUnavailableView("This set was deleted", systemImage: "square.stack") }
    }

    /// The set with whatever a finger is changing right now.
    private func shown(_ set: PhotoSet) -> PhotoSet {
        guard let live = state.live else { return set }
        var set = set
        set.style = live
        return set
    }

    private func edit(_ change: (inout PhotoSet) -> Void) {
        if let now = model.set(id) { state.remember(now) }
        model.change(id, change)
    }

    private func current(_ set: PhotoSet) -> String? { state.selected.flatMap { set.photos.contains($0) ? $0 : nil } ?? set.photos.first }

    private func page(_ set: PhotoSet) -> some View {
        VStack(spacing: 0) {
            Group {
                if room.isWide {
                    Panes { main(set) } secondary: { side(set) }
                } else {
                    VStack(spacing: 0) {
                        if state.tool == .sound {
                            Filmstrip(set: set, state: state, current: current(set)).padding(.vertical, 8)
                            Hairline()
                            ScrollView { SoundPanel(set: set, state: state) }
                        } else {
                            main(set)
                            under(set)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            tools(set)
        }
        .overlay { if let drag = state.drag { Held(drag: drag, set: set) } }
        .coordinateSpace(.named("editor"))
        .measures($room)
        .background { Kit.stage.ignoresSafeArea(); KeepsSwipes().frame(width: 0, height: 0).accessibilityHidden(true) }
        .environment(\.colorScheme, .dark)
        .tint(Kit.bone)
        .navigationTitle(set.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Kit.stage, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .toolbar { bar(set) }
        .task(id: Set(set.photos)) { await state.findSpares(set, model) }
        .onChange(of: room) { state.drag = nil; state.live = nil }
        .sensoryFeedback(.success, trigger: isSaved) { _, now in now }
        .onChange(of: state.tool) { state.isComparing = false; if let look = state.live { state.live = nil; edit { $0.style = look } }; if state.tool != .sound { state.songs.stop() } }
        .onDisappear { state.songs.stop() }
        .sheet(item: $around) { MakeSetView(seeds: $0.ids, lens: $0.lens) }
        .sheet(item: $sharing) { ShareSheet(files: $0.files) { model.exported(id) } }
        .confirmationDialog("Delete this set?", isPresented: $isDeleting, titleVisibility: .visible) { Button("Delete set", role: .destructive) { model.delete(id) } } message: { Text("Your photos stay in your library.") }
        .alert("^[\(gone.count) photo](inflect: true) can't be found", isPresented: Binding(get: { !gone.isEmpty }, set: { if !$0 { gone = [] } })) {
            let missing = gone
            Button("Take out of the set") { withAnimation(.snappy) { edit { $0.photos.removeAll(where: missing.contains) } } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Deleted from your library, or no longer shared with Curator.") }
        .alert("Rename set", isPresented: $isRenaming) {
            TextField("Name", text: $newTitle)
            Button("Save") { if !newTitle.trimmingCharacters(in: .whitespaces).isEmpty { edit { $0.title = newTitle } } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Saved to your Curator album", isPresented: $isSaved) {
            Button("Mark as posted") { model.change(id) { $0.posted = Date() } }
            if let caption = set.caption { Button("Copy caption") { UIPasteboard.general.string = caption; state.say("Caption copied") } }
            Button("Not yet", role: .cancel) {}
        } message: { Text("The photos are in order and newest in your library. Posted photos won't be suggested again.") }
        .confirmationDialog("Copying a look is part of Pro", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible, presenting: asking) { way in
            Button("See Pro") { model.paywall = .matchEdit }
            Button("Export without it") { run(set, way) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Your order, crops and other adjustments are always included.") }
    }

    // MARK: Photos

    /// The board or one photo, with a line above it.
    private func main(_ set: PhotoSet) -> some View {
        VStack(spacing: 0) {
            line(set).padding(.horizontal, 16).frame(height: 44)
            Group {
                switch state.tool {
                case .arrange: BoardView(set: set, state: state, edit: edit, frame: $board)
                case .sound: BoardView(set: set, state: state, edit: edit, frame: .constant(.zero), isFixed: true)
                case .style where state.showsAll: BoardView(set: set, state: state, edit: edit, frame: .constant(.zero), isFixed: true)
                default: if let now = current(set) { Stage(set: set, id: now, state: state, edit: edit) }
                }
            }
            .padding(.horizontal, state.tool == .arrange || state.tool == .sound || (state.tool == .style && state.showsAll) ? 16 : 0)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func line(_ set: PhotoSet) -> some View {
        HStack(spacing: 4) {
            switch state.tool {
            case .arrange:
                if let selected = state.selected, let i = set.photos.firstIndex(of: selected) {
                    Text(String(format: "%02d", i + 1)).readout(Kit.signal)
                    Spacer()
                    small("Crop") { state.tool = .crop }
                    small("Make first") { withAnimation(.snappy) { edit { $0.photos = Board.moved($0.photos, selected, to: 0) } } }.disabled(i == 0)
                    small("Take out", Kit.alert) { if set.photos.count > SetBuilder.smallest { takeOut(selected) } else { state.say("A set needs \(SetBuilder.smallest) photos") } }
                    Menu {
                        Button("Make a set around it", systemImage: "square.stack") { around = Around(ids: [selected]) }
                        if set.photos.count > SetBuilder.smallest { Button("Never suggest it", systemImage: "hand.raised", role: .destructive) { model.neverSuggest(selected); takeOut(selected) } }
                    } label: { Image(systemName: "ellipsis").frame(width: 36, height: 44).contentShape(.rect) }
                    .accessibilityLabel("More for this photo")
                } else {
                    Text("\(set.photos.count) photos").readout()
                    Spacer()
                    Text(set.wish.map { "Found for “\($0)”" } ?? Words.reason(set.match, lens: set.lens)).marking().lineLimit(1).minimumScaleFactor(0.7)
                }
            default:
                let i = current(set).flatMap { set.photos.firstIndex(of: $0) } ?? 0
                if state.tool == .sound || (state.tool == .style && state.showsAll) { Text("\(set.photos.count) photos").readout() } else { Text("\(String(format: "%02d", i + 1)) / \(String(format: "%02d", set.photos.count))").readout() }
                Spacer()
                if state.tool == .style {
                    small(state.isComparing ? "Showing original" : "Show original", state.isComparing ? Kit.signal : Kit.bone) { state.isComparing.toggle() }.accessibilityAddTraits(state.isComparing ? .isSelected : [])
                    small(state.showsAll ? "One" : "All") { state.showsAll.toggle() }.accessibilityLabel(state.showsAll ? "Show one photo" : "Show all photos").accessibilityIdentifier("one")
                }
            }
        }
    }

    private func small(_ title: String, _ color: Color = Kit.bone, run: @escaping () -> Void) -> some View {
        Button(action: run) { Text(title).marking(color).lineLimit(1).padding(.horizontal, 8).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain)
    }

    private func sort(_ done: String, by order: ([PhotoTraits]) -> [PhotoTraits]) {
        guard let now = model.set(id) else { return }
        var new = now
        model.reorder(&new, by: order)
        if new.photos == now.photos { state.say(done) } else { withAnimation(.snappy) { edit { $0.photos = new.photos } } }
    }

    private func takeOut(_ photo: String) {
        state.selected = nil
        withAnimation(.snappy) { edit { $0.photos.removeAll { $0 == photo } } }
    }

    // MARK: Controls

    /// Below the photos on a narrow page.
    private func under(_ set: PhotoSet) -> some View {
        VStack(spacing: 12) {
            Hairline()
            switch state.tool {
            case .arrange: SparesView(set: set, state: state, edit: edit, board: board).padding(.horizontal, 16)
            case .crop:
                Filmstrip(set: set, state: state, current: current(set))
                CropPanel(set: set, current: current(set), edit: edit).padding(.horizontal, 16)
            case .style:
                if !state.showsAll { Filmstrip(set: set, state: state, current: current(set)) }
                StylePanel(set: set, state: state, edit: edit, showsAll: false).padding(.horizontal, 16)
            case .sound: EmptyView()
            }
        }
        .padding(.bottom, 12)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("editor")) } action: { state.tray = $0 }
    }

    /// Beside the photos on a wide one, or below the fold when the phone is propped up.
    private func side(_ set: PhotoSet) -> some View {
        GeometryReader { space in
            switch state.tool {
            case .arrange:
                let columns = space.size.width > 520 ? 6 : 4
                let tall = ((space.size.width - 32 - 6 * CGFloat(columns - 1)) / CGFloat(columns)) / 0.8 + 6
                SparesView(set: set, state: state, edit: edit, board: board, columns: columns, rows: max(1, Int((space.size.height - 86) / tall))).padding(16)
            case .crop:
                VStack(spacing: 20) {
                    CropPanel(set: set, current: current(set), edit: edit).padding(.horizontal, 16)
                    Filmstrip(set: set, state: state, current: current(set))
                }
                .padding(.vertical, 16)
            case .style: ScrollView {
                VStack(spacing: 16) {
                    if !state.showsAll { Filmstrip(set: set, state: state, current: current(set)) }
                    StylePanel(set: set, state: state, edit: edit, showsAll: true).padding(.horizontal, 16)
                }
                .padding(.vertical, 16)
            }
            case .sound: ScrollView { SoundPanel(set: set, state: state) }
            }
        }
        .background(Kit.panel)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("editor")) } action: { state.tray = $0 }
    }

    private func tools(_ set: PhotoSet) -> some View {
        VStack(spacing: 0) {
            if let note = state.note { Text(note).hint(Kit.bone).frame(maxWidth: .infinity, minHeight: 36).background(Kit.raised).transition(.move(edge: .bottom).combined(with: .opacity)) }
            Hairline()
            HStack(spacing: 0) {
                ForEach(EditorState.Tool.allCases) { tool in
                    let isOn = state.tool == tool
                    Button { withAnimation(.snappy(duration: 0.2)) { state.tool = tool } } label: {
                        Text(tool.rawValue).marking(isOn ? Kit.bone : Kit.steel).lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: 120, minHeight: 52)
                            .overlay(alignment: .top) { if isOn { Rectangle().fill(Kit.signal).frame(height: 2) } }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .accessibilityIdentifier("tool-\(tool.rawValue)")
                }
                if room.isWide { Spacer() }
                Menu {
                    Button("Save to Photos", systemImage: "square.and.arrow.down") { start(set, .save) }
                    Button("Share", systemImage: "square.and.arrow.up") { start(set, .share) }
                } label: {
                    Text(exported.map { "\($0) / \(set.photos.count)" } ?? "Export").font(Kit.text(13, .footnote, medium: true)).monospacedDigit().foregroundStyle(.black).lineLimit(1)
                        .frame(width: 92, height: 40).background(Kit.bone).contentShape(.rect)
                }
                .disabled(exported != nil)
                .padding(.leading, 8).padding(.trailing, 12)
                .accessibilityIdentifier("export")
            }
            .padding(.leading, 8)
        }
        .animation(.snappy(duration: 0.2), value: state.note)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .background(Kit.stage)
    }

    private func bar(_ set: PhotoSet) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Undo", systemImage: "arrow.uturn.backward") { state.live = nil; if let now = model.set(id), let old = state.undo(now) { withAnimation(.snappy) { model.restore(old) } } }.disabled(state.undos.isEmpty).accessibilityIdentifier("undo")
            Button("Redo", systemImage: "arrow.uturn.forward") { state.live = nil; if let now = model.set(id), let new = state.redo(now) { withAnimation(.snappy) { model.restore(new) } } }.disabled(state.redos.isEmpty)
            Menu("More", systemImage: "ellipsis") {
                Button("Best order", systemImage: "arrow.left.and.right") { sort("Already in the best order", by: Sequencer.order) }
                Button("Order by date", systemImage: "calendar") { sort("Already in order of date") { $0.sorted { ($0.date ?? .distantPast, $0.id) < ($1.date ?? .distantPast, $1.id) } } }
                Button("Make another like this", systemImage: "square.stack") { around = Around(ids: set.lens == .story ? [] : Array(set.photos.prefix(3)), lens: set.lens) }
                let isPlanned = model.saved.plan.contains(id)
                if set.posted == nil { Button(isPlanned ? "Take out of feed plan" : "Add to feed plan", systemImage: "square.grid.3x3") { model.plan(id, !isPlanned); state.say(isPlanned ? "Taken out of your feed plan" : "Added to your feed plan") } }
                Button("Rename", systemImage: "pencil") { newTitle = set.title; isRenaming = true }
                Button(set.posted == nil ? "Mark as posted" : "Mark as not posted", systemImage: "checkmark") { state.say(set.posted == nil ? "Marked as posted" : "Marked as not posted"); model.change(id) { $0.posted = $0.posted == nil ? Date() : nil } }
                Button("Delete set", systemImage: "trash", role: .destructive) { isDeleting = true }
            }
        }
    }

    // MARK: Export

    private func start(_ set: PhotoSet, _ way: Way) {
        gone = model.gone(from: set)
        guard gone.isEmpty else { return }
        if !model.canExport(set) { model.paywall = .sets } else if set.style.match > 0, !pro.isPro { asking = way } else { run(set, way) }
    }

    private func run(_ set: PhotoSet, _ way: Way) {
        guard exported == nil, !set.photos.isEmpty else { return }
        exported = 0
        Task {
            let files = await model.export(set) { exported = $0 }
            defer { exported = nil } // only once Photos has them, or a second tap would save them twice
            guard files.count == set.photos.count else {
                model.problem = "\(set.photos.count - files.count) of \(set.photos.count) photos couldn't be opened. They may still be in iCloud. Check your connection and try again."
                return
            }
            if way == .share { sharing = Shared(files: files); return }
            do { try await Library.save(files); model.exported(id); isSaved = true } catch { model.problem = "The photos couldn't be saved. \(error.localizedDescription)" }
        }
    }
}
