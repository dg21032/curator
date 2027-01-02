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
                    if model.isReading { ReadingLine() }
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
            .navigationDestination(for: UUID.self) { SetView(id: $0) }
            .safeAreaInset(edge: .bottom) { bar }
        }
        .sheet(isPresented: $isChoosing) { MakeSetView() }
    }

    private var empty: some View {
        // In a wide page this stays on one side of the fold.
        VStack(alignment: .leading, spacing: 14) {
            SortingTiles(isSorted: !model.isReading).frame(height: room.isShort ? 120 : 220).animation(.spring(duration: 1.3), value: model.isReading)
            if model.total == 0, !model.isReading {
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
        // The button never crosses the fold: in a wide page it's on the right, and the count is on the left.
        let layout = room.isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 8))
        return layout {
            if room.isWide { countLine.padding(.horizontal, 20).frame(width: room.middle, alignment: .leading) }
            Button("Make a set") { if model.setsLeft == 0 { model.paywall = .sets } else { isChoosing = true } }
                .buttonStyle(BigButton())
                .disabled(!model.isReady)
                .accessibilityIdentifier("makeSet")
                .padding(.horizontal, 20)
            if !room.isWide { countLine }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(.bar)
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
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: Double(model.measured), total: Double(max(model.total, 1)))
            Text("Looked at \(model.measured.formatted()) of \(model.total.formatted()) photos").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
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
    var seed: String?

    private var start: String? { picked?.itemIdentifier ?? seed }

    var body: some View {
        NavigationStack {
            Form {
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
                    Task {
                        let set = await model.makeSet(lens: lens, count: count, format: format, seed: start, fitFeed: fitFeed)
                        guard let set else { return }
                        dismiss()
                        model.tab = .sets
                        model.path = [set.id]
                    }
                } label: {
                    if model.isMaking { ProgressView().tint(Color.paper) } else { Text("Find a set") }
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
