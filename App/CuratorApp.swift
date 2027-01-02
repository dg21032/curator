import SwiftUI
import UserNotifications

@main
struct CuratorApp: App {
    @State private var model = AppModel()

    init() {
        Scanner.register()
        UNUserNotificationCenter.current().delegate = Reminders.shared // has to be there before launch ends
    }
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(model.pro)
                .tint(.ink)
        }
        .onChange(of: phase, initial: true) { _, now in
            if now == .active { model.becameActive() }
            if now == .background { model.save(); model.scanner.leave() }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.access {
            case .unknown, .denied: WelcomeView()
            case .limited, .full:
                TabView(selection: $model.tab) {
                    Tab("Sets", systemImage: "square.stack", value: AppModel.Page.sets) { SetsView() }
                    Tab("Browse", systemImage: "photo.on.rectangle.angled", value: AppModel.Page.browse) { BrowseView() }
                    Tab("Feed", systemImage: "square.grid.3x3", value: AppModel.Page.feed) { FeedView() }
                    Tab("Profile", systemImage: "person.crop.circle", value: AppModel.Page.settings) { SettingsView() }
                }
            }
        }
        .sheet(item: $model.paywall) { ProView(reason: $0) }
        .sheet(isPresented: $model.isAskingVibe) { VibeView(isFirst: model.saved.vibe == nil) }
        .onChange(of: Reminders.shared.opened) { model.openFromOutside() }
        .alert("Curator", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") {}
        } message: { Text(model.problem ?? "") }
    }
}

extension Color {
    static let paper = Color("Paper")
    static let ink = Color("Ink")
    /// For smaller and less important words, still dark enough to read easily.
    static let quiet = Color("Ink").opacity(0.7)
}
