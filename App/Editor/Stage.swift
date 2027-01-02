import CuratorCore
import SwiftUI

/// One photo up close. The whole picture is loaded once and moved under its frame, so cropping follows the fingers.
struct Stage: View {
    @Environment(AppModel.self) private var model
    let set: PhotoSet
    let id: String
    let state: EditorState
    let edit: ((inout PhotoSet) -> Void) -> Void
    @State private var image: UIImage?
    @State private var styler = Restyler()
    @GestureState private var isTouching = false
    /// The crop while it's being moved. Saved when the fingers leave.
    @State private var live: Framing?
    @State private var start: Framing?
    @State private var scale = 1.0
    @State private var drag = CGSize.zero
    /// Looking closer, which changes nothing in the set.
    @State private var zoom = 1.0
    @State private var base = 1.0
    @State private var pan = CGSize.zero
    @State private var held = CGSize.zero

    private var isCropping: Bool { state.tool == .crop && set.format != .original }
    private var framing: Framing { live ?? model.framing(for: id, in: set) }
    private var styling: Styling { model.styling(for: id, in: set) }

    var body: some View {
        GeometryReader { space in
            let picture = state.isComparing ? image : styler.picture ?? image
            let whole = image?.size ?? CGSize(width: 4, height: 5)
            let aspect = set.format.aspect ?? Double(whole.width / whole.height)
            let w = min(space.size.width, space.size.height * aspect), h = w / aspect
            let c = set.format.crop(width: whole.width, height: whole.height, focusX: framing.x, focusY: framing.y, zoom: framing.zoom)
            let size = w / max(c.width, 1)
            let corner = CGPoint(x: (space.size.width - w) / 2, y: (space.size.height - h) / 2)
            let full = CGSize(width: whole.width * size, height: whole.height * size)
            // Everything is an overlay, because a zoomed picture is bigger than the page and would move the page with it.
            Color.clear
                // What's outside the frame stays faintly visible, so it's clear what there is to move to.
                .overlay(alignment: .topLeading) {
                    if isCropping, let picture { Image(uiImage: picture).resizable().frame(width: full.width, height: full.height).offset(x: corner.x - c.x * size, y: corner.y - c.y * size).opacity(live == nil ? 0.16 : 0.35) }
                }
                .overlay(alignment: .topLeading) {
                    Color.clear
                        .overlay(alignment: .topLeading) {
                            if let picture { Image(uiImage: picture).resizable().frame(width: full.width, height: full.height).offset(x: -c.x * size, y: -c.y * size) }
                            else { Photo(id: id, format: set.format, side: 300) }
                        }
                        .frame(width: w, height: h).clipped()
                        .overlay { if isCropping { Thirds(isStrong: live != nil) } }
                        .scaleEffect(zoom).offset(pan)
                        .offset(x: corner.x, y: corner.y)
                        .allowsHitTesting(false)
                }
            .clipped()
            .contentShape(.rect)
            .gesture(move(CGSize(width: w, height: h), aspect: whole.width / whole.height), including: isCropping ? .all : .subviews)
            .highPriorityGesture(DragGesture(minimumDistance: 4).onChanged { slide($0.translation, CGSize(width: w, height: h)) }.onEnded { _ in held = pan }, including: !isCropping && zoom > 1 ? .all : .subviews)
            .simultaneousGesture(MagnifyGesture().onChanged { zoom = min(max(base * $0.magnification, 0.7), 5) }.onEnded { _ in settle(CGSize(width: w, height: h)) }, including: isCropping ? .subviews : .all)
            .onTapGesture(count: 2) {
                guard !isCropping else { return }
                withAnimation(.snappy) { zoom = zoom > 1 ? 1 : 2.5; base = zoom; pan = .zero; held = .zero }
                if state.selected == id || state.selected == nil { state.isZoomed = zoom > 1 }
            }
        }
        .onChange(of: state.selected) { if state.selected != id { zoom = 1; base = 1; pan = .zero; held = .zero } }
        .onChange(of: state.isZoomed) { _, on in if !on { zoom = 1; base = 1; pan = .zero; held = .zero } }
        .task(id: id) {
            live = nil; start = nil; image = nil
            guard let asset = Library.asset(id) else { return }
            if let small = await Library.quick(asset, side: 360), !Task.isCancelled { image = small }
            if let found = await Library.picture(asset, side: 1800), !Task.isCancelled { image = found }
        }
        .onChange(of: styling) { _, new in styler.show(image, new) }
        .onChange(of: image) { _, new in styler.show(new, styling) }
        // A drag that iOS took away never ends, and its crop was never saved.
        .onChange(of: isTouching) { _, on in if !on { Task { @MainActor in try? await Task.sleep(for: .seconds(0.1)); if !isTouching { reset() } } } }
        .accessibilityElement()
        .accessibilityLabel("Photo \((set.photos.firstIndex(of: id) ?? 0) + 1) of \(set.photos.count)")
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("stage")
        .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
        .accessibilityActions {
            if isCropping {
                Button("Zoom in") { nudge(zoom: 1.25) }
                Button("Zoom out") { nudge(zoom: 0.8) }
                Button("Show more of the left") { nudge(dx: 0.15) }
                Button("Show more of the right") { nudge(dx: -0.15) }
                Button("Show more of the top") { nudge(dy: 0.15) }
                Button("Show more of the bottom") { nudge(dy: -0.15) }
            }
        }
    }

    private func slide(_ by: CGSize, _ size: CGSize) {
        let x = size.width * (zoom - 1) / 2, y = size.height * (zoom - 1) / 2
        pan = CGSize(width: min(max(held.width + by.width, -x), x), height: min(max(held.height + by.height, -y), y))
    }

    /// Pinching smaller goes back to all photos, as in other photo apps.
    private func settle(_ size: CGSize) {
        if zoom < 0.85, state.tool != .crop { state.close(); zoom = 1; base = 1; return }
        withAnimation(.snappy) {
            zoom = max(zoom, 1)
            base = zoom
            if zoom < 1.05 { zoom = 1; base = 1; pan = .zero } else { slide(.zero, size) }
            held = pan
        }
        state.isZoomed = zoom > 1
    }

    private func reset() { start = nil; live = nil; scale = 1; drag = .zero }

    private func move(_ size: CGSize, aspect: Double) -> some Gesture {
        SimultaneousGesture(DragGesture(minimumDistance: 4), MagnifyGesture()).updating($isTouching) { _, on, _ in on = true }.onChanged { both in
            guard isCropping, image != nil else { return }
            if start == nil { start = framing }
            drag = both.first?.translation ?? drag
            scale = both.second.map { Double($0.magnification) } ?? scale
            live = start?.moved(dx: drag.width / max(size.width, 1), dy: drag.height / max(size.height, 1), zoom: scale, in: set.format, aspect: aspect)
        }.onEnded { _ in
            if let live { keep(live) }
            reset()
        }
    }

    private func keep(_ new: Framing) { edit { $0.frames = ($0.frames ?? [:]).merging([id: new]) { $1 } } }

    private func nudge(dx: Double = 0, dy: Double = 0, zoom: Double = 1) {
        guard let image else { return }
        keep(framing.moved(dx: dx, dy: dy, zoom: zoom, in: set.format, aspect: image.size.width / image.size.height))
    }

    private func step(_ by: Int) {
        guard let i = set.photos.firstIndex(of: id), set.photos.indices.contains(i + by) else { return }
        state.selected = set.photos[i + by]
    }
}

private struct Thirds: View {
    let isStrong: Bool

    var body: some View {
        Canvas { context, size in
            for i in 1...2 {
                let t = CGFloat(i) / 3
                context.fill(Path(CGRect(x: size.width * t, y: 0, width: 1, height: size.height)), with: .color(.white.opacity(isStrong ? 0.6 : 0.25)))
                context.fill(Path(CGRect(x: 0, y: size.height * t, width: size.width, height: 1)), with: .color(.white.opacity(isStrong ? 0.6 : 0.25)))
            }
        }
        .overlay { Rectangle().strokeBorder(isStrong ? Kit.signal : Kit.bone.opacity(0.7), lineWidth: 1) }
        .accessibilityHidden(true)
    }
}

/// The set in a row, to choose which photo is up close.
struct Filmstrip: View {
    @Environment(AppModel.self) private var model
    let set: PhotoSet
    let state: EditorState
    let current: String?

    var body: some View {
        ScrollViewReader { page in
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(Array(set.photos.enumerated()), id: \.element) { i, id in
                        Button { state.selected = id } label: {
                            Photo(id: id, format: set.format == .original ? .portrait : set.format, side: 200, styling: model.styling(for: id, in: set), framing: model.framing(for: id, in: set))
                                .frame(width: 52, height: 65).clipped()
                                .opacity(id == current ? 1 : 0.55)
                                .overlay(alignment: .bottom) { if id == current { Rectangle().fill(Kit.signal).frame(height: 3) } }
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Photo \(i + 1)")
                        .accessibilityAddTraits(id == current ? .isSelected : [])
                        .id(id)
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .frame(height: 65)
            .clipped() // or it runs under iPhone Duo's side bar
            .onChange(of: current, initial: true) { _, now in if let now { withAnimation { page.scrollTo(now, anchor: .center) } } }
        }
    }
}
