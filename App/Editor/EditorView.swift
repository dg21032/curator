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
    @State private var isLeaving = false
    @State private var newTitle = ""
    @State private var isSaved = false
    /// What to do with the files after the question about Pro.
    @State private var asking: Way?
    @State private var trying: Task<Void, Never>?

    struct Around: Identifiable { let id = UUID(); let ids: [String]; var lens = Lens.blend }
    struct Shared: Identifiable { let id = UUID(); let files: [URL] }
    enum Way: String { case save, share }

    var body: some View {
        if let set = model.set(id) {
            page(shown(set))
                .navigationBarBackButtonHidden(set.isDraft == true)
                .toolbar {
                    if set.isDraft == true {
                        ToolbarItem(placement: .navigation) { Button("Back", systemImage: "chevron.backward") { isLeaving = true }.accessibilityIdentifier("BackButton") }
                    }
                }
                .alert("Save this set?", isPresented: $isLeaving) {
                    Button("Save") { model.keep(id); model.path = [] }
                    Button("Discard", role: .destructive) { model.discard(id) }
                    Button("Keep editing", role: .cancel) {}
                } message: { Text("It isn't in your sets yet. Your photos stay in your library either way.") }
                .onChange(of: model.wantedTool, initial: true) { _, new in if let new { state.close(); state.tool = new; model.wantedTool = nil } }
        } else { ContentUnavailableView("This set was deleted", systemImage: "square.stack") }
    }

    /// The set with whatever a finger is changing right now.
    private func shown(_ set: PhotoSet) -> PhotoSet {
        guard let live = state.live else { return set }
        var set = set
        state.apply(live, to: &set)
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
                        if state.tool.isForPost {
                            Filmstrip(set: set, state: state, current: current(set)).padding(.vertical, 8)
                            Hairline()
                            ScrollView { PostPanel(set: set, state: state) }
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
        .onChange(of: state.tool) { state.isComparing = false; if let look = state.live { state.live = nil; edit { state.apply(look, to: &$0) } }; state.isSelecting = false; state.isChoosingSource = false; state.isAdding = false; state.isZoomed = false; if state.tool != .style { state.picks = [] }; if state.tool != .songs { state.songs.stop() } }
        .onDisappear { state.songs.stop(); trying?.cancel() }
        .sheet(item: $around) { MakeSetView(seeds: $0.ids, lens: $0.lens) }
        .sheet(item: $sharing) { ShareSheet(files: $0.files) { model.exported(id) } }
        .confirmationDialog("Delete this set?", isPresented: $isDeleting, titleVisibility: .visible) { Button("Delete set", role: .destructive) { model.delete([id]) } } message: { Text("Your photos stay in your library.") }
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
            if let caption = set.caption {
                Button("Copy caption and mark as posted") { UIPasteboard.general.string = caption; model.change(id) { $0.posted = Date() }; state.say("Caption copied") }
                Button("Copy caption") { UIPasteboard.general.string = caption; state.say("Caption copied") }
            }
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
                case .crop: if let now = current(set) { Stage(set: set, id: now, state: state, edit: edit) }
                case .caption, .songs: BoardView(set: set, state: state, edit: edit, frame: .constant(.zero), isFixed: true)
                case .arrange, .style:
                    if state.isOpen { Pager(set: set, state: state, edit: edit).transition(.opacity) }
                    else { BoardView(set: set, state: state, edit: edit, frame: $board, isFixed: state.tool == .style).transition(.opacity) }
                }
            }
            .padding(.horizontal, state.tool == .crop || (state.isOpen && !state.tool.isForPost) ? 0 : 12)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func line(_ set: PhotoSet) -> some View {
        let i = current(set).flatMap { set.photos.firstIndex(of: $0) } ?? 0, isOpen = state.isOpen && (state.tool == .arrange || state.tool == .style)
        return HStack(spacing: 14) {
            if isOpen {
                Button { state.close() } label: { Label("All photos", systemImage: "square.grid.2x2").link() }.accessibilityIdentifier("allPhotos")
                Spacer()
                Text("\(i + 1) of \(set.photos.count)").font(Kit.text(15, .subheadline)).monospacedDigit().foregroundStyle(Kit.steel)
            } else if state.isSelecting {
                Text(state.picks.isEmpty ? "Tap photos, or slide across them" : "\(state.picks.count) chosen").font(Kit.text(15, .subheadline)).foregroundStyle(Kit.bone).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Button { state.picks = state.picks.count == set.photos.count ? [] : Set(set.photos) } label: { Text(state.picks.count == set.photos.count ? "None" : "All").link() }
                Button { state.isSelecting = false; state.picks = [] } label: { Text("Done").link(Kit.signal) }.accessibilityIdentifier("selectDone")
            } else if state.tool == .crop {
                Text("\(i + 1) of \(set.photos.count)").font(Kit.text(15, .subheadline)).monospacedDigit().foregroundStyle(Kit.steel)
                Spacer()
            } else {
                Text(state.isChoosingSource ? "Tap the photo to copy" : state.tool == .arrange && !room.isWide ? "Tap to open, drag to move" : "\(set.photos.count) photos").font(Kit.text(15, .subheadline)).foregroundStyle(state.isChoosingSource ? Kit.signal : Kit.steel).lineLimit(1)
                Spacer(minLength: 0)
                if state.isChoosingSource { Button { state.isChoosingSource = false } label: { Text("Cancel").link() } }
                else if state.tool == .arrange { if room.isWide { tryAnother(set, isPlain: true) }; Button { state.isSelecting = true; state.isAdding = false } label: { Text("Select").link() }.accessibilityIdentifier("select") }
            }
            if !isOpen, !state.isSelecting, !state.isChoosingSource {
                Button { model.help = .init(topic: state.tool.rawValue) } label: { Image(systemName: "questionmark.circle").foregroundStyle(Kit.steel).frame(width: 32, height: 44).contentShape(.rect) }
                    .accessibilityLabel("Help").accessibilityIdentifier("editorHelp")
            }
            if state.tool == .style, !state.isChoosingSource {
                Button { state.isComparing.toggle() } label: { Text(state.isComparing ? "Showing original" : "Show original").link(state.isComparing ? Kit.signal : Kit.bone) }.accessibilityAddTraits(state.isComparing ? .isSelected : [])
            }
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// Other photos for the same request, in the same set. Undo brings the last ones back.
    private func tryAnother(_ set: PhotoSet, isPlain: Bool) -> some View {
        Button {
            guard !state.isTrying else { return }
            state.isTrying = true
            trying = Task {
                defer { state.isTrying = false }
                guard let now = model.set(id) else { return }
                state.tried.append(Set(now.photos))
                let new = await model.another(like: now, besides: state.tried)
                guard !Task.isCancelled else { return }
                guard let new, model.set(id)?.photos == now.photos else {
                    if new == nil { state.say("Nothing else fits as well") }
                    return
                }
                withAnimation(.snappy) { edit { set in
                    set.photos = new.photos
                    if set.title == model.autoTitle(now.photos, now.lens) { set.title = new.title } // a name somebody gave stays
                    if set.isCounted != false { set.isCounted = false } // different photos
                    set.looks = nil; set.frames = nil; set.lead = nil
                } }
                state.picks = []; state.selected = nil
                state.say("Other photos. Undo brings the last ones back.")
            }
        } label: {
            if isPlain { Text(state.isTrying ? "Looking" : "Try another").link() }
            else { Label(state.isTrying ? "Looking" : "Try another", systemImage: "arrow.clockwise").frame(maxWidth: .infinity) }
        }
        .buttonStyle(MaybeKit(isPlain: isPlain))
        .disabled(state.isTrying || set.posted != nil)
        .accessibilityIdentifier("tryAnother")
    }

    private func sort(_ done: String, by order: ([PhotoTraits]) -> [PhotoTraits]) {
        guard let now = model.set(id) else { return }
        var new = now
        model.reorder(&new, by: order)
        if new.photos == now.photos { state.say(done) } else { withAnimation(.snappy) { edit { $0.photos = new.photos } } }
    }

    // MARK: Controls

    /// Below the photos on a narrow page.
    private func under(_ set: PhotoSet) -> some View {
        VStack(spacing: 12) {
            Hairline()
            switch state.tool {
            case .arrange: arranging(set)
            case .crop:
                Filmstrip(set: set, state: state, current: current(set))
                CropPanel(set: set, current: current(set), edit: edit).padding(.horizontal, 16)
            case .style:
                StylePanel(set: set, state: state, edit: edit, showsAll: false).padding(.horizontal, 16)
            case .caption, .songs: EmptyView()
            }
        }
        .padding(.bottom, 12)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("editor")) } action: { state.tray = $0 }
    }

    @ViewBuilder
    private func arranging(_ set: PhotoSet) -> some View {
        if state.isAdding {
            SparesView(set: set, state: state, edit: edit, board: board, columns: 4) { withAnimation(.snappy) { state.isAdding = false } }.padding(.horizontal, 16)
        } else if let drag = state.drag, !drag.isSpare {
            // The same height as the buttons it covers, so the board doesn't move under the finger.
            let canLeave = set.photos.count > SetBuilder.smallest
            Label(!canLeave ? "A set needs at least \(SetBuilder.smallest) photos" : drag.slot == nil ? "Let go to remove" : "Drop here to remove", systemImage: "trash")
                .font(Kit.text(15, .subheadline, medium: true)).foregroundStyle(drag.slot == nil && canLeave ? .black : Kit.alert)
                .frame(maxWidth: .infinity, minHeight: 60).background(drag.slot == nil && canLeave ? Kit.alert : Kit.raised).padding(.horizontal, 16)
        } else if state.isSelecting {
            SelectActions(set: set, state: state, edit: edit) { around = Around(ids: $0) }.padding(.horizontal, 8)
        } else if state.isOpen, let now = current(set) {
            Filmstrip(set: set, state: state, current: now)
            PhotoActions(set: set, state: state, edit: edit, id: now) { around = Around(ids: $0) }.padding(.horizontal, 8)
        } else {
            HStack(spacing: 12) {
                tryAnother(set, isPlain: false)
                Button { withAnimation(.snappy) { state.isAdding = true } } label: { Label("Add photos", systemImage: "plus").frame(maxWidth: .infinity) }.buttonStyle(KitButton()).accessibilityIdentifier("addPhotos")
            }
            .frame(minHeight: 60).padding(.horizontal, 16)
        }
    }

    /// Beside the photos on a wide one, or below the fold when the phone is propped up.
    private func side(_ set: PhotoSet) -> some View {
        GeometryReader { space in
            switch state.tool {
            case .arrange:
                let columns = space.size.width > 520 ? 6 : 4
                let now = current(set), tall = ((space.size.width - 32 - 6 * CGFloat(columns - 1)) / CGFloat(columns)) / 0.8 + 6
                VStack(spacing: 8) {
                if state.isSelecting { SelectActions(set: set, state: state, edit: edit) { around = Around(ids: $0) }; Hairline() }
                else if state.isOpen, let now {
                    Filmstrip(set: set, state: state, current: now).padding(.top, 12)
                    PhotoActions(set: set, state: state, edit: edit, id: now, isBesideSpares: true) { around = Around(ids: $0) }
                    Hairline()
                }
                SparesView(set: set, state: state, edit: edit, board: board, columns: columns, rows: max(1, Int((space.size.height - 86 - (state.isOpen || state.isSelecting ? 150 : 0)) / tall))).padding(16)
                }
            case .crop:
                VStack(spacing: 20) {
                    CropPanel(set: set, current: current(set), edit: edit).padding(.horizontal, 16)
                    Filmstrip(set: set, state: state, current: current(set))
                }
                .padding(.vertical, 16)
            case .style: ScrollView {
                VStack(spacing: 16) {
                    if state.isOpen { Filmstrip(set: set, state: state, current: current(set)) }
                    StylePanel(set: set, state: state, edit: edit, showsAll: true).padding(.horizontal, 16)
                }
                .padding(.vertical, 16)
            }
            case .caption, .songs: ScrollView { PostPanel(set: set, state: state) }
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
                        VStack(spacing: 4) {
                            Image(systemName: tool.symbol).font(.system(size: 18)).frame(height: 22)
                            Text(tool.rawValue.capitalized).font(Kit.text(12, .caption)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                            .foregroundStyle(isOn ? Kit.bone : Kit.steel)
                            .frame(maxWidth: 120, minHeight: 58)
                            .overlay(alignment: .top) { if isOn { Rectangle().fill(Kit.signal).frame(height: 2) } }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .accessibilityIdentifier("tool-\(tool.rawValue)")
                }
                if room.isWide { Spacer() }
                Menu {
                    if set.isDraft == true { Button("Save to my sets", systemImage: "checkmark") { model.keep(id); state.say("Saved to your sets") } }
                    Button("Save to Photos", systemImage: "square.and.arrow.down") { start(set, .save) }
                    Button("Share", systemImage: "square.and.arrow.up") { start(set, .share) }
                    if let caption = set.caption { Button("Copy caption", systemImage: "doc.on.doc") { UIPasteboard.general.string = caption; state.say("Caption copied") } }
                    else { Button("Write a caption", systemImage: "text.quote") { state.tool = .caption } }
                } label: {
                    Text(exported.map { "\($0) / \(set.photos.count)" } ?? "Export").font(Kit.text(13, .footnote, medium: true)).monospacedDigit().foregroundStyle(.black).lineLimit(1)
                        .frame(width: 84, height: 44).background(Kit.bone).contentShape(.rect)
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
            if set.isDraft == true { Button("Save", systemImage: "checkmark") { model.keep(id); state.say("Saved to your sets") }.accessibilityIdentifier("saveSet") }
            Button("Undo", systemImage: "arrow.uturn.backward") { state.live = nil; if let now = model.set(id), let old = state.undo(now) { withAnimation(.snappy) { model.restore(old) } } }.disabled(state.undos.isEmpty).accessibilityIdentifier("undo")
            Button("Redo", systemImage: "arrow.uturn.forward") { state.live = nil; if let now = model.set(id), let new = state.redo(now) { withAnimation(.snappy) { model.restore(new) } } }.disabled(state.redos.isEmpty)
            Menu("More", systemImage: "ellipsis") {
                Button("Help with \(state.tool.rawValue.capitalized)", systemImage: "questionmark.circle") { model.help = .init(topic: state.tool.rawValue) }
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
        if !model.canExport(set) { model.paywall = .sets } else if set.copiesLook, !pro.isPro { asking = way } else { run(set, way) }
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

/// A button in a line of text, or one with a border.
private struct MaybeKit: PrimitiveButtonStyle {
    let isPlain: Bool
    func makeBody(configuration: Configuration) -> some View {
        if isPlain { Button(configuration).buttonStyle(.plain) } else { Button(configuration).buttonStyle(KitButton()) }
    }
}
