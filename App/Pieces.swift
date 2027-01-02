import CuratorCore
import SwiftUI

/// Styles a picture away from the main thread, one at a time. When the style changes in the meantime, only the newest counts.
@MainActor
@Observable
final class Restyler {
    private(set) var picture: UIImage?
    @ObservationIgnored private var image: UIImage?
    @ObservationIgnored private var wanted: Styling?
    @ObservationIgnored private var isBusy = false

    func show(_ image: UIImage?, _ styling: Styling?) {
        self.image = image
        wanted = styling
        guard !isBusy else { return }
        isBusy = true
        Task {
            while true {
                let image = self.image, styling = wanted
                if let image, let styling, !styling.isPlain { picture = await Task.detached(priority: .userInitiated) { Renderer.preview(image, styling) }.value } else { picture = nil }
                if image === self.image, styling == wanted { break }
            }
            isBusy = false
        }
    }
}

/// One photo, cropped and edited the way it will be exported.
struct Photo: View {
    @Environment(AppModel.self) private var model
    let id: String
    var format: Format = .original
    var side: CGFloat = 600
    var styling: Styling?
    /// Where it's cropped, if somebody moved it.
    var framing: Framing?
    @State private var image: UIImage?
    @State private var styler = Restyler()
    @State private var isMissing = false
    /// A copy, because reading the model while drawing would redraw every photo for each batch of the scan.
    @State private var traits: PhotoTraits?
    @Environment(\.accessibilityReduceMotion) private var still

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 150 << 20
        return cache
    }()

    var body: some View {
        Rectangle().fill(placeholder).overlay {
            if let picture = styler.picture ?? image { Image(uiImage: picture).resizable().scaledToFill().transition(.opacity) }
            if isMissing { Image(systemName: "photo.badge.exclamationmark").foregroundStyle(Color.quiet) }
        }
        .clipped()
        .contentShape(.rect)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isImage)
        .task(id: key) { await load() }
        .onChange(of: styling) { _, new in styler.show(image, new) }
        .onChange(of: image) { _, new in styler.show(new, styling) }
    }

    /// The photo's own main color until it loads.
    private var placeholder: Color { traits?.palette.first.map { Color($0.color) } ?? .gray.opacity(0.2) }
    private var label: String {
        let what = (traits?.labels.prefix(3) ?? []).map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", ")
        let when = traits?.date?.formatted(.dateTime.month(.wide).day().year()), color = traits.flatMap { Words.leading($0.palette) }.map { Words.name(of: $0).lowercased() }
        return (["Photo" + (what.isEmpty ? "" : " of \(what)")] + [when, what.isEmpty ? color.map { "mostly \($0)" } : nil].compactMap { $0 }).joined(separator: ", ")
    }

    private var key: String { "\(id)|\(format.rawValue)|\(Int(side))" + (framing.map { "|\($0.x),\($0.y),\($0.zoom)" } ?? "") }

    private func load() async {
        // Where to crop is known once the measurements are loaded. Everything else can show right away.
        if framing == nil, format != .original { await model.scanner.load() }
        if Task.isCancelled { return }
        traits = model.traits[id]
        let place = framing ?? Framing(x: Double(traits?.focusX ?? 0.5), y: Double(traits?.focusY ?? 0.5))
        let key = "\(id)|\(format.rawValue)|\(Int(side))|\(place.x),\(place.y),\(place.zoom)|\(traits?.modified?.timeIntervalSince1970 ?? 0)" as NSString
        if let ready = Self.cache.object(forKey: key) {
            image = ready
        } else {
            guard let asset = Library.asset(id) else { isMissing = image == nil; return }
            let format = self.format
            // What the phone has comes first, because the sharp one may have to come from iCloud.
            if image == nil, let small = await Library.quick(asset, side: side), !Task.isCancelled {
                let cropped = await Task.detached { Self.crop(small, to: format, place) }.value
                if image == nil, !Task.isCancelled { withAnimation(still ? nil : .easeOut(duration: 0.15)) { image = cropped } }
            }
            var found: UIImage?
            for wait in [0.0, 2, 8] { // a busy connection often works the second time
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                if Task.isCancelled { return }
                found = await Library.picture(asset, side: side)
                if found != nil { break }
            }
            guard let found, !Task.isCancelled else {
                if !Task.isCancelled { isMissing = image == nil }
                return
            }
            let cropped = await Task.detached { Self.crop(found, to: format, place) }.value
            Self.cache.setObject(cropped, forKey: key, cost: Int(cropped.size.width * cropped.scale * cropped.size.height * cropped.scale) * 4)
            image = cropped
        }
        isMissing = false
    }

    nonisolated private static func crop(_ image: UIImage, to format: Format, _ f: Framing) -> UIImage {
        guard format != .original, let whole = image.cgImage else { return image }
        let c = format.crop(width: Double(whole.width), height: Double(whole.height), focusX: f.x, focusY: f.y, zoom: f.zoom)
        return whole.cropping(to: CGRect(x: c.x, y: c.y, width: c.width, height: c.height)).map { UIImage(cgImage: $0) } ?? image
    }
}

extension Color {
    init(_ lab: Lab) {
        let c = lab.rgb
        self.init(.sRGB, red: Double(c.red), green: Double(c.green), blue: Double(c.blue))
    }
}

/// A set's real colors, each as wide as its share.
struct PaletteBar: View {
    let palette: [Swatch]
    var height: CGFloat = 10

    var body: some View {
        GeometryReader { space in
            HStack(spacing: 0) {
                ForEach(Array(palette.enumerated()), id: \.offset) { _, s in
                    Color(s.color).frame(width: space.size.width * CGFloat(s.weight))
                }
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Colors: " + palette.map { Words.name(of: $0.color) }.joined(separator: ", "))
    }
}

/// Loose color tiles that sort themselves. It's what the app does, before there are any photos to show.
struct SortingTiles: View {
    var isSorted: Bool
    private static let columns = 6
    private static let tiles: [Lab] = (0..<30).map { i in
        let hue = Float(i / 6) * 1.15 + 0.5, step = Float(i % 6)
        return Lab(l: 0.42 + step * 0.085, a: cosf(hue) * (0.1 - step * 0.008), b: sinf(hue) * (0.1 - step * 0.008))
    }
    private static let loose: [Int] = (0..<30).map { ($0 * 11 + 7) % 30 }

    var body: some View {
        GeometryReader { space in
            let gap: CGFloat = 4
            let w = (space.size.width - gap * CGFloat(Self.columns - 1)) / CGFloat(Self.columns)
            let h = (space.size.height - gap * 4) / 5
            ForEach(Self.tiles.indices, id: \.self) { i in
                let place = isSorted ? i : Self.loose[i]
                Rectangle().fill(Color(Self.tiles[i])).frame(width: w, height: h)
                    .offset(x: CGFloat(place % Self.columns) * (w + gap), y: CGFloat(place / Self.columns) * (h + gap))
            }
        }
        .accessibilityHidden(true)
    }
}

struct BigButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(Color.paper)
            .background(Color.ink.opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.35), in: .rect(cornerRadius: 4))
    }
}

/// Opens the guide at what this page is about.
struct HelpButton: View {
    @Environment(AppModel.self) private var model
    let topic: String?

    var body: some View {
        Button("Help", systemImage: "questionmark") { model.help = .init(topic: topic) }.accessibilityIdentifier("help")
    }
}

extension Font {
    static let wall = Font.system(.title2, weight: .semibold).width(.expanded)
    static let wallSmall = Font.system(.headline, weight: .semibold).width(.expanded)
    static let wallLarge = Font.system(.largeTitle, weight: .semibold).width(.expanded)
}

extension Lens {
    var title: String {
        switch self {
        case .blend: "Best match"
        case .story: "Story"
        case .color: "Same colors"
        case .edit: "Same filter"
        case .subject: "Same subject"
        case .moment: "One day"
        }
    }
    var detail: String {
        switch self {
        case .blend: "Color, edit and what's in the photos"
        case .story: "A trip or a month in order, with something from each part"
        case .color: "The same palette, whatever they show"
        case .edit: "The same filter, tones and contrast"
        case .subject: "The same kind of thing or place"
        case .moment: "One day or weekend, best shots only"
        }
    }
    var symbol: String {
        switch self {
        case .blend: "sparkles.rectangle.stack"
        case .story: "book.pages"
        case .color: "paintpalette"
        case .edit: "camera.filters"
        case .subject: "mountain.2"
        case .moment: "calendar"
        }
    }
}
