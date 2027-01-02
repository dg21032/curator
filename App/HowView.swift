import SwiftUI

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

/// How to use Curator, always there in Profile.
struct HowView: View {
    private static let tips: [(String, [(String, String)])] = [
        ("Browse", [
            ("Tap photos", "Choose the ones the set should have. Hold one to see it bigger."),
            ("Make a set", "Curator adds photos that match, from the same album or trip."),
            ("Only these", "With 3 or more chosen, makes a set of just those."),
            ("Describe a set", "Type something like “dog in the snow” or “last weekend”."),
        ]),
        ("In a set", [
            ("Tap a photo", "Opens it big. Swipe for the next one, double-tap to zoom."),
            ("Drag a photo", "Moves it. Drag it down to take it out."),
            ("Swap", "Shows other photos that fit. Tap one to trade places."),
            ("Select", "Tap or slide across several, then move, style or remove them together."),
            ("Try another", "Other photos for the same request. Undo brings the last ones back."),
            ("Style", "Changes every photo. Open one first to change only that one."),
        ]),
        ("Posting", [
            ("Export", "Saves the photos in order to your Curator album, or shares them."),
            ("Caption and Songs", "Words and music that suit the photos."),
            ("Feed", "Shows planned sets above your last posts, the way a profile does."),
            ("Mark as posted", "Keeps those photos out of new sets."),
        ]),
        ("Your vibe", [
            ("Choose a feeling", "New sets, swaps, songs and captions lean toward it. Change it any time in Profile."),
        ]),
    ]

    var body: some View {
        Form {
            Section { HowSteps().padding(.vertical, 6) }
            ForEach(Self.tips, id: \.0) { title, lines in
                Section(title) {
                    ForEach(lines, id: \.0) { name, detail in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).font(.body.weight(.medium))
                            Text(detail).font(.subheadline).foregroundStyle(Color.quiet)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.paper)
        .navigationTitle("How Curator works")
        .navigationBarTitleDisplayMode(.inline)
    }
}
