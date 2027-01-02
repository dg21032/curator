import AppIntents
import Observation

/// Words that came from Siri or Shortcuts, until the New set page takes them.
@MainActor
@Observable
final class Inbox {
    static let shared = Inbox()
    var words: String?
}

struct MakeSetIntent: AppIntent {
    static let title: LocalizedStringResource = "Make a Set"
    static let description = IntentDescription("Opens Curator with a description filled in, such as last weekend or dog in the snow.")
    static let openAppWhenRun = true

    @Parameter(title: "Description", requestValueDialog: "What should be in it?")
    var words: String

    @MainActor
    func perform() async throws -> some IntentResult {
        Inbox.shared.words = words
        return .result()
    }
}

struct CuratorShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: MakeSetIntent(), phrases: ["Make a set in \(.applicationName)", "Make a set with \(.applicationName)", "Find photos that go together in \(.applicationName)"], shortTitle: "Make a Set", systemImageName: "square.stack")
    }
}
