import CuratorCore
import SwiftUI

/// How Curator works: every function and question, with search. Opens from Profile and from the help buttons, which go to one topic.
struct GuideView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Over the New set page there's nowhere else to go.
    private let canGo: Bool
    @State private var path: [GuideTopic]
    @State private var search = ""
    @State private var isReplaying = false

    init(topic: String? = nil, canGo: Bool = true) {
        _path = State(initialValue: topic.flatMap(Guide.topic).map { [$0] } ?? [])
        self.canGo = canGo
    }

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let sections = query.isEmpty ? Guide.sections : Guide.sections(matching: query)
        NavigationStack(path: $path) {
            List {
                if query.isEmpty {
                    Section {
                        HowSteps().padding(.vertical, 6)
                        if canGo { Button { isReplaying = true } label: { Label("Take the walkthrough", systemImage: "play").frame(minHeight: 32) }.accessibilityIdentifier("walkthrough") }
                    }
                }
                if sections.isEmpty { Text("Nothing found. Try a word you see in the app, such as Swap or Story.").foregroundStyle(Color.quiet) }
                ForEach(sections) { section in
                    Section(section.title) {
                        ForEach(section.topics) { topic in
                            NavigationLink(value: topic) { Label(topic.title, systemImage: topic.symbol).frame(minHeight: 32) }
                                .accessibilityIdentifier("topic-\(topic.id)")
                        }
                    }
                }
            }
            .foregroundStyle(Color.ink)
            .scrollContentBackground(.hidden)
            .background(Color.paper)
            .navigationTitle("How Curator works")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Search")
            .navigationDestination(for: GuideTopic.self) { topic in TopicView(topic: topic, go: canGo ? { model.go(to: $0) } : nil) { dismiss() } }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .sheet(isPresented: $isReplaying) { WalkthroughView() }
    }
}

private struct TopicView: View {
    @Environment(AppModel.self) private var model
    let topic: GuideTopic
    let go: ((GuideTopic.Place) -> Void)?
    let close: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(topic.text)
                if !topic.terms.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(topic.terms, id: \.self) { term in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(term.word).fontWeight(.semibold)
                                Text(term.meaning).foregroundStyle(Color.quiet)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                if !topic.steps.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(topic.steps, id: \.self) { step in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Rectangle().fill(Color.ink).frame(width: 6, height: 6).accessibilityHidden(true)
                                Text(step)
                            }
                        }
                    }
                }
                if let place = topic.place, let go, !place.needsSet || !model.saved.sets.isEmpty {
                    Button(place.label) { go(place) }.buttonStyle(BigButton()).accessibilityIdentifier("showMe")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 560, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Color.ink)
        .background(Color.paper)
        .navigationTitle(topic.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { close() } } }
    }
}

/// The whole loop, a line for each step.
struct HowSteps: View {
    private static let steps: [(symbol: String, title: String, detail: String)] = [
        ("photo.on.rectangle.angled", "Browse", "Open a trip, a person, an album or all your photos."),
        ("hand.tap", "Pick", "Tap a few you like, or none. Curator finds what goes with them."),
        ("slider.horizontal.3", "Tune", "Swap, reorder, crop and style. Try another brings different photos."),
        ("square.and.arrow.up", "Post", "Export saves them in order. Plan the next ones in Feed."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(Self.steps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: step.symbol).font(.title3).frame(width: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(i + 1). \(step.title)").font(.body.weight(.semibold))
                        Text(step.detail).font(.subheadline).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
