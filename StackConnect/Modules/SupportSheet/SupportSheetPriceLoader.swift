import Foundation

/// The real, storefront-formatted prices the support sheets show (never
/// hard-coded). An empty result hides the prices: the tiles keep their
/// names.
@MainActor
protocol SupportSheetPriceLoading: AnyObject {
    /// The StackConnect Push plans' prices.
    func pushPlanPrices() async -> [PushSubscriptionPlan: String]
    /// The tips' prices.
    func tipPrices() async -> [TipJarCatalog.Tip: String]
}

/// StoreKit through the existing seams: the Push purchasing seam
/// (`PushOnboardingDependencies.current()`, scripted in the DEBUG fake data
/// mode) and the tip jar's service.
@MainActor
final class LiveSupportSheetPriceLoader: SupportSheetPriceLoading {

    private let pushPurchasing: () -> any PushSubscriptionPurchasing
    private let tipJar: any TipJarServiceProtocol

    init(pushPurchasing: @escaping () -> any PushSubscriptionPurchasing = { PushOnboardingDependencies.current().purchasing },
         tipJar: any TipJarServiceProtocol = StoreKitTipJarService()) {
        self.pushPurchasing = pushPurchasing
        self.tipJar = tipJar
    }

    func pushPlanPrices() async -> [PushSubscriptionPlan: String] {
        do {
            let products = try await pushPurchasing().products()
            return Dictionary(products.map { ($0.plan, $0.displayPrice) }, uniquingKeysWith: { first, _ in first })
        } catch {
            Log.print.info("[SupportSheet] Push prices unavailable: \(error.localizedDescription, privacy: .public)")
            return [:]
        }
    }

    func tipPrices() async -> [TipJarCatalog.Tip: String] {
        do {
            let products = try await tipJar.loadProducts()
            var prices: [TipJarCatalog.Tip: String] = [:]
            for product in products {
                guard let tip = TipJarCatalog.Tip(rawValue: product.id) else { continue }
                prices[tip] = product.displayPrice
            }
            return prices
        } catch {
            Log.print.info("[SupportSheet] Tip prices unavailable: \(error.localizedDescription, privacy: .public)")
            return [:]
        }
    }
}
