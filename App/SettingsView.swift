import PhotosUI
import SwiftUI

enum Links {
    static let privacy = URL(string: "https://github.com/dg21032/curator/blob/main/PRIVACY.md")!
    static let support = URL(string: "https://github.com/dg21032/curator/blob/main/SUPPORT.md")!
    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static let subscriptions = URL(string: "https://apps.apple.com/account/subscriptions")!
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(ProStore.self) private var pro
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Form {
                Section("Plan") {
                    if pro.isPro {
                        LabeledContent("Curator Pro", value: "On")
                        Link("Manage subscription", destination: Links.subscriptions)
                    } else {
                        LabeledContent("Free", value: "\(model.setsLeft ?? 0) sets left this week")
                        Button("See Curator Pro") { model.paywall = .look }.accessibilityIdentifier("seePro")
                    }
                }
                Section {
                    LabeledContent("Access", value: model.access == .full ? "All photos" : "Only some")
                    LabeledContent("Looked at", value: "\(model.measured.formatted()) of \(model.total.formatted())")
                    if model.access == .limited { Button("Add more photos") { addPhotos() } }
                    Button("Change access") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                    if !model.saved.never.isEmpty {
                        Button("Suggest \(model.saved.never.count) turned-down photos again") { model.saved.never = []; model.save() }
                    }
                } header: { Text("Photos") } footer: {
                    Text("Photos are looked at on this iPhone and never uploaded. Only song searches use the internet, and they send an artist's name.")
                }
                Section {
                    Link("Support", destination: Links.support)
                    Link("Privacy policy", destination: Links.privacy)
                    Link("Terms of use", destination: Links.terms)
                    LabeledContent("Version", value: "\(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.paper)
            .navigationTitle("Settings")
        }
    }

    private func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }

    private func addPhotos() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let top = scene?.keyWindow?.rootViewController else { return }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top) { _ in Task { @MainActor in model.read() } }
    }
}
