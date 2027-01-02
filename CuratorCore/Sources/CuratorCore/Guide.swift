import Foundation

/// One thing Curator can do, or one question about it. It's plain data, so the guide and every help button read the same text.
public struct GuideTopic: Identifiable, Hashable, Sendable {
    /// A word the app uses, and what it means.
    public struct Term: Hashable, Sendable {
        public var word: String
        public var meaning: String
    }

    /// Where "Show me" goes.
    public enum Place: String, CaseIterable, Sendable {
        case browse, allPhotos, describe, arrange, crop, style, caption, songs, feed, vibe, profile, pro

        public var label: String {
            switch self {
            case .browse: "Open Browse"
            case .allPhotos: "Open all photos"
            case .describe: "Describe a set"
            case .arrange: "Show me in my newest set"
            case .crop: "Show me Crop"
            case .style: "Show me Style"
            case .caption: "Show me Caption"
            case .songs: "Show me Songs"
            case .feed: "Open Feed"
            case .vibe: "Set my vibe"
            case .profile: "Open Profile"
            case .pro: "See Curator Pro"
            }
        }
        /// These open the newest set, so there has to be one.
        public var needsSet: Bool { [.arrange, .crop, .style, .caption, .songs].contains(self) }
    }

    public let id: String
    public var symbol: String
    public var title: String
    public var text: String
    public var steps: [String] = []
    public var terms: [Term] = []
    public var place: Place?

    /// Every word typed must be somewhere in the topic.
    public func matches(_ search: String) -> Bool {
        let all = ([title, text] + steps + terms.flatMap { [$0.word, $0.meaning] }).joined(separator: " ").lowercased()
        return search.lowercased().split(whereSeparator: \.isWhitespace).allSatisfy { all.contains($0) }
    }
}

public struct GuideSection: Identifiable, Sendable {
    public var title: String
    public var topics: [GuideTopic]
    public var id: String { title }
}

public enum Guide {
    public static func topic(_ id: String) -> GuideTopic? { sections.lazy.flatMap(\.topics).first { $0.id == id } }

    public static func sections(matching search: String) -> [GuideSection] {
        sections.compactMap { section in
            let found = section.topics.filter { $0.matches(search) }
            return found.isEmpty ? nil : GuideSection(title: section.title, topics: found)
        }
    }

    public static let sections: [GuideSection] = [
        GuideSection(title: "Make a set", topics: [
            GuideTopic(id: "pick", symbol: "hand.tap", title: "Start from photos you like",
                text: "Open a trip, a person, an album or All photos in Browse, and tap the photos the set should have.",
                steps: ["With 1 to 6 chosen, Make a set around these keeps them and adds photos that match, from the same place you opened.",
                        "With \(SetBuilder.smallest) or more, Only these makes a set of just your picks. Above 6, that's always what happens.",
                        "With none chosen, Curator picks everything.",
                        "Touch and hold a photo to see it bigger.",
                        "More options has the kind of match, the number of photos and the shape."], place: .allPhotos),
            GuideTopic(id: "words", symbol: "magnifyingglass", title: "Describe a set",
                text: "Type what you're after, and Curator looks for photos that show it. You can combine words.",
                steps: ["A line under the box says what Curator understood.",
                        "If too few photos clearly show it, you can use the closest ones."],
                terms: [.init(word: "Things", meaning: "“dog in the snow”, “coffee”, “waterfall”"),
                        .init(word: "Places", meaning: "“rainy France”, “Lisbon”. The photos need a location."),
                        .init(word: "Times", meaning: "“last weekend”, “summer 2025”"),
                        .init(word: "Colors and light", meaning: "“black and white”, “blue”"),
                        .init(word: "Leaving out", meaning: "“beach without people”")], place: .describe),
            GuideTopic(id: "kinds", symbol: "paintpalette", title: "What they share",
                text: "The kind of match decides what makes photos belong together.",
                terms: [.init(word: "Best match", meaning: "A mix of color, edit and what's in the photos. Good for most sets."),
                        .init(word: "Story", meaning: "A trip or a month in order, with something from each part. The photos don't have to look alike."),
                        .init(word: "Same colors", meaning: "The same palette, whatever they show."),
                        .init(word: "Same filter", meaning: "The same tones and contrast, as if edited the same way."),
                        .init(word: "Same subject", meaning: "The same kind of thing or place."),
                        .init(word: "One day", meaning: "The best shots of one day or weekend.")], place: .describe),
            GuideTopic(id: "ready", symbol: "sparkles", title: "Ready for you",
                text: "Sets Curator makes by itself once a week, in Browse.",
                steps: ["Open one to look at it and change it. Save moves it to Sets.",
                        "Show others looks through your whole library for different ones.",
                        "The × removes one you don't want."], place: .browse),
            GuideTopic(id: "people", symbol: "person.2", title: "People, trips and places",
                text: "Curator sorts your photos in more ways than your albums do.",
                steps: ["Trips and places come from the dates and locations in your photos. See all opens the whole list.",
                        "For people, tap Find people in Browse. It's off until you do.",
                        "Apple doesn't share the names from Photos, so open a person and tap Add name.",
                        "You can delete all faces and names in Profile."], place: .browse),
            GuideTopic(id: "vibe", symbol: "moon.stars", title: "Your vibe",
                text: "The feeling you want from all your posts. Pick up to 3, use your own words, or both.",
                steps: ["New sets, swaps, songs and captions lean toward it. Photos that don't fit are never hidden.",
                        "Style gets a My vibe look.",
                        "To leave it out of one set, turn off Fit my vibe under Options when you make it."], place: .vibe),
        ]),
        GuideSection(title: "Keep or delete", topics: [
            GuideTopic(id: "save", symbol: "checkmark", title: "Save a set",
                text: "A new set isn't kept until you save it, so trying things leaves nothing behind.",
                steps: ["Tap the checkmark, or go back and choose Save or Discard.",
                        "Exporting a set, planning it or marking it as posted saves it, too.",
                        "After that, changes are saved as you make them. Undo takes them back.",
                        "If iOS closes Curator before you choose, the set waits under Not saved yet."]),
            GuideTopic(id: "delete", symbol: "trash", title: "Delete sets",
                text: "Deleting a set never deletes your photos.",
                steps: ["For one, touch and hold it in Sets and tap Delete.",
                        "For several, tap the Select button in Sets, choose them, then Delete.",
                        "Undo shows for a few seconds.",
                        "Without a posted set, its photos can be suggested again."]),
        ]),
        GuideSection(title: "Change a set", topics: [
            GuideTopic(id: "arrange", symbol: "square.grid.2x2", title: "Arrange",
                text: "The order here is the order your photos are saved in.",
                steps: ["Drag a photo to move it. Drag it down to take it out.",
                        "Tap a photo to open it big. Swipe for the next one, and double-tap or pinch to zoom.",
                        "With a photo open, buttons do the same as dragging: Earlier, Later, Swap and Remove.",
                        "Best order and Order by date are in the … menu."], place: .arrange),
            GuideTopic(id: "swap", symbol: "arrow.triangle.2.circlepath", title: "Swap or add a photo",
                text: "Also fits shows photos that go with the rest of the set.",
                steps: ["Tap a photo, tap Swap, then tap the one you want instead.",
                        "Add photos puts in more, up to 20.",
                        "The plus button next to Also fits takes any photo from your library."], place: .arrange),
            GuideTopic(id: "another", symbol: "arrow.clockwise", title: "Try another",
                text: "Brings different photos for the same request. Use it when the whole set isn't right.",
                steps: ["Undo brings the last ones back.",
                        "Your style stays. Crops and styles of single photos don't.",
                        "It's off for sets you marked as posted."], place: .arrange),
            GuideTopic(id: "select", symbol: "checkmark.circle", title: "Change several at once",
                text: "Tap Select, then tap photos or slide across them.",
                steps: ["To start and To end move them together.",
                        "Style changes only the ones you chose.",
                        "New set starts another set from up to 6 of them."], place: .arrange),
            GuideTopic(id: "crop", symbol: "crop", title: "Crop",
                text: "Each photo is cropped around its subject. You can change that.",
                steps: ["Drag to move the photo, and pinch or use the buttons to zoom. Reset goes back.",
                        "The shape is for the whole set."],
                terms: [.init(word: "Original", meaning: "Every photo keeps its own shape."),
                        .init(word: "4:5", meaning: "Tall, the usual shape for a post."),
                        .init(word: "3:4", meaning: "A little taller, like most iPhone photos."),
                        .init(word: "1:1", meaning: "Square."),
                        .init(word: "9:16", meaning: "The whole screen, for stories.")], place: .crop),
            GuideTopic(id: "style", symbol: "camera.filters", title: "Style",
                text: "Looks and adjustments for the whole set. Tap a photo first to change only that one.",
                steps: ["Show original compares it with the unedited photo.",
                        "Same as the rest removes a photo's own style. Include does that for all of them."],
                terms: [.init(word: "Looks", meaning: "Ready-made styles to start from."),
                        .init(word: "Copy look", meaning: "Gives the other photos the light and color of one you choose. Trying it is free, and exporting it is part of Pro."),
                        .init(word: "Warmth", meaning: "Cooler to the left, warmer to the right."),
                        .init(word: "Contrast", meaning: "Softer to the left, punchier to the right."),
                        .init(word: "Fade", meaning: "Lifts the blacks, like an old print."),
                        .init(word: "Color", meaning: "All the way left is black and white.")], place: .style),
        ]),
        GuideSection(title: "Post it", topics: [
            GuideTopic(id: "export", symbol: "square.and.arrow.up", title: "Export",
                text: "Save to Photos puts finished copies in an album called Curator, in order. Share sends them to another app.",
                steps: ["Your crops and style are in the copies. The original photos don't change.",
                        "In the app you post with, pick the photos from the Curator album in the same order.",
                        "Mark as posted keeps those photos out of new sets, and adds the set to your feed."], place: .arrange),
            GuideTopic(id: "caption", symbol: "text.quote", title: "Caption",
                text: "Write a caption and keep it with the set. Copy it from Export when you post.",
                steps: ["Suggest some writes ideas on your iPhone. It's part of Pro and needs Apple Intelligence."], place: .caption),
            GuideTopic(id: "songs", symbol: "music.note", title: "Songs",
                text: "Songs that suit the mood of the photos. Tap one to hear a preview.",
                steps: ["The arrow opens it in Apple Music.",
                        "Exported photos have no sound. Add the song in the app you post with.",
                        "More songs brings different ones."], place: .songs),
            GuideTopic(id: "feed", symbol: "square.grid.3x3", title: "Plan your feed",
                text: "See how the next sets look above your last posts, before you post them.",
                steps: ["Choose your last posts from your photos. Curator can't read your profile in other apps.",
                        "Add sets to the plan. The one marked Next goes up first.",
                        "Hold and drag to change the order, or tap Best order.",
                        "Remind me to post sends a notification on the day and time you choose."], place: .feed),
            GuideTopic(id: "labels", symbol: "tag", title: "Working on, Planned, Posted",
                text: "Sets are grouped by how far along they are.",
                terms: [.init(word: "Working on", meaning: "Saved, and not in your plan."),
                        .init(word: "Planned", meaning: "Waiting in your feed plan."),
                        .init(word: "Posted", meaning: "Marked as posted. Its photos aren't suggested again.")]),
            GuideTopic(id: "siri", symbol: "mic", title: "Siri and Shortcuts",
                text: "Say “Make a set in Curator”, then say what should be in it. Make a Set is also an action in the Shortcuts app.")
        ]),
        GuideSection(title: "Questions", topics: [
            GuideTopic(id: "q-wrong", symbol: "questionmark", title: "Why are there photos I don't like?",
                text: "Curator can tell what matches, but not which photos you like best. You can steer it.",
                steps: ["Start from photos you like instead of letting Curator pick.",
                        "Swap one photo, or use Try another for all of them.",
                        "Open a photo, tap More, then Never suggest it. Profile can bring those back."], place: .allPhotos),
            GuideTopic(id: "q-words", symbol: "questionmark", title: "Why didn't my words find anything?",
                text: "Usually because few photos clearly show it, or Curator hasn't read them all yet.",
                steps: ["Use fewer or plainer words.",
                        "A place only works for photos that have a location.",
                        "Curator understands English for now.",
                        "Profile shows how many photos have been read."], place: .profile),
            GuideTopic(id: "q-small", symbol: "questionmark", title: "Why is my set smaller than I asked for?",
                text: "Curator leaves a spot empty rather than add a photo that doesn't match. Use Add photos to fill it, or try Story, where photos don't have to look alike."),
            GuideTopic(id: "q-reading", symbol: "questionmark", title: "Why is it reading my photos?",
                text: "Curator looks at each photo once for its colors, edit and subject. After that it only reads new and edited ones.",
                steps: ["You can make sets while it reads.",
                        "It continues overnight while your iPhone charges.",
                        "An update can add a one-time read. Profile shows what was read last time, and why."], place: .profile),
            GuideTopic(id: "q-blurry", symbol: "questionmark", title: "Why are some photos blurry or plain color?",
                text: "The full photo is still in iCloud. Your iPhone's small copy shows first, and the sharp one replaces it. Check your connection if it stays that way."),
            GuideTopic(id: "q-missing", symbol: "questionmark", title: "Why is a photo missing?",
                text: "Curator uses photos only, so videos and screenshots are left out.",
                steps: ["With access to only some photos, it sees just those. You can change that in Profile.",
                        "Photos in posted sets, and ones you turned down, aren't suggested. You can still add them by hand."], place: .profile),
            GuideTopic(id: "q-original", symbol: "questionmark", title: "Does it change my original photos?",
                text: "No. Crops and styles are only in the copies you export. Deleting a set doesn't delete its photos."),
            GuideTopic(id: "q-private", symbol: "questionmark", title: "Are my photos uploaded?",
                text: "No. Photos are read and edited on your iPhone, and there's no account. To suggest songs, Curator sends an artist's name and your country to Apple."),
            GuideTopic(id: "q-post", symbol: "questionmark", title: "Can Curator post for me?",
                text: "No. It saves or shares the finished photos, and you post them in the app you like."),
            GuideTopic(id: "q-free", symbol: "questionmark", title: "What's free, and what's Pro?",
                text: "Making and editing sets is free, as often as you like. The free plan saves or shares \(WeeklySets.free) sets a week.",
                steps: ["Exporting the same set again doesn't count. Try another brings new photos, so that does.",
                        "Pro has unlimited saves, exporting Copy look, sets that fit your feed, and caption ideas.",
                        "Cancel in iPhone Settings, under your name and Subscriptions."], place: .pro),
        ]),
    ]
}
