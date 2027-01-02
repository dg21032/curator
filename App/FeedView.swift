import CuratorCore
import PhotosUI
import SwiftUI

/// How a set will look on a profile, above what's already there.
struct FeedView: View {
    @Environment(AppModel.self) private var model
    @State private var picked: [PhotosPickerItem] = []
    @State private var room = Room()

    private var planned: [PhotoSet] { model.planned }
    @State private var hasHidden = false
    /// The order before "Best order", for a few seconds.
    @State private var before: [UUID]?
    @State private var arranged: [UUID] = []
    @State private var timer: Task<Void, Never>?
    @State private var note: String?

    var body: some View {
        NavigationStack {
            Group {
                if room.isWide, !isEmpty {
                    Panes {
                        ScrollView { grid.padding(.vertical, 12) }
                    } secondary: {
                        ScrollView { words.padding(.vertical, 12) }
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if model.feed.isEmpty { words; grid } else { grid; words }
                        }
                        .padding(.vertical, 12)
                        .frame(maxWidth: room.isWide ? room.middle : .infinity, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .measures($room)
            .background(Color.paper)
            .navigationTitle("Feed")
            .toolbar { ToolbarItem(placement: .primaryAction) { HelpButton(topic: "feed") } }
        }
        .onChange(of: picked) { _, new in
            let all = new.compactMap(\.itemIdentifier), ids = all.filter { Library.asset($0) != nil }
            hasHidden = ids.count < all.count
            guard !ids.isEmpty else { return }
            model.saved.feed = ids
            model.save()
            Task { await model.scanner.prepare(ids, seconds: 10) }
        }
    }

    /// Each name once. Two close grays can have the same one.
    private func names(_ palette: [Swatch]) -> String {
        palette.map { Words.name(of: $0.color) }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.prefix(4).joined(separator: ", ")
    }

    private var isEmpty: Bool { planned.isEmpty && model.feed.isEmpty }

    @ViewBuilder
    private var words: some View {
        if model.feed.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("See it before you post it").font(.wall)
                Text("Pick your last few posts from your photos. The sets you plan appear above them, cropped the way a profile shows them.").foregroundStyle(Color.quiet)
                picker("Choose your posts").buttonStyle(BigButton())
                if !model.kept.isEmpty { plan }
            }
            .padding(.horizontal, 20)
        } else {
            let palette = Palette.combined(model.feed.compactMap { model.traits[$0]?.palette })
            VStack(alignment: .leading, spacing: 10) {
                Text("Your feed's colors").font(.wallSmall)
                PaletteBar(palette: palette, height: 28)
                Text(names(palette)).font(.subheadline).foregroundStyle(Color.quiet)
                Text("Turn on “Fit my feed” when you make a set to stay close to these.").font(.subheadline).foregroundStyle(Color.quiet)
                picker("Change your posts").font(.subheadline)
                plan
                if hasHidden { Text("Curator isn't allowed to see some of those photos.").font(.footnote).foregroundStyle(Color.quiet) }
            }
            .padding(.horizontal, 20)
        }
    }

    /// What to post, in which order, and when.
    private var plan: some View {
        let others = model.kept.filter { $0.posted == nil && !model.saved.plan.contains($0.id) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Plan").font(.wallSmall).accessibilityAddTraits(.isHeader)
                Spacer()
                if let before { Button("Undo") { withAnimation(.snappy) { model.saved.plan = before; model.save() }; self.before = nil }.frame(minHeight: 44) }
                else if planned.count >= 2 { Button("Best order") { arrange() }.frame(minHeight: 44).accessibilityIdentifier("bestOrder") }
            }
            .font(.subheadline)
            Text(note ?? (planned.isEmpty ? "Add a set to see it above your feed." : "The one marked Next goes up first. Hold and drag to change the order.")).font(.subheadline).foregroundStyle(Color.quiet)
            ForEach(others.prefix(6)) { set in
                HStack(spacing: 12) {
                    if let first = set.photos.first { Photo(id: first, format: .tall, side: 160, styling: model.styling(for: first, in: set)).frame(width: 42, height: 56).accessibilityHidden(true) }
                    Text(set.title).font(.subheadline).lineLimit(2)
                    Spacer()
                    Button { withAnimation(.snappy) { model.plan(set.id, true) } } label: { Text("Add").font(.subheadline.weight(.medium)).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }.accessibilityLabel("Add \(set.title) to the plan")
                }
            }
            if !planned.isEmpty { reminder }
        }
        .padding(.top, 12)
        .onChange(of: model.saved.plan) { _, new in
            note = nil
            if new != arranged { before = nil } // something else changed, so going back would lose it
        }
    }

    private func arrange() {
        let old = model.saved.plan
        let isNew = withAnimation(.snappy) { model.arrangePlan() }
        if isNew {
            before = old
            arranged = model.saved.plan
            timer?.cancel()
            timer = Task { try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { before = nil } }
        } else { note = "Already in the best order." }
    }

    private var reminder: some View {
        let day = model.saved.postDay
        return VStack(alignment: .leading, spacing: 6) {
            Toggle("Remind me to post", isOn: Binding(get: { day != nil }, set: { on in
                if !on { model.saved.postDay = nil; model.save(); return }
                Task { if await Reminders.shared.turnOn() { model.saved.postDay = PostDay(); model.save() } }
            }))
            .accessibilityIdentifier("remind")
            if let day {
                HStack {
                    Picker("Day", selection: Binding(get: { day.weekday }, set: { new in model.saved.postDay?.weekday = new; model.save() })) {
                        ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                    }
                    .labelsHidden()
                    DatePicker("Time", selection: Binding(get: { Calendar.current.date(from: DateComponents(hour: day.hour, minute: day.minute)) ?? Date() }, set: { new in
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: new)
                        model.saved.postDay?.hour = parts.hour ?? 18
                        model.saved.postDay?.minute = parts.minute ?? 0
                        model.save()
                    }), displayedComponents: .hourAndMinute)
                    .labelsHidden()
                }
            }
            if Reminders.shared.isDenied {
                Button("Notifications are off for Curator. Open Settings.") { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) } }.font(.footnote)
            } else if day == nil { Text("Pick a day, and Curator tells you which set is next.").font(.footnote).foregroundStyle(Color.quiet) }
        }
    }

    private func picker(_ title: String) -> some View {
        PhotosPicker(selection: $picked, maxSelectionCount: 12, selectionBehavior: .ordered, matching: .images, photoLibrary: .shared()) { Text(title).frame(minHeight: 44).contentShape(.rect) }
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
            ForEach(planned) { set in
                if let first = set.photos.first {
                    Button { model.tab = .sets; model.path = [set.id] } label: {
                        tile(first, set).overlay(alignment: .bottomLeading) {
                            Text(set.id == model.nextUp?.id ? "Next" : "Planned").font(.caption2.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 3).background(.black.opacity(0.6)).padding(6)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement()
                    .accessibilityLabel("\(set.title), \(set.id == model.nextUp?.id ? "next to post" : "planned")")
                    .accessibilityAddTraits(.isButton)
                    .draggable(set.id.uuidString)
                    .dropDestination(for: String.self) { dropped, _ in
                        guard let moved = dropped.first.flatMap(UUID.init(uuidString:)) else { return false }
                        withAnimation(.snappy) { model.movePlanned(moved, to: set.id) }
                        return true
                    }
                    .contextMenu { Button("Take out of the plan", systemImage: "minus.circle") { withAnimation { model.plan(set.id, false) } } }
                }
            }
            ForEach(Array(model.feed.enumerated()), id: \.offset) { _, id in tile(id) }
        }
    }

    private func tile(_ id: String, _ set: PhotoSet? = nil) -> some View {
        Color.clear.aspectRatio(0.75, contentMode: .fit).overlay { Photo(id: id, format: .tall, side: 420, styling: set.map { model.styling(for: id, in: $0) }, framing: set?.format == .tall ? set?.frames?[id] : nil) }.clipped().contentShape(.rect)
    }
}
