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
                    LabeledContent("Colors read", value: "\(model.scanner.looked.formatted()) of \(model.scanner.total.formatted())")
                    LabeledContent("Looked at closely", value: "\(model.scanner.judged.formatted()) of \(model.scanner.total.formatted())")
                    LabeledContent("With a location", value: model.scanner.spots.count.formatted())
                    if model.scanner.lookRate > 0 {
                        LabeledContent("Speed", value: "\(speed(model.scanner.lookRate)) colors, \(speed(model.scanner.judgeRate)) closely, each second")
                    }
                    if model.scanner.canFinishInBackground { Button("Finish while I do something else") { model.scanner.finishInBackground() } }
                    if model.access == .limited { Button("Add more photos") { addPhotos() } }
                    Button("Change access") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                    if !model.saved.never.isEmpty {
                        Button("Suggest \(model.saved.never.count) turned-down photos again") { model.saved.never = []; model.save() }
                    }
                } header: { Text("Photos") } footer: {
                    Text("Photos are looked at on this iPhone and never uploaded. Only song searches use the internet, and they send an artist's name. The rest of a scan also runs while your iPhone charges.")
                }
                if People.isSupported, People.shared.isOn {
                    Section {
                        Button("Delete faces and names", role: .destructive) { Task { await People.shared.turnOff() } }
                    } header: { Text("People") } footer: { Text("Turns off face grouping and deletes everything it kept. Your photos stay.") }
                }
                Section {
                    Link("Support", destination: Links.support)
                    Link("Privacy policy", destination: Links.privacy)
                    Link("Terms of use", destination: Links.terms)
                    Link("Place names from GeoNames (CC BY 4.0)", destination: URL(string: "https://www.geonames.org")!)
                    Link("Photo and word matching by TinyCLIP (MIT)", destination: URL(string: "https://github.com/microsoft/Cream/tree/main/TinyCLIP")!)
                    LabeledContent("Version", value: "\(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.paper)
            .navigationTitle("Settings")
        }
    }

    private func speed(_ rate: Double) -> String { rate > 0 ? rate.formatted(.number.precision(.fractionLength(rate < 10 ? 1 : 0))) : "–" }
    private func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }

    private func addPhotos() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let top = scene?.keyWindow?.rootViewController else { return }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top) { _ in Task { @MainActor in model.scanner.start() } }
    }
}
