import Foundation
import Observation
import StoreKit

/// Why the Pro page opened.
enum ProReason: String, Identifiable {
    case sets, matchEdit, feed, captions, look
    var id: String { rawValue }

    var line: String {
        switch self {
        case .sets: "You've saved your 3 free sets this week. Making and editing more is still free."
        case .matchEdit: "Saving photos with their looks evened out is part of Pro."
        case .feed: "Making sets that fit your feed is part of Pro."
        case .captions: "Caption ideas are part of Pro."
        case .look: "More sets, and more to do with them."
        }
    }
}

/// Who has Pro, and buying it. Apple's signed records decide. The saved answer only stops the free plan from showing
/// for a moment at launch.
@MainActor
@Observable
final class ProStore {
    struct Offer: Identifiable, Equatable {
        let id: String
        let price: String
        let isYearly: Bool
        var monthly: String?
        var trialDays: Int?
    }

    static let monthlyID = "com.dg21032.curator.pro.monthly"
    static let yearlyID = "com.dg21032.curator.pro.yearly"

    private(set) var isPro = UserDefaults.standard.bool(forKey: "hasPro")
    private(set) var offers: [Offer] = []
    private(set) var isLoading = false
    private(set) var isBuying = false
    var problem: String?

    @ObservationIgnored private var products: [Product] = []
    @ObservationIgnored private var updates: Task<Void, Never>?

    /// Listens for renewals, refunds and purchases made elsewhere, for as long as the app runs.
    func start() {
        #if DEBUG
        if let demo = UserDefaults.standard.string(forKey: "plan") { // for tests and screenshots: -plan pro
            isPro = demo == "pro"
            offers = [Offer(id: Self.yearlyID, price: "$39.99", isYearly: true, monthly: "$3.33", trialDays: 7), Offer(id: Self.monthlyID, price: "$4.99", isYearly: false, trialDays: 7)]
            return
        }
        #endif
        guard updates == nil else { Task { await refresh() }; return } // it may have run out since
        updates = Task {
            for await update in StoreKit.Transaction.updates {
                if case .verified(let bought) = update { await bought.finish() }
                await refresh()
            }
        }
        Task { await refresh() }
    }

    func refresh() async {
        var found = false
        for await record in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let owned) = record, owned.revocationDate == nil, [Self.yearlyID, Self.monthlyID].contains(owned.productID) else { continue }
            found = true
        }
        UserDefaults.standard.set(found, forKey: "hasPro")
        if isPro != found { isPro = found }
    }

    func loadOffers() async {
        guard offers.isEmpty, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let found: [Product] = (try? await Product.products(for: [Self.yearlyID, Self.monthlyID])) ?? []
        products = found
        var made: [Offer] = []
        for product in found.sorted(by: { (a: Product, b: Product) -> Bool in a.price > b.price }) {
            var offer = Offer(id: product.id, price: product.displayPrice, isYearly: product.id == Self.yearlyID)
            if offer.isYearly { offer.monthly = (product.price / 12).formatted(product.priceFormatStyle) }
            if let plan = product.subscription, let trial = plan.introductoryOffer, trial.paymentMode == .freeTrial, await plan.isEligibleForIntroOffer {
                let days: [Product.SubscriptionPeriod.Unit: Int] = [.day: 1, .week: 7, .month: 30, .year: 365]
                offer.trialDays = trial.period.value * (days[trial.period.unit] ?? 1)
            }
            made.append(offer)
        }
        offers = made
    }

    func buy(_ offer: Offer) async {
        guard !isBuying, let product = products.first(where: { $0.id == offer.id }) else { return }
        isBuying = true
        problem = nil
        defer { isBuying = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let bought)):
                await bought.finish()
                await refresh()
            case .success(.unverified): problem = "Apple couldn't confirm that purchase. Try Restore purchases."
            case .pending: problem = "This is waiting for approval. Pro turns on by itself once it's approved."
            case .userCancelled: break
            @unknown default: break
            }
        } catch {
            problem = error.localizedDescription
        }
    }

    func restore() async {
        problem = nil
        do { try await AppStore.sync() } catch { return } // they closed Apple's sign-in
        await refresh()
        if !isPro { problem = "There's no active Pro subscription on this Apple account." }
    }
}
