import Foundation
import StoreKit

/// Покупка «Убрать рекламу навсегда» (non-consumable, `skin.json` → `ads.removeAdsProduct`), StoreKit 2.
/// Права проверяются при каждом запуске (`Transaction.currentEntitlements`) и слушаются (возврат, Семейный доступ):
/// своего флага в сохранении нет — источник правды App Store. «Восстановить покупки» — `AppStore.sync()`.
final class Store {
    static let shared = Store()

    enum Outcome: Equatable { case purchased, cancelled, pending, failed, unavailable }

    private(set) var product: Product?
    private var updates: Task<Void, Never>?
    private var productID: String? { Ads.policy.config.removeAdsProduct }

    /// Цена для кнопки («4,99 €»); nil — товар ещё не загружен (кнопка покупки неактивна)
    var displayPrice: String? { product?.displayPrice }

    func start() {
        guard productID != nil, updates == nil else { return }
        updates = Task.detached { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let t) = update { await t.finish() }
                await self?.refreshEntitlement()
            }
        }
        Task { [weak self] in await self?.reload() }
    }

    /// Права и товар заново (запуск, тесты StoreKit)
    func reload() async {
        guard let id = productID else { return }
        await refreshEntitlement()
        let products = (try? await Product.products(for: [id])) ?? []
        await MainActor.run { product = products.first; Ads.onChange?() }
    }

    func refreshEntitlement() async {
        guard let id = productID else { return }
        var owned = false
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let t) = entitlement, t.productID == id, t.revocationDate == nil { owned = true }
        }
        await MainActor.run { Ads.setAdsRemoved(owned) }
    }

    func purchase() async -> Outcome {
        guard let product else { return .unavailable }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                guard case .verified(let t) = verification else { return .failed }
                await t.finish()
                await refreshEntitlement()
                Telemetry.removeAdsPurchased(price: product.displayPrice)
                return .purchased
            case .userCancelled: return .cancelled
            case .pending: return .pending
            @unknown default: return .failed
            }
        } catch {
            return .failed
        }
    }

    /// «Восстановить покупки» (Apple требует кнопку): синхронизация с App Store, затем права заново
    func restore() async -> Bool {
        try? await AppStore.sync()
        await refreshEntitlement()
        return await MainActor.run { Ads.policy.adsRemoved }
    }
}
