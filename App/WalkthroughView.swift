import CuratorCore
import SwiftUI

/// The loop in five pages, shown with somebody's own newest photos. Once after photo access, and again from the guide.
struct WalkthroughView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var step = Step.pick
    /// The same photos on every page, even while the library is still being listed.
    @State private var photos: [String] = []

    private enum Step: Int, CaseIterable, Identifiable {
        case pick, match, tune, post, plan
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .pick: "Pick photos you like"
            case .match: "Get a set that goes together"
            case .tune: "Make it yours"
            case .post: "Take it to your post"
            case .plan: "See it before you post it"
            }
        }
        var text: String {
            switch self {
            case .pick: "Open an album, a trip, a person or all photos, and tap a few. No idea yet? Describe one, or let Curator choose."
            case .match: "Curator finds photos with the same color, edit and subject, and puts them in order. Not right? Try another brings different ones."
            case .tune: "Tap a photo to open it and swap, crop or style it. Drag to change the order. Undo is always there."
            case .post: "Export saves finished copies in order. Your originals don't change. Each set can have a caption and a song, too."
            case .plan: "Feed shows your next sets above your last posts. All of this is in Profile, under How Curator works."
            }
        }
    }
    private var isLast: Bool { step == Step.allCases.last }

    var body: some View {
        NavigationStack {
            TabView(selection: $step) { ForEach(Step.allCases) { page($0).tag($0) } }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .clipShape(Rectangle())
                .safeAreaInset(edge: .bottom, spacing: 0) { buttons }
                .background(Color.paper)
                .navigationTitle("How it works")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { if !isLast { ToolbarItem(placement: .cancellationAction) { Button("Skip") { dismiss() }.accessibilityIdentifier("skip") } } }
        }
        .onChange(of: model.scanner.order.count, initial: true) { if photos.count < 9 { photos = Array(model.scanner.order.prefix(9)) } }
        .onDisappear { model.saved.knowsHow = true; model.save() }
    }

    private func page(_ one: Step) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                picture(one).frame(maxWidth: 360).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text(one.title).font(.wall).accessibilityAddTraits(.isHeader)
                    Text(one.text).foregroundStyle(Color.quiet)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Color.ink)
            .frame(maxWidth: 560, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Pictures

    @ViewBuilder
    private func picture(_ one: Step) -> some View {
        switch one {
        case .pick: grid(6, columns: 3) { i in
            if let n = [1: 1, 3: 2][i] {
                Rectangle().strokeBorder(Color.ink, lineWidth: 3)
                badge("\(n)")
            }
        }
        case .match: grid(6, columns: 3, aspect: 0.8) { i in number(i) }
        case .tune:
            VStack(spacing: 0) {
                HStack(spacing: 2) { tile(0, 0.8); tile(1, 0.8).overlay { Rectangle().strokeBorder(Kit.signal, lineWidth: 2) }; tile(2, 0.8) }
                HStack(spacing: 0) {
                    ForEach([("arrow.triangle.2.circlepath", "Swap"), ("crop", "Crop"), ("camera.filters", "Style"), ("trash", "Remove")], id: \.1) { ActionLabel(title: $1, symbol: $0) }
                }
                .padding(.vertical, 8)
            }
            .background(Kit.stage)
        case .post:
            VStack(alignment: .leading, spacing: 16) {
                line("square.and.arrow.down", "Save to Photos, in an album called Curator")
                line("square.and.arrow.up", "Share with another app")
                line("text.quote", "Caption, ready to copy")
                line("music.note", "Songs that suit the photos")
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.ink.opacity(0.07), in: .rect(cornerRadius: 4))
        case .plan: grid(9, columns: 3, aspect: 0.9) { i in
            if i < 3 { Text(i == 2 ? "Next" : "Planned").font(.caption2.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 3).background(.black.opacity(0.6)).padding(6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading) }
        }
        }
    }

    private func grid<Mark: View>(_ count: Int, columns: Int, aspect: CGFloat = 1, @ViewBuilder mark: @escaping (Int) -> Mark) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: columns), spacing: 2) {
            ForEach(0..<count, id: \.self) { i in tile(i, aspect).overlay { mark(i) } }
        }
    }

    /// One of their photos, or a plain color while there are none.
    private func tile(_ i: Int, _ aspect: CGFloat) -> some View {
        Color(Lab(l: 0.5 + Float(i % 3) * 0.12, a: 0.05 - Float(i) * 0.012, b: 0.05 - Float(i % 4) * 0.02))
            .aspectRatio(aspect, contentMode: .fit)
            .overlay { if photos.indices.contains(i) { Photo(id: photos[i], side: 300) } }
            .clipped()
    }

    private func badge(_ text: String) -> some View {
        Text(text).font(.footnote.weight(.semibold)).foregroundStyle(Color.paper).frame(width: 26, height: 26).background(Color.ink, in: .circle).padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }

    private func number(_ i: Int) -> some View {
        Text(String(format: "%02d", i + 1)).font(.caption.monospaced()).foregroundStyle(.white).padding(4).background(.black.opacity(0.6))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) { Image(systemName: symbol).frame(width: 28); Text(text) }
    }

    // MARK: Buttons

    private var buttons: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) { ForEach(Step.allCases) { Rectangle().fill(Color.ink.opacity($0 == step ? 1 : 0.2)).frame(width: 20, height: 4) } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
            Button(isLast ? "Pick some photos" : "Next") {
                if let next = Step(rawValue: step.rawValue + 1) { withAnimation(still ? nil : .easeInOut(duration: 0.25)) { step = next } } else { dismiss(); model.go(to: .allPhotos) }
            }
            .buttonStyle(BigButton())
            .accessibilityIdentifier("next")
            if isLast { Button("Look around first") { dismiss() }.font(.subheadline.weight(.medium)).frame(minHeight: 44).accessibilityIdentifier("lookAround") }
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 20).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Color.paper)
    }
}
