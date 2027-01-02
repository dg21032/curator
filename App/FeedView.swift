import CuratorCore
import PhotosUI
import SwiftUI

/// How a set will look on a profile, above what's already there.
struct FeedView: View {
    @Environment(AppModel.self) private var model
    @State private var picked: [PhotosPickerItem] = []
    @State private var room = Room()

    private var planned: [PhotoSet] { model.saved.sets.filter { $0.posted == nil } }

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
            let ids = new.compactMap(\.itemIdentifier)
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
                Text("Pick your last few posts from your photos. Your sets appear above them, cropped the way a profile shows them.").foregroundStyle(.secondary)
                picker("Choose your posts").buttonStyle(BigButton())
            }
            .padding(.horizontal, 20)
        } else {
            let palette = Palette.combined(model.feed.compactMap { model.traits[$0]?.palette })
            VStack(alignment: .leading, spacing: 10) {
                Text("Your feed's colors").font(.wallSmall)
                PaletteBar(palette: palette, height: 28)
                Text(names(palette)).font(.subheadline).foregroundStyle(.secondary)
                Text("Turn on “Fit my feed” when you make a set to stay close to these.").font(.subheadline).foregroundStyle(.secondary)
                picker("Change your posts").font(.subheadline)
            }
            .padding(.horizontal, 20)
        }
    }

    private func picker(_ title: String) -> some View {
        PhotosPicker(title, selection: $picked, maxSelectionCount: 12, selectionBehavior: .ordered, matching: .images, photoLibrary: .shared())
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
            ForEach(planned) { set in
                if let first = set.photos.first {
                    Button { model.tab = .sets; model.path = [set.id] } label: {
                        tile(first).overlay(alignment: .bottomLeading) {
                            Text("Planned").font(.caption2.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 3).background(.black.opacity(0.6)).padding(6)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            ForEach(Array(model.feed.enumerated()), id: \.offset) { _, id in tile(id) }
        }
    }

    private func tile(_ id: String) -> some View {
        Color.clear.aspectRatio(0.75, contentMode: .fit).overlay { Photo(id: id, format: .tall, side: 420) }.clipped().contentShape(.rect)
    }
}
