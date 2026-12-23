import Foundation
import Observation
import os
import StoreKit
import SwiftData

/// Dossier Unlimited: a few documents are free, and one purchase lifts the limit for good.
///
/// Only adding documents has a limit. What is in the vault stays open, searchable and yours, also after a refund.
/// Apple keeps the purchase: there is no account, and Dossier has no server.
@Observable
final class Unlimited {
    static let shared = Unlimited()

    static let productID = "liziyue.Dossier.unlimited"
    nonisolated static let freeDocuments = 5

    enum Step: Equatable {
        case ready
        case buying
        /// Someone has to approve it first, with Ask to Buy.
        case waiting
        case failed(String)
    }

    /// The App Store says that it's bought, on this Apple Account or in its family.
    private(set) var isBought: Bool
    /// Nil until the App Store answered.
    private(set) var product: Product?
    private(set) var step = Step.ready
    /// The unlock screen is open.
    var isOffered = false

    /// A build for testing has no limit unless you ask for it, so that the vault you test with stays usable.
    var hasLimit: Bool {
        didSet { defaults.set(hasLimit, forKey: Self.limitKey) }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "liziyue.Dossier", category: "Unlimited")

    /// What the App Store said last, so that a launch doesn't start with the limit for a moment.
    private static let boughtKey = "hasUnlimited"
    static let limitKey = "usesFreeLimit"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isBought = defaults.bool(forKey: Self.boughtKey)
        #if DEBUG
        hasLimit = defaults.bool(forKey: Self.limitKey)
        #else
        hasLimit = true
        #endif
    }

    var isUnlocked: Bool { isBought || !hasLimit }

    // MARK: The limit

    /// How many more documents fit.
    func room(for count: Int) -> Int { isUnlocked ? .max : max(Self.freeDocuments - count, 0) }

    /// The documents that count. An address that you typed in isn't one.
    nonisolated static var counted: Predicate<SourceDocument> {
        let typedIn = DocumentKind.addedByYou.rawValue
        return #Predicate { $0.kindRaw != typedIn }
    }

    /// How many more documents fit in this vault.
    func room(in context: ModelContext) -> Int {
        room(for: (try? context.fetchCount(FetchDescriptor(predicate: Self.counted))) ?? 0)
    }

    func hasRoom(in context: ModelContext) -> Bool { room(in: context) > 0 }

    /// Runs the action when another document fits, and else shows how to make room.
    func ifRoom(in context: ModelContext, _ action: () -> Void) {
        if hasRoom(in: context) { action() } else { isOffered = true }
    }

    // MARK: The App Store

    /// Follows the App Store while Dossier runs: a purchase on another device, an approval, a refund.
    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            await self?.refresh()
            for await update in StoreKit.Transaction.updates {
                if case .verified(let transaction) = update { await transaction.finish() }
                await self?.refresh()
            }
        }
    }

    /// Asks what is bought. This works offline too.
    func refresh() async {
        var isBought = false
        for await entitlement in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let transaction) = entitlement else { continue }
            if transaction.productID == Self.productID, transaction.revocationDate == nil { isBought = true }
        }
        set(isBought: isBought)
    }

    func set(isBought: Bool) {
        if isBought { step = .ready }
        guard self.isBought != isBought else { return }
        self.isBought = isBought
        defaults.set(isBought, forKey: Self.boughtKey)
    }

    func loadProduct() async {
        guard product == nil else { return }
        do {
            product = try await Product.products(for: [Self.productID]).first
            step = product == nil ? .failed("The App Store doesn’t offer this right now. Try again later.") : .ready
        } catch {
            logger.error("Couldn't load the product: \(error.localizedDescription, privacy: .public)")
            step = .failed("Couldn’t reach the App Store. Check your connection and try again.")
        }
    }

    /// Buys it with the screen's own purchase action, which knows where to show Apple's sheet.
    func buy(_ purchase: (Product) async throws -> Product.PurchaseResult) async {
        guard let product, step != .buying else { return }
        step = .buying
        do {
            switch try await purchase(product) {
            case .success(.verified(let transaction)):
                set(isBought: transaction.revocationDate == nil)
                await transaction.finish()
            case .success(.unverified):
                step = .failed("Apple couldn’t confirm the purchase. Try Restore Purchase.")
            case .pending: step = .waiting
            case .userCancelled: step = .ready
            @unknown default: step = .ready
            }
        } catch {
            logger.error("Couldn't buy: \(error.localizedDescription, privacy: .public)")
            step = .failed("The purchase didn’t go through. You can try again.")
        }
    }

    /// For a new iPhone where the purchase doesn't show by itself. It can ask for your Apple Account.
    func restore() async {
        guard step != .buying else { return }
        step = .buying
        do {
            try await AppStore.sync()
            await refresh()
            step = isBought ? .ready : .failed("No purchase was found on this Apple Account.")
        } catch StoreKitError.userCancelled {
            step = .ready
        } catch {
            step = .failed("Couldn’t reach the App Store. Check your connection and try again.")
        }
    }
}
