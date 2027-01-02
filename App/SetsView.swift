import CuratorCore
import PhotosUI
import SwiftUI

struct SetsView: View {
    @Environment(AppModel.self) private var model
    @State private var isChoosing = false
    @State private var room = Room()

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
                    if model.scanner.isScanning { ReadingLine() }
                    if model.saved.sets.isEmpty { empty }
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 36) {
                        ForEach(model.saved.sets) { set in
                            NavigationLink(value: set.id) { SetCard(set: set) }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(.vertical, 12)
            }
            .measures($room)
            .background(Color.paper)
            .navigationTitle("Sets")
            .navigationDestination(for: UUID.self) { EditorView(id: $0) }
            .safeAreaInset(edge: .bottom) { bar }
        }
        .sheet(isPresented: $isChoosing) { MakeSetView() }
    }

    private var empty: some View {
        // In a wide page this stays on one side of the fold.
        VStack(alignment: .leading, spacing: 14) {
            SortingTiles(isSorted: model.isReady).frame(height: room.isShort ? 120 : 220).animation(.spring(duration: 1.3), value: model.isReady)
            if model.scanner.total == 0, !model.scanner.isScanning {
                Text("No photos yet").font(.wall)
                Text("Curator can't see any photos. If you gave it only a few, add more in Settings.").foregroundStyle(.secondary)
            } else {
                Text("Make your first set").font(.wall)
                Text(model.isReady ? "Pick what the photos should share, and Curator finds the rest."
                     : "Curator is looking at your newest photos first. You can start in a moment.").foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .frame(width: room.isWide ? room.middle : nil)
    }

    private var bar: some View {
        SplitBar(room: room) { countLine } button: {
            Button("Make a set") { if model.setsLeft == 0 { model.paywall = .sets } else { isChoosing = true } }
                .buttonStyle(BigButton())
                .disabled(!model.isReady)
                .accessibilityIdentifier("makeSet")
        }
    }

    @ViewBuilder
    private var countLine: some View {
        if let left = model.setsLeft {
            Text(left == 0 ? "New sets on \(WeeklySets().renews().formatted(.dateTime.weekday(.wide)))" : "\(left) of \(WeeklySets.free) free sets left this week")
                .font(.footnote).foregroundStyle(.secondary)
        } else if room.isWide {
            Text("\(model.saved.sets.count) sets").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private struct ReadingLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let scanner = model.scanner
        let isFirst = scanner.looked < scanner.total
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: Double(isFirst ? scanner.looked : scanner.judged), total: Double(max(scanner.total, 1)))
            Text(isFirst ? "Reading colors: \(scanner.looked.formatted()) of \(scanner.total.formatted())" : "Looking closer: \(scanner.judged.formatted()) of \(scanner.total.formatted()). You can already make sets.")
                .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            if scanner.canFinishInBackground { Button("Finish while I do something else") { scanner.finishInBackground() }.font(.footnote.weight(.medium)).buttonStyle(.bordered) }
            if scanner.isFinishing { Text("You can leave Curator now. It keeps going.").font(.footnote) }
        }
        .padding(.horizontal, 20)
    }
}

struct SetCard: View {
    @Environment(AppModel.self) private var model
    let set: PhotoSet

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            mosaic
            PaletteBar(palette: Palette.combined(model.photos(set).map(\.palette)))
            VStack(alignment: .leading, spacing: 4) {
                Text(set.title).font(.wallSmall)
                HStack(spacing: 6) {
                    Text("\(set.photos.count) photos")
                    Text("·")
                    Text(set.lens.title)
                    if set.posted != nil { Text("·"); Label("Posted", systemImage: "checkmark").labelStyle(.titleAndIcon) }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20).padding(.top, 12)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("setCard")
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
                if let first = ids.first { Photo(id: first, format: .portrait, side: 900).frame(width: big, height: space.size.height).clipped() }
                ForEach(0..<columns, id: \.self) { c in
                    VStack(spacing: gap) {
                        ForEach(Array(stride(from: c, to: rest.count, by: columns)), id: \.self) { i in
                            Photo(id: rest[i], side: 400).frame(width: max(w, 0), height: h).clipped()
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
    @State private var lens = Lens.blend
    @State private var count = 8
    @State private var format = Format.portrait
    @State private var picked: PhotosPickerItem?
    @State private var fitFeed = false
    @State private var text = ""
    var seed: String?
    /// The name and photos of an album, trip or person to choose from.
    var from: String?
    var source: [String]?

    @FocusState private var isTyping: Bool

    private var start: String? { picked?.itemIdentifier ?? seed }

    var body: some View {
        NavigationStack {
            Form {
                if let from, let source { Section { LabeledContent("From", value: "\(from), \(source.count.formatted()) photos") } }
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
                                    Button(place) { text = text.trimmingCharacters(in: .whitespaces).isEmpty ? place : text + " " + place }
                                        .font(.footnote.weight(.medium)).buttonStyle(.bordered).buttonBorderShape(.capsule)
                                        .accessibilityHint("Adds this place")
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                    }
                } footer: {
                    let understood = Wish(text, here: model.scanner.here).summary
                    if text.trimmingCharacters(in: .whitespaces).isEmpty { Text("Like “moody beach at sunset”, “rainy France” or “dog in the snow”.") }
                    else if understood.isEmpty { Text("Name a subject, color, light or time of year.") }
                    else { Text("Looking for: \(understood.joined(separator: ", "))") }
                }
                Section("What they share") {
                    ForEach(Lens.allCases) { one in
                        Button { lens = one } label: {
                            HStack(spacing: 14) {
                                Image(systemName: one.symbol).frame(width: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(one.title).font(.body.weight(.medium))
                                    Text(one.detail).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if lens == one { Image(systemName: "checkmark").fontWeight(.semibold) }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(lens == one ? .isSelected : [])
                    }
                }
                Section {
                    PhotosPicker(selection: $picked, matching: .images, photoLibrary: .shared()) {
                        HStack {
                            Text(start == nil ? "Start from a photo" : "Starting from")
                            Spacer()
                            if let start { Photo(id: start, side: 160).frame(width: 48, height: 48).clipShape(.rect(cornerRadius: 6)) } else { Text("Optional").foregroundStyle(.secondary) }
                        }
                    }
                    .foregroundStyle(Color.ink)
                    if start != nil, seed == nil { Button("Use any photo") { picked = nil } }
                }
                Section {
                    Stepper(value: $count, in: 3...20) { LabeledContent("Photos", value: "Up to \(count)") }
                    Picker("Shape", selection: $format) { ForEach(Format.allCases) { Text($0.title).tag($0) } }
                    Toggle(isOn: Binding(get: { fitFeed }, set: { on in
                        if on, !pro.isPro { dismiss(); model.showPro(.feed) } else { fitFeed = on }
                    })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pro.isPro ? "Fit my feed" : "Fit my feed (Pro)")
                            Text(model.feed.isEmpty ? "Add your posts in the Feed tab first" : "Lean toward the look of your recent posts").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(pro.isPro && model.feed.isEmpty)
                } footer: { Text("A set is smaller when fewer photos truly match.") }
            }
            .scrollContentBackground(.hidden)
            .background(Color.paper)
            .navigationTitle("New set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { model.notFound = nil }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                if let problem = model.notFound { Text(problem).font(.subheadline).multilineTextAlignment(.center) }
                Button {
                    isTyping = false
                    Task {
                        let set = await model.makeSet(lens: lens, count: count, format: format, seed: start, source: source, wish: text, fitFeed: fitFeed)
                        guard let set else { return }
                        dismiss()
                        model.tab = .sets
                        model.path = [set.id]
                    }
                } label: {
                    if let preparing = model.preparing, preparing.done < preparing.of { Text("Looking at \(preparing.done) of \(preparing.of)").monospacedDigit() }
                    else if model.isMaking { ProgressView().tint(Color.paper) } else { Text("Find a set") }
                }
                .buttonStyle(BigButton())
                .disabled(model.isMaking)
                .accessibilityIdentifier("findSet")
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(.bar)
            }
        }
    }
}
