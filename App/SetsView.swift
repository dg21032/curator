import CuratorCore
import PhotosUI
import SwiftUI

struct SetsView: View {
    @Environment(AppModel.self) private var model
    @State private var room = Room()
    @State private var isSelecting = false
    @State private var picks: Set<UUID> = []
    @Environment(\.accessibilityReduceMotion) private var still

    /// Two columns with the fold between them, or one.
    private var columns: [GridItem] {
        guard room.isWide else { return [GridItem(.flexible())] }
        return [GridItem(.fixed(max(0, room.middle - Room.gap / 2)), spacing: Room.gap, alignment: .top), GridItem(.flexible(), alignment: .top)]
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if model.saved.sets.isEmpty { empty }
                    let plan = Set(model.saved.plan), all = model.kept
                    group("Not saved yet", model.drafts)
                    group("Working on", all.filter { $0.posted == nil && !plan.contains($0.id) })
                    group("Planned", model.planned.reversed())
                    group("Posted", all.filter { $0.posted != nil })
                }
                .padding(.vertical, 12)
            }
            .measures($room)
            .background(Color.paper)
            .navigationTitle("Sets")
            .toolbar {
                if !model.saved.sets.isEmpty {
                    ToolbarItem(placement: .primaryAction) { Button(isSelecting ? "Done" : "Select", systemImage: isSelecting ? "xmark" : "checkmark.circle") { withAnimation(.snappy) { isSelecting.toggle(); picks = [] } }.accessibilityIdentifier("selectSets") }
                }
            }
            .navigationDestination(for: UUID.self) { EditorView(id: $0).id($0) }
            .safeAreaInset(edge: .bottom) { bar }
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ sets: [PhotoSet]) -> some View {
        if !sets.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                if sets.count < model.saved.sets.count || title == "Not saved yet" { Text(title).font(.wallSmall).padding(.horizontal, 20).accessibilityAddTraits(.isHeader) }
                LazyVGrid(columns: columns, alignment: .leading, spacing: 36) {
                    ForEach(sets) { card($0) }
                }
            }
        }
    }

    @ViewBuilder
    private func card(_ set: PhotoSet) -> some View {
        if isSelecting {
            let isOn = picks.contains(set.id)
            Button { if isOn { picks.remove(set.id) } else { picks.insert(set.id) } } label: {
                SetCard(set: set).overlay(alignment: .topTrailing) {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.title2).symbolRenderingMode(.palette).foregroundStyle(isOn ? Color.paper : .white, isOn ? Color.ink : .black.opacity(0.3)).padding(10)
                }
                .opacity(isOn ? 0.7 : 1)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        } else {
            NavigationLink(value: set.id) { SetCard(set: set) }
                .buttonStyle(.plain)
                .contextMenu {
                    if set.isDraft == true { Button("Save", systemImage: "checkmark") { model.keep(set.id) } }
                    if set.posted == nil {
                        let isPlanned = model.saved.plan.contains(set.id)
                        Button(isPlanned ? "Take out of feed plan" : "Add to feed plan", systemImage: "square.grid.3x3") { model.plan(set.id, !isPlanned) }
                    }
                    Button("Select", systemImage: "checkmark.circle") { picks = [set.id]; isSelecting = true }
                    Button("Delete", systemImage: "trash", role: .destructive) { withAnimation(.snappy) { model.delete([set.id]) } }
                }
                .accessibilityAction(named: "Delete") { model.delete([set.id]) }
        }
    }

    private var empty: some View {
        // In a wide page this stays on one side of the fold.
        let scanner = model.scanner, isFew = scanner.hasListed && !scanner.isScanning && scanner.total < SetBuilder.smallest
        return VStack(alignment: .leading, spacing: 14) {
            SortingTiles(isSorted: model.isReady).frame(height: room.isShort ? 120 : 220).animation(still ? nil : .spring(duration: 1.3), value: model.isReady)
            if isFew {
                Text(scanner.total == 0 ? "No photos yet" : "A few more photos").font(.wall)
                Text("Curator needs at least \(SetBuilder.smallest) photos it's allowed to see.").foregroundStyle(Color.quiet)
                if model.access == .limited { Button("Add more photos") { Library.askForMore() }.buttonStyle(BigButton()) }
            } else {
                Text("Your sets go here").font(.wall)
                Text("Pick some photos in Browse, and Curator finds what goes with them. Then you can change, plan and export the set here.").foregroundStyle(Color.quiet)
                Button("Browse your photos") { model.tab = .browse }.buttonStyle(.bordered).fontWeight(.medium)
            }
        }
        .padding(.horizontal, 20)
        .frame(width: room.isWide ? room.middle : nil)
    }

    /// After deleting, the way back. While selecting, what to do with them.
    private var bar: some View {
        VStack(spacing: 0) {
            if !model.deleted.isEmpty {
                HStack {
                    Text(model.deleted.count == 1 ? "Deleted 1 set" : "Deleted \(model.deleted.count) sets")
                    Spacer()
                    Button("Undo") { withAnimation(.snappy) { model.undelete() } }.fontWeight(.semibold).frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("undelete")
                }
                .font(.subheadline).foregroundStyle(Color.paper).tint(Color.paper)
                .padding(.horizontal, 20).background(Color.ink)
                .transition(.opacity)
            }
            if isSelecting {
                SplitBar(room: room) { Text("Your photos stay in your library.") } button: {
                    Button(picks.isEmpty ? "Choose sets to delete" : picks.count == 1 ? "Delete 1 set" : "Delete \(picks.count) sets") {
                        withAnimation(.snappy) { model.delete(picks); isSelecting = false; picks = [] }
                    }
                    .buttonStyle(BigButton()).disabled(picks.isEmpty).accessibilityIdentifier("deletePicked")
                }
            } else { makeBar }
        }
    }

    private var makeBar: some View {
        SplitBar(room: room) { countLine } button: {
            Button("Make a set") { model.request = .init() }
                .buttonStyle(BigButton())
                .disabled(!model.isReady)
                .accessibilityIdentifier("makeSet")
        }
    }

    @ViewBuilder
    private var countLine: some View {
        if let left = model.setsLeft {
            Text(left == 0 ? "Making sets is free. You can save more on \(WeeklySets().renews().formatted(.dateTime.weekday(.wide)))." : "Making sets is free. \(left) left to save this week.")
                .font(.footnote).foregroundStyle(Color.quiet)
        } else if room.isWide {
            Text("^[\(model.kept.count) set](inflect: true)").font(.footnote).foregroundStyle(Color.quiet)
        }
    }
}

struct ReadingLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let scanner = model.scanner
        let isFirst = scanner.looked < scanner.total
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: Double(isFirst ? scanner.looked : scanner.judged), total: Double(max(scanner.total, 1)))
            let left = scanner.total - scanner.judged, isUpdate = (scanner.report?.updated ?? 0) > (scanner.report?.new ?? 0) + (scanner.report?.unfinished ?? 0)
            Text(isUpdate && !isFirst ? "One-time update so you can search by words: \(left.formatted()) photos left. Everything already read is kept." : isFirst ? "Reading colors: \(scanner.looked.formatted()) of \(scanner.total.formatted())" : "Looking closer: \(scanner.judged.formatted()) of \(scanner.total.formatted()). You can already make sets.")
                .font(.footnote).foregroundStyle(Color.quiet).monospacedDigit()
            if scanner.canFinishInBackground { Button("Finish while I do something else") { scanner.finishInBackground() }.font(.footnote.weight(.medium)).buttonStyle(.bordered) }
            if scanner.isFinishing { Text("You can leave Curator now. It keeps going.").font(.footnote) }
        }
        .padding(.horizontal, 20)
    }
}

struct SetCard: View {
    @Environment(AppModel.self) private var model
    let set: PhotoSet
    var inset: CGFloat = 20
    var id = "setCard"

    private var detail: String { ["\(set.photos.count) photos", set.lens.title, set.posted != nil ? "Posted" : model.saved.plan.contains(set.id) ? "Planned" : nil, id == "setCard" ? set.made.formatted(.dateTime.month(.abbreviated).day()) : nil].compactMap { $0 }.joined(separator: " · ") }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            mosaic
            PaletteBar(palette: Palette.combined(model.photos(set).map { one in
                let styling = model.styling(for: one.id, in: set)
                return styling.isPlain ? one.palette : one.palette.map { Swatch(color: styling.apply($0.color), weight: $0.weight) }
            }))
            VStack(alignment: .leading, spacing: 4) {
                Text(set.title).font(.wallSmall)
                Text(detail).font(.subheadline).foregroundStyle(Color.quiet)
            }
            .padding(.horizontal, inset).padding(.top, 12)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(set.title), \(detail.replacingOccurrences(of: " ·", with: ","))")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(id)
    }

    /// The lead photo, and up to four more beside it.
    private var mosaic: some View {
        let ids = set.photos
        return GeometryReader { space in
            let big = space.size.height * 0.8, gap: CGFloat = 2
            let rest = Array(ids.dropFirst().prefix(ids.count >= 5 ? 4 : ids.count >= 3 ? 2 : 1))
            let columns = rest.count == 4 ? 2 : 1
            let w = (space.size.width - big - gap * CGFloat(columns)) / CGFloat(columns)
            let h = rest.count == 1 ? space.size.height : (space.size.height - gap) / 2
            HStack(spacing: gap) {
                if let first = ids.first { Photo(id: first, format: .portrait, side: 900, styling: model.styling(for: first, in: set), framing: set.format == .portrait ? set.frames?[first] : nil).frame(width: big, height: space.size.height).clipped() }
                ForEach(0..<columns, id: \.self) { c in
                    VStack(spacing: gap) {
                        ForEach(Array(stride(from: c, to: rest.count, by: columns)), id: \.self) { i in
                            Photo(id: rest[i], side: 400, styling: model.styling(for: rest[i], in: set)).frame(width: max(w, 0), height: h).clipped()
                        }
                    }
                }
            }
        }
        .aspectRatio(1.45, contentMode: .fit)
    }
}

struct MakeSetView: View {
    @Environment(AppModel.self) private var model
    @Environment(ProStore.self) private var pro
    @Environment(\.dismiss) private var dismiss
    @State private var lens: Lens
    @State private var count: Int
    @State private var format = Format.portrait
    @State private var picked: [PhotosPickerItem] = []
    @State private var seeds: [String]
    @State private var fitFeed = false
    @State private var fitVibe = true
    @State private var text = ""
    @State private var paywall: ProReason?
    @State private var search: Task<Void, Never>?
    @State private var hasHidden = false
    @State private var showsMore = false
    @State private var isHelping = false
    @Environment(\.accessibilityReduceMotion) private var still
    /// The lists of places and words are in memory. Loading them takes a second the first time.
    @State private var isWarm = false
    /// The name and photos of an album, trip or person to choose from.
    private let from: String?
    private let source: [String]?
    @FocusState private var isTyping: Bool

    init(seeds: [String] = [], lens: Lens = .blend, from: String? = nil, source: [String]? = nil, words: String = "") {
        _text = State(initialValue: words)
        _seeds = State(initialValue: seeds)
        _lens = State(initialValue: lens)
        _count = State(initialValue: lens == .story ? 10 : 8)
        self.from = from
        self.source = source
    }

    private var isTyped: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                if let from, let source { Section { LabeledContent("From", value: "\(from), \(source.count.formatted()) photos") } }
                words
                Section { kinds } header: { Text("What they share") } footer: { Text(lens.detail + ".") }
                Section {
                    Button { withAnimation(still ? nil : .snappy) { showsMore.toggle() } } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) { Text("Options"); Text(summary).font(.subheadline).foregroundStyle(Color.quiet) }
                            Spacer()
                            Image(systemName: "chevron.down").rotationEffect(.degrees(showsMore ? 180 : 0)).foregroundStyle(Color.quiet)
                        }
                        .contentShape(.rect)
                    }
                    .foregroundStyle(Color.ink)
                    .accessibilityValue(showsMore ? "Open" : "Closed")
                    .accessibilityIdentifier("options")
                }
                if showsMore { options }
            }
            .scrollContentBackground(.hidden)
            .background(Color.paper)
            .navigationTitle("New set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }; ToolbarItem(placement: .primaryAction) { Button("Help", systemImage: "questionmark") { isHelping = true } } }
            .sheet(isPresented: $isHelping) { GuideView(topic: "kinds", canGo: false) }
            .onAppear { model.notFound = nil; model.hasCloser = false }
            .task { await Task.detached { _ = Atlas.shared.isLoaded; _ = Tokenizer.shared.encode("a") }.value; isWarm = true }
            .onDisappear { search?.cancel() }
            .onChange(of: model.notFound) { _, new in if let new { AccessibilityNotification.Announcement(new).post() } }
            .onChange(of: text) { model.notFound = nil; model.hasCloser = false }
            .safeAreaInset(edge: .bottom) { bar }
            .sheet(item: $paywall) { ProView(reason: $0) }
            .sensoryFeedback(.selection, trigger: lens)
        }
    }

    /// What's folded away, in a line.
    private var summary: String {
        [seeds.isEmpty ? nil : seeds.count == 1 ? "From 1 photo" : "From \(seeds.count) photos", "Up to \(count)", format.title, fitVibe ? model.vibe.map { _ in "My vibe" } : nil, fitFeed ? "My feed" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private var options: some View {
        if let vibe = model.vibe {
            Section { Toggle(isOn: $fitVibe) { VStack(alignment: .leading, spacing: 2) { Text("Fit my vibe"); Text(vibe.title).font(.subheadline).foregroundStyle(Color.quiet) } }.accessibilityIdentifier("fitVibe") }
        }
        start
        Section {
            Picker("Photos", selection: $count) { ForEach(SetBuilder.smallest...20, id: \.self) { Text("Up to \($0)").tag($0) } }
            Picker("Shape", selection: $format) { ForEach(Format.allCases) { Text($0.title).tag($0) } }
            if !model.feed.isEmpty || !pro.isPro {
                Toggle(isOn: Binding(get: { fitFeed }, set: { on in if on, !pro.isPro { paywall = .feed } else { fitFeed = on } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pro.isPro ? "Fit my feed" : "Fit my feed (Pro)")
                        Text(model.feed.isEmpty ? "Add your posts in the Feed tab first" : "Lean toward the look of your recent posts").font(.subheadline).foregroundStyle(Color.quiet)
                    }
                }
                .disabled(pro.isPro && model.feed.isEmpty)
            }
        } footer: { Text(lens == .story ? "Keeps the order things happened in." : "A set is smaller when fewer photos truly match.") }
    }

    private var words: some View {
        Section {
            TextField("Describe it (optional)", text: $text, axis: .vertical)
                .lineLimit(1...3)
                .submitLabel(.done)
                .onChange(of: text) { _, new in if new.contains("\n") { text = new.replacingOccurrences(of: "\n", with: ""); isTyping = false } }
                .focused($isTyping)
                .accessibilityIdentifier("wish")
            if !model.scanner.commonPlaces.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(model.scanner.commonPlaces, id: \.self) { place in
                            Button { text = isTyped ? text + " " + place : place } label: { Text(place).frame(minHeight: 30) }
                                .font(.footnote.weight(.medium)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                                .accessibilityHint("Adds this place")
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        } footer: {
            if isTyped, !isWarm { Text(" ") } else if isTyped {
                let understood = Wish(text, here: model.scanner.here).summary
                Text(understood.isEmpty ? "Name a subject, a place, a color, the light or a time." : "Looking for: \(understood.joined(separator: ", "))")
            } else { Text("Like “rainy France”, “dog in the snow”, “last weekend” or “beach without people”.") }
        }
    }

    private var kinds: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
            ForEach(Lens.allCases) { one in
                Button { lens = one } label: {
                    VStack(spacing: 8) {
                        Image(systemName: one.symbol).font(.title3).frame(height: 24)
                        Text(one.title).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 76)
                    .foregroundStyle(lens == one ? Color.paper : Color.ink)
                    .background(lens == one ? Color.ink : Color.ink.opacity(0.07), in: .rect(cornerRadius: 4))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(one.title)
                .accessibilityHint(one.detail)
                .accessibilityAddTraits(lens == one ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }

    private var start: some View {
        Section {
            PhotosPicker(selection: $picked, maxSelectionCount: 6, selectionBehavior: .ordered, matching: .images, photoLibrary: .shared()) {
                LabeledContent(seeds.isEmpty ? "Start from photos" : "Change photos", value: seeds.isEmpty ? "Optional" : "")
            }
            .foregroundStyle(Color.ink)
            .onChange(of: picked) { _, new in
                let ids = new.compactMap(\.itemIdentifier)
                seeds = ids.filter { Library.asset($0) != nil }
                hasHidden = seeds.count < ids.count
            }
            if !seeds.isEmpty {
                HStack(spacing: 6) {
                    ForEach(seeds, id: \.self) { Photo(id: $0, side: 160).frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 6)) }
                    Spacer()
                    Button("Clear") { seeds = []; picked = [] }.font(.subheadline).buttonStyle(.borderless)
                }
            }
        } footer: {
            if hasHidden { Text("Curator isn't allowed to see some of those. You can change that in Settings.") }
            else { Text(seeds.isEmpty ? "Pick up to 6, and Curator finds the rest." : "These stay in, and the rest is chosen to go with them.") }
        }
    }

    private var bar: some View {
        VStack(spacing: 8) {
            if let problem = model.notFound {
                Text(problem).font(.subheadline).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if model.hasCloser { Button("Use the closest photos") { find(anyway: true) }.font(.subheadline.weight(.medium)).frame(minHeight: 44).accessibilityIdentifier("closest") }
            }
            Button { find() } label: {
                if let preparing = model.preparing, preparing.done < preparing.of { Text("Looking at \(preparing.done) of \(preparing.of)").monospacedDigit() }
                else if model.isMaking { ProgressView().tint(Color.paper) } else { Text("Find a set") }
            }
            .buttonStyle(BigButton())
            .allowsHitTesting(!model.isMaking)
            .accessibilityIdentifier("findSet")
        }
        .frame(maxWidth: 600).frame(maxWidth: .infinity)
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(.bar)
    }

    private func find(anyway: Bool = false) {
        isTyping = false
        search = Task {
            let set = await model.makeSet(lens: lens, count: count, format: format, seeds: seeds, source: source, wish: text, fitFeed: fitFeed, fitVibe: fitVibe, anyway: anyway)
            guard let set, !Task.isCancelled else { return }
            search = nil
            dismiss()
            model.show(set.id)
        }
    }
}
