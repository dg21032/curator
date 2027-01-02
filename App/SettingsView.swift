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
    @State private var isDeleting = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { model.isAskingVibe = true } label: {
                        HStack(spacing: 14) {
                            HStack(spacing: 6) { ForEach(model.vibe?.feelings ?? []) { Image(systemName: $0.symbol) } }.font(.title3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(model.vibe?.title ?? "Set your vibe").font(.body.weight(.medium)).foregroundStyle(Color.ink)
                                Text(model.vibe == nil ? "What should your posts feel like?" : "Every new set leans this way").font(.subheadline).foregroundStyle(Color.quiet)
                            }
                            Spacer(minLength: 0)
                            Text(model.vibe == nil ? "Choose" : "Change").font(.subheadline.weight(.medium))
                        }
                        .frame(minHeight: 52).contentShape(.rect)
                    }
                    .accessibilityIdentifier("vibe")
                } header: { Text("Vibe") }
                Section { Button { model.help = .init() } label: { Label("How Curator works", systemImage: "questionmark.circle").foregroundStyle(Color.ink) }.accessibilityIdentifier("how") }
                Section("Plan") {
                    if pro.isPro {
                        LabeledContent("Curator Pro", value: "On")
                        Link("Manage subscription", destination: Links.subscriptions)
                    } else {
                        LabeledContent("Free", value: "\(model.setsLeft ?? 0) of 3 left to save this week")
                        Button("See Curator Pro") { model.paywall = .look }.accessibilityIdentifier("seePro")
                    }
                }
                Section {
                    LabeledContent("Access", value: model.access == .full ? "All photos" : "Only some")
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("Photos read", value: "\(model.scanner.judged.formatted()) of \(model.scanner.total.formatted())")
                        if model.scanner.isScanning { ProgressView(value: Double(model.scanner.judged), total: Double(max(model.scanner.total, 1))) }
                    }
                    if let last = model.scanner.report { LabeledContent("Last time", value: Self.why(last)) }
                    if model.scanner.canFinishInBackground { Button("Finish while I do something else") { model.scanner.finishInBackground() } }
                    if model.access == .limited { Button("Add more photos") { Library.askForMore() } }
                    Button("Change access") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
                    if !model.saved.never.isEmpty {
                        Button("Suggest \(model.saved.never.count) turned-down photos again") { model.saved.never = []; model.save() }
                    }
                } header: { Text("Photos") } footer: {
                    Text("Photos are looked at on this iPhone and never uploaded. Song ideas come from Apple over the internet, and only an artist's name and your country are sent. The rest of a scan also runs while your iPhone charges.")
                }
                if People.isSupported, People.shared.isOn {
                    Section {
                        Button("Delete faces and names", role: .destructive) { isDeleting = true }
                            .confirmationDialog("Delete all faces and names?", isPresented: $isDeleting, titleVisibility: .visible) { Button("Delete", role: .destructive) { Task { await People.shared.turnOff() } } } message: { Text("The names you added can't be brought back.") }
                    } header: { Text("People") } footer: { Text("Turns off face grouping and deletes everything it kept. Your photos stay.") }
                }
                Section {
                    Link("Support", destination: Links.support)
                    Link("Privacy policy", destination: Links.privacy)
                    Link("Terms of use", destination: Links.terms)
                    NavigationLink("Licenses") { LicensesView() }
                    LabeledContent("Version", value: "\(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.paper)
            .navigationTitle("Profile")
        }
    }

    /// What the last scan had to read, and why.
    private static func why(_ r: Scanner.Report) -> String {
        let parts = [(r.new, "new"), (r.edited, "edited"), (r.unfinished, "unfinished"), (r.updated, "after an update"), (r.retried, "tried again")]
        return parts.filter { $0.0 > 0 }.map { "\($0.0.formatted()) \($0.1)" }.joined(separator: ", ")
    }

    private func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
}

/// Work by others that Curator is built on, with the notices their licenses ask for.
private struct LicensesView: View {
    var body: some View {
        List {
            Section("TinyCLIP") {
                Link("Microsoft, MIT License", destination: URL(string: "https://github.com/microsoft/Cream/tree/main/TinyCLIP")!)
                Text("Matches photos to words. Converted to Core ML.").font(.subheadline)
                Text(Self.mit).font(.footnote).foregroundStyle(Color.quiet)
            }
            Section("GeoNames") {
                Link("geonames.org", destination: URL(string: "https://www.geonames.org")!)
                Link("Creative Commons Attribution 4.0", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
                Text("Place names. Shortened to larger towns, and stored in a smaller format.").font(.subheadline)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.paper)
        .navigationTitle("Licenses")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static let mit = """
    MIT License

    Copyright (c) Microsoft Corporation.

    Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
    """
}
