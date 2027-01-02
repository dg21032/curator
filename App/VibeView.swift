import CuratorCore
import SwiftUI

extension Feeling {
    var symbol: String {
        switch self {
        case .calm: "water.waves"
        case .cozy: "cup.and.saucer"
        case .dreamy: "cloud"
        case .moody: "moon"
        case .bold: "bolt"
        case .playful: "balloon.2"
        case .nostalgic: "film"
        case .minimal: "square"
        case .romantic: "heart"
        case .adventurous: "mountain.2"
        case .polished: "diamond"
        case .candid: "face.smiling"
        }
    }
}

/// Where somebody says what their posts should feel like, and sees at once which of their photos already do.
struct VibeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The first time, there's a way past it.
    var isFirst = false
    @State private var vibe = Vibe()
    @State private var examples: [String] = []
    @FocusState private var isTyping: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("What should your posts feel like?").font(.wall).fixedSize(horizontal: false, vertical: true)
                        Text("Every set leans this way. Pick up to \(Vibe.most), say it in your own words, or both.").foregroundStyle(Color.quiet)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 240 : 150), spacing: 10)], spacing: 10) { ForEach(Feeling.allCases) { tile($0) } }
                    TextField("In your own words, like “slow mornings by the sea”", text: $vibe.words, axis: .vertical)
                        .lineLimit(1...3).submitLabel(.done).focused($isTyping)
                        .onChange(of: vibe.words) { _, new in if new.contains("\n") { vibe.words = new.replacingOccurrences(of: "\n", with: ""); isTyping = false } }
                        .padding(14).background(Color.ink.opacity(0.07), in: .rect(cornerRadius: 4))
                        .accessibilityIdentifier("vibeWords")
                    if !vibe.isEmpty, !examples.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Closest in your library").font(.wallSmall).accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                                ForEach(examples, id: \.self) { id in Color.clear.aspectRatio(0.8, contentMode: .fit).overlay { Photo(id: id, format: .portrait, side: 300) }.clipped() }
                            }
                        }
                        .accessibilityIdentifier("vibeExamples")
                    }
                }
                .padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.paper)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(isFirst ? "Not now" : "Cancel") { if isFirst { model.setVibe(Vibe()) }; dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button(vibe.isEmpty && !isFirst ? "Use no vibe" : "Set my vibe") { model.setVibe(vibe); dismiss() }
                    .buttonStyle(BigButton()).disabled(isFirst && vibe.isEmpty).accessibilityIdentifier("setVibe")
                    .frame(maxWidth: 600).frame(maxWidth: .infinity).padding(.horizontal, 20).padding(.vertical, 10).background(.bar)
            }
            .onAppear { vibe = model.saved.vibe ?? Vibe() }
            .task(id: vibe) {
                try? await Task.sleep(for: .seconds(0.5)) // while somebody types or taps through
                guard !Task.isCancelled else { return }
                let found = await model.closest(to: vibe, count: 6)
                if !Task.isCancelled { withAnimation { examples = found } }
            }
            .sensoryFeedback(.selection, trigger: vibe.feelings)
        }
    }

    private func tile(_ one: Feeling) -> some View {
        let isOn = vibe.feelings.contains(one), isFull = vibe.feelings.count >= Vibe.most
        return Button { if isOn { vibe.feelings.removeAll { $0 == one } } else if !isFull { vibe.feelings.append(one) } } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: one.symbol).font(.title3).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(one.title).font(.body.weight(.medium))
                    Text(one.detail).font(.footnote).opacity(0.75).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
            .foregroundStyle(isOn ? Color.paper : Color.ink)
            .background(isOn ? Color.ink : Color.ink.opacity(0.07), in: .rect(cornerRadius: 4))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(isFull && !isOn ? 0.4 : 1)
        .accessibilityLabel("\(one.title). \(one.detail)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("feeling-\(one.rawValue)")
    }
}
