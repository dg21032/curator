import SwiftUI

/// How much space a page really has. Layouts go by this and never by the device or its orientation, because an
/// iPhone Duo changes size as it opens, closes and shares its screen.
struct Room: Equatable {
    var width: CGFloat = 0
    var height: CGFloat = 0
    /// Where an upright fold crosses the page, even while it's flat.
    var fold: CGFloat?

    /// Enough for two panes: iPhone Duo's inner display, and most iPhones on their side.
    var isWide: Bool { width >= 660 }
    var isShort: Bool { height < 480 }
    /// The space to keep clear around the fold.
    static let gap: CGFloat = 32

    /// Where the right half starts: the fold if it's near the middle, or else the middle.
    var middle: CGFloat {
        guard let fold, abs(fold - width / 2) < width * 0.15 else { return width / 2 }
        return fold
    }

    static func read(_ proxy: GeometryProxy) -> Room {
        var room = Room(width: proxy.size.width.rounded(), height: proxy.size.height.rounded())
        if #available(iOS 27.1, *) {
            let folds = proxy.reservedRegions(kind: .division, options: .includeInactive)
            room.fold = folds.first { $0.frame.height > $0.frame.width }?.frame.midX.rounded()
        }
        return room
    }
}

extension View {
    func measures(_ room: Binding<Room>) -> some View {
        // Takes exactly the space there is, whatever is inside. Without the zeros, something too wide made the page as wide as
        // itself, and a page that measured wide stayed wide after iPhone Duo was closed.
        frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .onGeometryChange(for: Room.self) { Room.read($0) } action: { new in
                room.wrappedValue = new
                #if DEBUG
                // Measured again after a moment, because a page is still as wide as before while the phone is closing. One that
                // stays too wide is what broke on a real iPhone Duo, and still fails the run.
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.bounds.width }.max() ?? .infinity
                    let now = room.wrappedValue.width
                    if now > window + 1 { Analyzer.log.notice("OVERFLOW a page is \(Int(now), privacy: .public) wide in a window of \(Int(window), privacy: .public)") }
                }
                #endif
            }
    }
}

/// Two panes. From iOS 27.1 the system arranges them around the hinge: side by side like a book, or one above the other
/// when the phone is propped up, with the photos on top and the controls within reach below.
struct Panes<Primary: View, Secondary: View>: View {
    private let primary: Primary
    private let secondary: Secondary

    init(@ViewBuilder primary: () -> Primary, @ViewBuilder secondary: () -> Secondary) {
        self.primary = primary()
        self.secondary = secondary()
    }

    var body: some View {
        if #available(iOS 27.1, *) {
            ArrangementView { primary } secondary: { secondary }.arrangementViewStyle(.split)
        } else {
            HStack(spacing: 0) {
                primary.frame(maxWidth: .infinity, maxHeight: .infinity)
                secondary.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}
