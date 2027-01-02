import SwiftUI

struct ProView: View {
    @Environment(ProStore.self) private var pro
    @Environment(\.dismiss) private var dismiss
    let reason: ProReason
    @State private var chosen = ProStore.yearlyID

    private let features = [
        ("square.and.arrow.down", "Save as many sets as you want", "The free plan saves 3 a week"),
        ("camera.filters", "Save copied looks", "Give a whole set the light and color of one photo"),
        ("square.grid.3x3", "Sets that fit your feed", "Close to the look of your recent posts"),
        ("text.quote", "Caption ideas", "Written on your iPhone, where Apple Intelligence is available"),
    ]
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var symbolWidth = 28.0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Curator Pro").font(.wallLarge)
                        Text(reason.line).foregroundStyle(Color.quiet)
                    }
                    offers
                    if typeSize.isAccessibilitySize { buy }
                    ForEach(features, id: \.1) { symbol, title, detail in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: symbol).frame(width: symbolWidth)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title).font(.body.weight(.medium))
                                Text(detail).font(.subheadline).foregroundStyle(Color.quiet)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    HStack(spacing: 20) {
                        Button { Task { await pro.restore() } } label: { Text("Restore purchases").frame(minHeight: 44).contentShape(.rect) }
                        Link(destination: Links.terms) { Text("Terms").frame(minHeight: 44).contentShape(.rect) }
                        Link(destination: Links.privacy) { Text("Privacy").frame(minHeight: 44).contentShape(.rect) }
                    }
                    .font(.footnote)
                }
                .padding(24)
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .background(Color.paper)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .safeAreaInset(edge: .bottom) { if !typeSize.isAccessibilitySize { buy.padding(.horizontal, 24).padding(.vertical, 12).background(.bar) } }
        }
        .task { await pro.loadOffers() }
        .onChange(of: pro.isPro) { _, on in if on { dismiss() } }
        .onChange(of: pro.problem) { _, new in if let new { AccessibilityNotification.Announcement(new).post() } }
    }

    @ViewBuilder
    private var offers: some View {
        if pro.offers.isEmpty {
            if pro.isLoading { ProgressView().frame(maxWidth: .infinity) } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Prices couldn't be loaded from the App Store.").foregroundStyle(Color.quiet)
                    Button("Try again") { Task { await pro.loadOffers() } }
                }
            }
        }
        VStack(spacing: 10) {
            ForEach(pro.offers) { offer in
                Button { chosen = offer.id } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(offer.isYearly ? "Yearly" : "Monthly").font(.body.weight(.semibold))
                            if let monthly = offer.monthly { Text("\(monthly) a month").font(.subheadline).foregroundStyle(Color.quiet) }
                        }
                        Spacer()
                        Text(offer.isYearly ? "\(offer.price) a year" : "\(offer.price) a month").font(.body.weight(.medium))
                    }
                    .padding(16)
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.ink.opacity(chosen == offer.id ? 1 : 0.2), lineWidth: chosen == offer.id ? 2 : 1) }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen == offer.id ? .isSelected : [])
            }
        }
    }

    private var buy: some View {
        let offer = pro.offers.first { $0.id == chosen } ?? pro.offers.first
        return VStack(spacing: 10) {
            if let problem = pro.problem { Text(problem).font(.footnote).multilineTextAlignment(.center) }
            Button {
                if let offer { Task { await pro.buy(offer) } }
            } label: {
                if pro.isBuying { ProgressView().tint(Color.paper) } else { Text(offer?.trialDays.map { "Try \($0) days free" } ?? "Subscribe") }
            }
            .buttonStyle(BigButton())
            .disabled(offer == nil || pro.isBuying)
            if let offer {
                Text((offer.trialDays != nil ? "Then " : "") + "\(offer.price) \(offer.isYearly ? "a year" : "a month"). Renews until you cancel, any time in your Apple account.")
                    .font(.subheadline).foregroundStyle(Color.ink).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: 512).frame(maxWidth: .infinity)
    }
}
