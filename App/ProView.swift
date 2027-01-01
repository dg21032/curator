import SwiftUI

struct ProView: View {
    @Environment(ProStore.self) private var pro
    @Environment(\.dismiss) private var dismiss
    let reason: ProReason
    @State private var chosen = ProStore.yearlyID

    private let features = [
        ("square.stack", "As many sets as you want", "The free plan has 3 a week"),
        ("camera.filters", "Export with matched edits", "One look across the whole set"),
        ("square.grid.3x3", "Sets that fit your feed", "Close to the look of your recent posts"),
        ("music.note.list", "More songs", "Nine for each set, and new ones whenever you like"),
        ("text.quote", "Caption ideas", "Written on your iPhone, where Apple Intelligence is available"),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    SortingTiles(isSorted: true).frame(height: 120)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Curator Pro").font(.wallLarge)
                        Text(reason.line).foregroundStyle(.secondary)
                    }
                    ForEach(features, id: \.1) { symbol, title, detail in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: symbol).frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title).font(.body.weight(.medium))
                                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    offers
                }
                .padding(24)
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .background(Color.paper)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
            .safeAreaInset(edge: .bottom) { buy }
        }
        .task { await pro.loadOffers() }
        .onChange(of: pro.isPro) { _, on in if on { dismiss() } }
    }

    @ViewBuilder
    private var offers: some View {
        if pro.offers.isEmpty {
            if pro.isLoading { ProgressView().frame(maxWidth: .infinity) } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Prices couldn't be loaded from the App Store.").foregroundStyle(.secondary)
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
                            if let monthly = offer.monthly { Text("\(monthly) a month").font(.subheadline).foregroundStyle(.secondary) }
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
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            HStack(spacing: 20) {
                Button("Restore purchases") { Task { await pro.restore() } }
                Link("Terms", destination: Links.terms)
                Link("Privacy", destination: Links.privacy)
            }
            .font(.footnote)
        }
        .frame(maxWidth: 512).frame(maxWidth: .infinity)
        .padding(.horizontal, 24).padding(.vertical, 12)
        .background(.bar)
    }
}
