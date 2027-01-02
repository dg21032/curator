import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.openURL) private var openURL
    @State private var isSorted = false
    @State private var room = Room()

    var body: some View {
        Group {
            if room.isWide {
                Panes {
                    SortingTiles(isSorted: isSorted || still).padding(24)
                } secondary: {
                    ScrollView { words.padding(24) }.scrollBounceBehavior(.basedOnSize).safeAreaInset(edge: .bottom) { button }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 32) {
                        SortingTiles(isSorted: isSorted || still).frame(height: 300)
                        words
                    }
                    .padding(24)
                }
                .scrollBounceBehavior(.basedOnSize)
                .safeAreaInset(edge: .bottom) { button }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .measures($room)
        .background(Color.paper)
        .task {
            guard !still else { return }
            try? await Task.sleep(for: .seconds(0.7))
            withAnimation(.spring(duration: 1.3, bounce: 0.12)) { isSorted = true }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Find the sets already in your camera roll").font(.wallLarge).fixedSize(horizontal: false, vertical: true)
            Text("Curator groups your photos by color, edit and subject, and puts them in an order worth posting.")
                .font(.title3).foregroundStyle(Color.quiet)
            Label("It all happens on this iPhone. Your photos are never uploaded.", systemImage: "lock")
                .font(.subheadline).foregroundStyle(Color.quiet)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var button: some View {
        VStack(spacing: 10) {
            if model.access == .denied {
                Text("Photo access is off for Curator.").font(.subheadline)
                Button("Turn it on in Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }.buttonStyle(BigButton())
            } else {
                Button("Choose photo access") { Task { await model.askForAccess() } }.buttonStyle(BigButton())
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(Color.paper)
    }
}
