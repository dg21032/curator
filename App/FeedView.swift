import CuratorCore
import PhotosUI
import SwiftUI

/// How a set will look on a profile, above what's already there.
struct FeedView: View {
    @Environment(AppModel.self) private var model
    @State private var picked: [PhotosPickerItem] = []
    @State private var room = Room()

    private var planned: [PhotoSet] { model.planned }
    @State private var hasHidden = false

    var body: some View {
        NavigationStack {
            Group {
                if room.isWide, !isEmpty {
                    Panes {
                        ScrollView { grid.padding(.vertical, 12) }
                    } secondary: {
                        ScrollView { words.padding(.vertical, 12) }
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if model.feed.isEmpty { words; grid } else { grid; words }
                        }
                        .padding(.vertical, 12)
                        .frame(maxWidth: room.isWide ? room.middle : .infinity, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .measures($room)
            .background(Color.paper)
            .navigationTitle("Feed")
        }
        .onChange(of: picked) { _, new in
            let all = new.compactMap(\.itemIdentifier), ids = all.filter { Library.asset($0) != nil }
            hasHidden = ids.count < all.count
            guard !ids.isEmpty else { return }
            model.saved.feed = ids
            model.save()
            Task { await model.scanner.prepare(ids, seconds: 10) }
        }
    }

    /// Each name once. Two close grays can have the same one.
    private func names(_ palette: [Swatch]) -> String {
        palette.map { Words.name(of: $0.color) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.prefix(4).joined(separator: ", ")
    }

    private var isEmpty: Bool { planned.isEmpty && model.feed.isEmpty }

    @ViewBuilder
    private var words: some View {
        if model.feed.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("See it before you post it").font(.wall)
                Text("Pick your last few posts from your photos. The sets you plan appear above them, cropped the way a profile shows them.").foregroundStyle(Color.quiet)
                picker("Choose your posts").buttonStyle(BigButton())
            }
            .padding(.horizontal, 20)
        } else {
            let palette = Palette.combined(model.feed.compactMap { model.traits[$0]?.palette })
            VStack(alignment: .leading, spacing: 10) {
                Text("Your feed's colors").font(.wallSmall)
                PaletteBar(palette: palette, height: 28)
                Text(names(palette)).font(.subheadline).foregroundStyle(Color.quiet)
                Text("Turn on “Fit my feed” when you make a set to stay close to these.").font(.subheadline).foregroundStyle(Color.quiet)
                Text(planned.isEmpty ? "Open a set and choose “Add to feed plan” to see it here." : "Hold and drag a planned set to change when it's posted.").font(.subheadline).foregroundStyle(Color.quiet)
                picker("Change your posts").font(.subheadline)
                if hasHidden { Text("Curator isn't allowed to see some of those photos.").font(.footnote).foregroundStyle(Color.quiet) }
            }
            .padding(.horizontal, 20)
        }
    }

    private func picker(_ title: String) -> some View {
        PhotosPicker(selection: $picked, maxSelectionCount: 12, selectionBehavior: .ordered, matching: .images, photoLibrary: .shared()) { Text(title).frame(minHeight: 44).contentShape(.rect) }
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
            ForEach(planned) { set in
                if let first = set.photos.first {
                    Button { model.tab = .sets; model.path = [set.id] } label: {
                        tile(first, set).overlay(alignment: .bottomLeading) {
                            Text("Planned").font(.caption2.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 3).background(.black.opacity(0.6)).padding(6)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement()
                    .accessibilityLabel("\(set.title), planned")
                    .accessibilityAddTraits(.isButton)
                    .draggable(set.id.uuidString)
                    .dropDestination(for: String.self) { dropped, _ in
                        guard let moved = dropped.first.flatMap(UUID.init(uuidString:)) else { return false }
                        withAnimation(.snappy) { model.movePlanned(moved, to: set.id) }
                        return true
                    }
                    .contextMenu { Button("Take out of the plan", systemImage: "minus.circle") { withAnimation { model.plan(set.id, false) } } }
                }
            }
            ForEach(Array(model.feed.enumerated()), id: \.offset) { _, id in tile(id) }
        }
    }

    private func tile(_ id: String, _ set: PhotoSet? = nil) -> some View {
        Color.clear.aspectRatio(0.75, contentMode: .fit).overlay { Photo(id: id, format: .tall, side: 420, styling: set.map { model.styling(for: id, in: $0) }, framing: set?.format == .tall ? set?.frames?[id] : nil) }.clipped().contentShape(.rect)
    }
}
