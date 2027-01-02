import SwiftUI

/// The editor's look: a black stage, steel gray labels, hairlines and square corners, with one signal color for whatever is
/// active. Black around a photo doesn't change how its colors read. Borrowed in spirit from Anduril's published style.
enum Kit {
    static let stage = Color.black
    static let panel = Color(red: 0.055, green: 0.055, blue: 0.055)
    static let raised = Color(red: 0.11, green: 0.11, blue: 0.11)
    static let line = Color.white.opacity(0.16)
    static let steel = Color(red: 0.557, green: 0.573, blue: 0.569)
    static let bone = Color(red: 0.945, green: 0.941, blue: 0.918)
    static let signal = Color(red: 0.875, green: 0.945, blue: 0.251)
    static let alert = Color(red: 1, green: 0.208, blue: 0.208)

    static func text(_ size: CGFloat, _ style: Font.TextStyle = .body, medium: Bool = false) -> Font { .custom(medium ? "HelveticaNeue-Medium" : "HelveticaNeue", size: size, relativeTo: style) }
}

extension View {
    /// Small capitals like the markings on equipment. VoiceOver still reads normal words.
    func marking(_ color: Color = Kit.steel) -> some View {
        font(Kit.text(12, .caption, medium: true)).tracking(0.5).textCase(.uppercase).foregroundStyle(color)
    }
    /// Whole sentences, which are hard to read in capitals.
    func hint(_ color: Color = Kit.steel) -> some View { font(Kit.text(13, .footnote)).foregroundStyle(color) }
    /// Words that can be tapped.
    func link(_ color: Color = Kit.bone) -> some View { font(Kit.text(15, .subheadline, medium: true)).foregroundStyle(color).lineLimit(1).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
    /// The same, for numbers that change.
    func readout(_ color: Color = Kit.bone) -> some View {
        font(.system(.caption, design: .monospaced).weight(.medium)).monospacedDigit().foregroundStyle(color)
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Kit.line).frame(height: 1) }
}

/// A square button. The filled one is for the one thing to do next.
struct KitButton: ButtonStyle {
    var isFilled = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Kit.text(13, .footnote, medium: true))
            .foregroundStyle(isFilled ? Color.black : Kit.bone)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(isFilled ? Kit.bone : Color.clear)
            .overlay { if !isFilled { Rectangle().strokeBorder(Kit.line) } }
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.35)
            .contentShape(.rect)
    }
}

/// A value on a ruler. Drag anywhere along it, and tap twice to go back to zero.
struct Ruler: View {
    let name: String
    var id: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    /// Once, when the finger leaves.
    var ended: () -> Void = {}
    @State private var start: Float?
    @GestureState private var isTouching = false

    private var zero: CGFloat { CGFloat((0 - range.lowerBound) / (range.upperBound - range.lowerBound)) }
    private var place: CGFloat { CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound)) }
    private func finish() { if start != nil { start = nil; ended() } }
    private var number: Int { Int((value * 100).rounded()) }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(name).marking(value == 0 ? Kit.steel : Kit.bone)
                Spacer()
                Text(number == 0 ? "0" : number > 0 ? "+\(number)" : "\(number)").readout(value == 0 ? Kit.steel : Kit.signal)
            }
            HStack(spacing: 4) {
            nudge("minus", -0.05)
            GeometryReader { space in
                let w = space.size.width
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in
                        for i in 0...40 {
                            let x = (size.width - 1) * CGFloat(i) / 40, tall = i % 10 == 0
                            context.fill(Path(CGRect(x: x, y: tall ? 8 : 14, width: 1, height: tall ? 20 : 8)), with: .color(.white.opacity(tall ? 0.45 : 0.2)))
                        }
                    }
                    Rectangle().fill(Kit.signal).frame(width: abs(place - zero) * w, height: 2).offset(x: min(place, zero) * w, y: 17)
                    Rectangle().fill(value == 0 ? Kit.bone : Kit.signal).frame(width: 3, height: 36).offset(x: place * w - 1.5)
                }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 2).updating($isTouching) { _, on, _ in on = true }.onChanged { drag in
                    if start == nil { start = value }
                    let moved = (start ?? 0) + Float(drag.translation.width / max(w, 1)) * (range.upperBound - range.lowerBound)
                    // Zero holds on a little, because it's where most people want to be.
                    value = abs(moved) < 0.025 ? 0 : min(max(moved, range.lowerBound), range.upperBound)
                }.onEnded { _ in finish() })
                .simultaneousGesture(TapGesture(count: 2).onEnded { if value != 0 { value = 0; ended() } })
                .onChange(of: isTouching) { _, on in if !on { Task { @MainActor in try? await Task.sleep(for: .seconds(0.1)); if !isTouching { finish() } } } }
            }
            .frame(height: 36)
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityValue("\(number)")
            .accessibilityAdjustableAction { step($0 == .increment ? 0.05 : -0.05) }
            .accessibilityIdentifier("ruler-\(id)")
            nudge("plus", 0.05)
            }
        }
        .sensoryFeedback(.selection, trigger: value == 0)
    }

    private func step(_ by: Float) {
        value = min(max(value + by, range.lowerBound), range.upperBound)
        ended()
    }

    /// For small steps, and for anyone who'd rather not drag. Holding one keeps going.
    private func nudge(_ symbol: String, _ by: Float) -> some View {
        Button { step(by) } label: { Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(Kit.bone).frame(width: 40, height: 44).contentShape(.rect) }
            .buttonStyle(.plain)
            .buttonRepeatBehavior(.enabled)
            .disabled(by < 0 ? value <= range.lowerBound : value >= range.upperBound)
            .accessibilityHidden(true) // the ruler itself goes up and down
    }
}

/// From iOS 26, a swipe to the right anywhere on a page goes back, which would take photos and rulers out of someone's
/// fingers. While the editor is open, only a swipe from the edge does.
struct KeepsSwipes: UIViewControllerRepresentable {
    final class Finder: UIViewController {
        private weak var bar: UINavigationController?

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            bar = navigationController ?? parent?.navigationController
            set(false)
        }
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            set(true)
        }
        private func set(_ isOn: Bool) { if #available(iOS 26, *) { bar?.interactiveContentPopGestureRecognizer?.isEnabled = isOn } }
    }

    func makeUIViewController(context: Context) -> Finder { Finder() }
    func updateUIViewController(_ controller: Finder, context: Context) {}
}
