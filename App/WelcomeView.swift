import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.openURL) private var openURL
    @State private var isSorted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SortingTiles(isSorted: isSorted || still)
                    .frame(height: 300)
                    .padding(.bottom, 12)
                Text("Find the sets already in your camera roll").font(.wallLarge).fixedSize(horizontal: false, vertical: true)
                Text("Curator groups your photos by color, edit and subject, and puts them in an order worth posting.")
                    .font(.title3).foregroundStyle(.secondary)
                Label("It all happens on this iPhone. Your photos are never uploaded.", systemImage: "lock")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                if model.access == .denied {
                    Text("Photo access is off for Curator.").font(.subheadline)
                    Button("Turn it on in Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }.buttonStyle(BigButton())
                } else {
                    Button("Choose photo access") { Task { await model.askForAccess() } }.buttonStyle(BigButton())
                }
            }
            .frame(maxWidth: 512).frame(maxWidth: .infinity)
            .padding(.horizontal, 24).padding(.vertical, 12)
            .background(Color.paper)
        }
        .background(Color.paper)
        .task {
            guard !still else { return }
            try? await Task.sleep(for: .seconds(0.7))
            withAnimation(.spring(duration: 1.3, bounce: 0.12)) { isSorted = true }
        }
    }
}
