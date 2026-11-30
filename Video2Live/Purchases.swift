import Observation
import StoreKit

@Observable @MainActor
final class Purchases {
    static let productID = "com.hgsldswk.video2live.pro"
    private(set) var product: Product?
    private(set) var pro = false
    private(set) var loading = false
    private(set) var busy = false
    var message: String?
    @ObservationIgnored private var updates: Task<Void, Never>?

    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await update in StoreKit.Transaction.updates {
                guard let self else { return }
                guard case .verified(let transaction) = update,
                      transaction.productID == Self.productID else { continue }
                await self.refresh()
                await transaction.finish()
            }
        }
    }

    deinit { updates?.cancel() }

    func refresh() async {
        var entitled = false
        for await entry in StoreKit.Transaction.currentEntitlements {
            if case .verified(let transaction) = entry, transaction.productID == Self.productID,
               transaction.revocationDate == nil {
                entitled = true
                break
            }
        }
        pro = entitled
    }

    func load() async {
        guard !loading, product == nil else { return }
        loading = true
        defer { loading = false }
        do {
            product = try await Product.products(for: [Self.productID]).first
            if product == nil { message = "purchase.unavailable" }
        } catch { message = "purchase.unavailable" }
    }

    func buy() async {
        guard let product, !busy else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                guard transaction.productID == Self.productID else { return }
                await refresh()
                await transaction.finish()
            case .success(.unverified(_, _)): message = "purchase.unverified"
            case .pending: message = "purchase.pending"
            case .userCancelled: break
            @unknown default: message = "purchase.unavailable"
            }
        } catch { message = "purchase.failed" }
    }

    func restore() async {
        guard !busy else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            try await AppStore.sync()
            await refresh()
            if !pro { message = "purchase.none" }
        } catch { message = "purchase.failed" }
    }
}
