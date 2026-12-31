import Combine
import Foundation
import StoreKit

enum ProCatalog {
    static let productID = "org.example.probe.pro"

    static let free = Set(0...11).union([36, 37, 38, 39, 40, 42, 43, 44, 47, 50, 52, 54, 56, 57, 59])
    static let extraCount = Art.toys.count - free.count
}

enum ProAccess: Equatable {
    case checking, free, owned, revoked, unverified

    var canRequestPurchase: Bool { self == .free || self == .revoked }

    func allows(_ index: Int) -> Bool {
        Art.toys.indices.contains(index) && (self == .owned || ProCatalog.free.contains(index))
    }

    static func evaluate(id: String, type: Product.ProductType, verified: Bool, revoked: Bool) -> Self? {
        guard id == ProCatalog.productID else { return nil }
        guard verified, type == .nonConsumable else { return .unverified }
        return revoked ? .revoked : .owned
    }

    static func evaluate(_ result: VerificationResult<Transaction>) -> Self? {
        let transaction: Transaction
        let verified: Bool
        switch result {
        case .verified(let value): (transaction, verified) = (value, true)
        case .unverified(let value, _): (transaction, verified) = (value, false)
        }
        return evaluate(id: transaction.productID, type: transaction.productType, verified: verified,
                        revoked: transaction.revocationDate != nil || transaction.isUpgraded)
    }
}

struct ProCheckout {
    enum Action { case buy, restore }
    enum Notice { case cancelled, purchaseFailed, restoreFailed, notFound, restored, approvalUnknown }

    private(set) var action: Action?
    private(set) var pending: Bool
    private(set) var notice: Notice?

    private enum Delivery { case none, alreadyOwned, newlyOwned }
    private var delivery: Delivery = .none

    init(pending: Bool = false) {
        self.pending = pending
    }

    func canStart(_ next: Action, access: ProAccess, hasPrice: Bool) -> Bool {
        guard action == nil else { return false }
        if next == .restore { return true }
        return hasPrice && !pending && access.canRequestPurchase
    }

    mutating func begin(_ next: Action, access: ProAccess, hasPrice: Bool) -> Bool {
        guard canStart(next, access: access, hasPrice: hasPrice) else { return false }
        action = next
        delivery = access == .owned ? .alreadyOwned : .none
        notice = nil
        return true
    }

    mutating func end(_ result: Notice? = nil) {
        action = nil
        switch result {
        case .cancelled, .purchaseFailed, .restoreFailed:
            notice = delivery == .newlyOwned ? nil : result
        default:
            notice = result
        }
        delivery = .none
    }

    mutating func awaitApproval() {
        pending = true
        end()
    }

    mutating func accessChanged(to access: ProAccess) {
        if action != nil, delivery != .alreadyOwned {
            delivery = access == .owned ? .newlyOwned : .none
        }
        if access == .owned { pending = false }
        notice = nil
    }

    mutating func finishRestore(access: ProAccess) {
        switch access {
        case .owned: end(.restored)
        case .free: end(pending ? .approvalUnknown : .notFound)
        case .revoked: end(pending ? .approvalUnknown : nil)
        case .checking, .unverified: end()
        }
    }

    mutating func confirmRequestEnded(access: ProAccess) {
        guard action == nil, pending, notice == .approvalUnknown, access.canRequestPurchase else { return }
        pending = false
        notice = nil
    }
}

@MainActor
final class ProStore: ObservableObject {
    @Published private(set) var access: ProAccess = .checking
    @Published private(set) var checkout: ProCheckout {
        didSet {
            if checkout.pending != oldValue.pending {
                defaults.set(checkout.pending, forKey: Self.pendingKey)
            }
        }
    }
    @Published private(set) var loadingPrice = false
    @Published private var product: Product?
    private var listener: Task<Void, Never>?
    private var latestRefresh: Task<ProAccess, Never>?
    static let pendingKey = ProCatalog.productID + ".awaitingApproval"
    private let defaults: UserDefaults
    private let entitlements: @MainActor () async -> Transaction.Transactions

    #if DEBUG
    var didReadAccess: (@MainActor (ProAccess) async -> Void)?
    var willJoinNewerRead: (@MainActor () -> Void)?
    var purchaseOverride: (@MainActor () async throws -> Product.PurchaseResult)?
    var syncOverride: (@MainActor () async throws -> Void)?
    #endif

    init(defaults: UserDefaults = .standard,
         entitlements: @escaping @MainActor () async -> Transaction.Transactions = { Transaction.currentEntitlements }) {
        self.defaults = defaults
        self.entitlements = entitlements
        self.checkout = ProCheckout(pending: defaults.bool(forKey: Self.pendingKey))
    }

    var displayPrice: String? { product?.displayPrice }
    var canBuy: Bool { checkout.canStart(.buy, access: access, hasPrice: product != nil) }
    var canRestore: Bool { checkout.canStart(.restore, access: access, hasPrice: product != nil) }

    deinit { listener?.cancel() }

    func start() {
        guard listener == nil else { return }
        let updates = Transaction.updates
        listener = Task { [weak self] in
            for await result in updates {
                guard !Task.isCancelled, let self else { return }
                await self.receive(result)
            }
        }
        Task { [weak self] in await self?.refresh() }
    }

    func refresh() async {
        #if DEBUG
        let observe = didReadAccess
        #endif
        latestRefresh = Task { [entitlements] in
            let transactions = await entitlements()
            let current = await Self.readAccess(from: transactions)
            #if DEBUG
            await observe?(current)
            #endif
            return current
        }
        while let read = latestRefresh {
            let current = await read.value
            guard latestRefresh == read else {
                #if DEBUG
                if latestRefresh != nil { willJoinNewerRead?() }
                #endif
                continue
            }
            latestRefresh = nil
            apply(current)
        }
    }

    private static func readAccess(from transactions: Transaction.Transactions) async -> ProAccess {
        var current = ProAccess.free
        for await result in transactions {
            if let value = ProAccess.evaluate(result) {
                current = value
                break
            }
        }
        if current == .free, let latest = await Transaction.latest(for: ProCatalog.productID),
           let value = ProAccess.evaluate(latest), value == .revoked || value == .unverified {
            current = value
        }
        return current
    }

    private func apply(_ next: ProAccess) {
        if next != access { checkout.accessChanged(to: next) }
        access = next
    }

    @discardableResult
    private func receive(_ result: VerificationResult<Transaction>) async -> Bool {
        guard let value = ProAccess.evaluate(result) else { return false }
        latestRefresh = nil
        apply(value)
        if case .verified(let transaction) = result, value != .unverified {
            await transaction.finish()
        }
        return true
    }

    func loadProduct() async {
        guard !loadingPrice, access != .owned else { return }
        loadingPrice = true
        defer { loadingPrice = false }
        product = nil
        let products = try? await Product.products(for: [ProCatalog.productID])
        product = products?.first {
            $0.id == ProCatalog.productID && $0.type == .nonConsumable && !$0.displayPrice.isEmpty
        }
    }

    private func purchase(_ product: Product) async throws -> Product.PurchaseResult {
        #if DEBUG
        if let purchaseOverride { return try await purchaseOverride() }
        #endif
        return try await product.purchase()
    }

    private func syncPurchases() async throws {
        #if DEBUG
        if let syncOverride { return try await syncOverride() }
        #endif
        try await AppStore.sync()
    }

    func buy() async {
        guard let product, checkout.begin(.buy, access: access, hasPrice: true) else { return }
        await refresh()
        guard !Task.isCancelled, !checkout.pending, access.canRequestPurchase else {
            checkout.end()
            return
        }
        do {
            switch try await purchase(product) {
            case .success(let result):
                let matched = await receive(result)
                checkout.end(matched ? nil : .purchaseFailed)
            case .pending:
                if access == .owned { checkout.end() } else { checkout.awaitApproval() }
            case .userCancelled:
                checkout.end(.cancelled)
            @unknown default:
                checkout.end(.purchaseFailed)
            }
        } catch StoreKitError.userCancelled {
            checkout.end(.cancelled)
        } catch {
            checkout.end(.purchaseFailed)
        }
    }

    func confirmRequestEnded() {
        checkout.confirmRequestEnded(access: access)
    }

    func restore() async {
        guard checkout.begin(.restore, access: access, hasPrice: product != nil) else { return }
        do {
            try await syncPurchases()
            await refresh()
            guard !Task.isCancelled else { checkout.end(.cancelled); return }
            checkout.finishRestore(access: access)
        } catch StoreKitError.userCancelled {
            checkout.end(.cancelled)
        } catch {
            checkout.end(.restoreFailed)
        }
    }
}
