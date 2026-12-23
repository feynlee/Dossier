import Foundation
import StoreKit
import StoreKitTest
import SwiftData
import Testing
@testable import Dossier

/// Buys Dossier Unlimited from Xcode's local test store (`Dossier.storekit`), without real money.
@MainActor
@Suite(.serialized)
final class PurchaseTests {
    private let session: SKTestSession
    private let defaults: UserDefaults
    private let suite = "PurchaseTests-\(UUID().uuidString)"

    init() async throws {
        session = try SKTestSession(configurationFileNamed: "Dossier")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        defaults = try #require(UserDefaults(suiteName: suite))
        // A new session can answer with nothing for a moment.
        for _ in 0..<20 where try await Product.products(for: [Unlimited.productID]).isEmpty {
            try await Task.sleep(for: .milliseconds(250))
        }
        // Without the test store a purchase or a restore would go to the App Store and wait for a sign-in.
        try #require(try await !Product.products(for: [Unlimited.productID]).isEmpty)
    }

    isolated deinit {
        session.resetToDefaultState()
        session.clearTransactions()
        defaults.removePersistentDomain(forName: suite)
    }

    private func make() -> Unlimited {
        let unlimited = Unlimited(defaults: defaults)
        unlimited.hasLimit = true
        return unlimited
    }

    private func buy(_ unlimited: Unlimited) async {
        await unlimited.loadProduct()
        await unlimited.buy { try await $0.purchase() }
    }

    /// The App Store tells of a change a moment later.
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<50 where !condition() { try await Task.sleep(for: .milliseconds(100)) }
        #expect(condition())
    }

    @Test func theProductHasItsPrice() async throws {
        let unlimited = make()
        await unlimited.loadProduct()
        let product = try #require(unlimited.product)
        #expect(product.price == Decimal(string: "19.99") && product.displayPrice == "$19.99")
        #expect(product.type == .nonConsumable && product.isFamilyShareable)
        #expect(unlimited.step == .ready && !unlimited.isUnlocked)
    }

    @Test func buyingUnlocksAndANewLaunchFindsIt() async throws {
        let unlimited = make()
        await buy(unlimited)
        #expect(unlimited.isBought && unlimited.isUnlocked && unlimited.step == .ready)

        // Without what the last launch remembered, so that only the App Store can say it.
        defaults.removePersistentDomain(forName: suite)
        let next = make()
        #expect(!next.isBought)
        await next.refresh()
        #expect(next.isBought)
        #expect(Unlimited(defaults: defaults).isBought, "The launch after that starts without the limit")
    }

    @Test func aRefundBringsTheLimitBackAndKeepsTheDocuments() async throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        let context = ModelContext(container)
        for index in 0..<8 { context.insert(SourceDocument.pending(fileName: "File \(index).pdf", bookmark: Data())) }
        try context.save()

        let unlimited = make()
        unlimited.start()
        await buy(unlimited)
        #expect(unlimited.hasRoom(in: context))
        let bought = try #require(session.allTransactions().first)
        try session.refundTransaction(identifier: bought.identifier)
        try await waitUntil { !unlimited.isBought }
        #expect(!unlimited.hasRoom(in: context))
        #expect(try context.fetchCount(FetchDescriptor<SourceDocument>()) == 8)
    }

    @Test func askToBuyWaitsAndUnlocksAfterApproval() async throws {
        session.askToBuyEnabled = true
        let unlimited = make()
        unlimited.start()
        await buy(unlimited)
        #expect(unlimited.step == .waiting && !unlimited.isUnlocked)
        let asked = try #require(session.allTransactions().first)
        try session.approveAskToBuyTransaction(identifier: asked.identifier)
        try await waitUntil { unlimited.isBought }
        #expect(unlimited.step == .ready)
    }

    @Test func aFailedPurchaseSaysSoAndCanBeTriedAgain() async throws {
        let unlimited = make()
        await unlimited.loadProduct()
        try await session.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .purchase)
        await buy(unlimited)
        #expect(unlimited.step == .failed("The purchase didn’t go through. You can try again.") && !unlimited.isUnlocked)
        try await session.setSimulatedError(nil, forAPI: .purchase)
        await buy(unlimited)
        #expect(unlimited.isBought && unlimited.step == .ready)
    }

    @Test func withoutTheAppStoreThereIsAMessage() async throws {
        try await session.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .loadProducts)
        let unlimited = make()
        await unlimited.loadProduct()
        #expect(unlimited.product == nil && unlimited.step == .failed("Couldn’t reach the App Store. Check your connection and try again."))
        try await session.setSimulatedError(nil, forAPI: .loadProducts)
        await unlimited.loadProduct()
        #expect(unlimited.product != nil && unlimited.step == .ready)
    }

    @Test func restoreFindsOnlyWhatWasBought() async throws {
        let unlimited = make()
        await unlimited.restore()
        #expect(unlimited.step == .failed("No purchase was found on this Apple Account.") && !unlimited.isBought)
        try await session.buyProduct(identifier: Unlimited.productID)
        await unlimited.restore()
        #expect(unlimited.isBought && unlimited.step == .ready)
    }
}
