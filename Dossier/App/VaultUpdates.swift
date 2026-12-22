import AppIntents
import SwiftData
import SwiftUI
import UIKit

/// Keeps what iOS has of your vault outside Dossier up to date: AutoFill's sealed copy of your values, the
/// Dossier location in Files, and the facts that Siri and Spotlight can find.
///
/// Each update starts a moment after the vault was saved, once Dossier is unlocked. A new save stops it and
/// starts it again. This is a modifier, and not part of `MainTabView`, so that a save doesn't draw the tabs.
struct VaultUpdates: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppLock.self) private var lock
    @AppStorage(KnowledgeIndexer.settingKey) private var indexKnowledge = false
    @AppStorage(SafariSharing.familyKey, store: SafariSharing.defaults) private var sharesFamily = false
    @State private var publisher = VaultPublisher()
    /// Grows with each save.
    @State private var saves = 0

    private struct Start: Equatable {
        var saves: Int
        var isLocked: Bool
        var indexKnowledge = false
        var sharesFamily = false
    }

    func body(content: Content) -> some View {
        let start = Start(saves: saves, isLocked: lock.isLocked)
        let autoFillStart = Start(saves: saves, isLocked: lock.isLocked, sharesFamily: sharesFamily)
        let siriStart = Start(saves: saves, isLocked: lock.isLocked, indexKnowledge: indexKnowledge)
        content
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in saves += 1 }
            .task(id: autoFillStart) {
                guard await isStill(after: .seconds(1)) else { return }
                await publisher.updateAutoFill(in: modelContext, sharesFamily: sharesFamily)
            }
            .task(id: start) {
                guard await isStill(after: .seconds(2)) else { return }
                await publisher.updateLibrary(in: modelContext)
            }
            .task(id: siriStart) {
                guard await isStill(after: .seconds(3)) else { return }
                await publisher.updateSiri(in: modelContext, indexesKnowledge: indexKnowledge)
            }
    }

    /// Whether Dossier is unlocked, and nothing was saved for `time`.
    private func isStill(after time: Duration) async -> Bool {
        guard !lock.isLocked else { return false }
        try? await Task.sleep(for: time)
        return !Task.isCancelled
    }
}

/// Writes what AutoFill, Files, Siri and Spotlight have of the vault. It reads the documents in short turns, and
/// writes nothing when it would write the same as the last time.
final class VaultPublisher {
    /// Everything that AutoFill and Siri read, as one number, and when it was worked out.
    private var read: (saves: Int, day: SimpleDate, signature: Int)?
    // What each was last made from. In memory only, so each is written once after a launch.
    private var autoFill: (signature: Int, sharesFamily: Bool)?
    private var siri: (signature: Int, indexesKnowledge: Bool)?
    private var library: (saves: Int, sources: [LibraryPublisher.Source])?

    /// AutoFill's sealed copy of your values, for other apps and Safari, and your family's for Safari if you share them.
    func updateAutoFill(in context: ModelContext, sharesFamily: Bool) async {
        guard let signature = await signature(in: context),
              // Turning it off removes your family's copy at once. Turned on again, it has to be written again.
              autoFill?.signature != signature || autoFill?.sharesFamily != sharesFamily || (sharesFamily && AutoFillStore.loadFamily() == nil),
              let documents = try? context.fetch(FetchDescriptor<SourceDocument>()),
              let overrides = try? context.fetch(FetchDescriptor<ProfileOverride>()),
              var facts = await VaultFacts.read(documents),
              await facts.prepareProfile(of: documents.filter { !$0.isGone && $0.isReady }, overrides: overrides),
              let catalog = facts.use({ FormCatalog.build(documents: documents, overrides: overrides) })
        else { return }
        var family: AutoFillStore.Family?
        if sharesFamily {
            guard let found = await Self.family(in: documents, overrides: overrides, facts: facts) else { return }
            family = found
        }
        // Values don't open while the iPhone is locked. They aren't gone: what AutoFill has stays.
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        await Self.save(catalog.entries, family)
        autoFill = (signature, sharesFamily)
    }

    /// The other people's values, one person at a time. Nil when it stopped before the end.
    static func family(in documents: [SourceDocument], overrides: [ProfileOverride], facts: VaultFacts) async -> AutoFillStore.Family? {
        var turns = ShortTurns()
        guard let vault = await facts.step(&turns, { VaultPeople(documents: documents, overrides: overrides) }) else { return nil }
        var family = AutoFillStore.Family(owner: vault.owner?.name ?? "", people: [])
        for person in vault.people.dropFirst() {
            guard let catalog = await facts.step(&turns, { vault.catalog(for: person.name) }) else { return nil }
            if !catalog.entries.isEmpty { family.people.append(.init(name: person.name, entries: catalog.entries)) }
        }
        return family
    }

    /// The Dossier location in Files: the library as it is now.
    func updateLibrary(in context: ModelContext) async {
        let saves = VaultSaves.count
        guard library?.saves != saves,
              let documents = try? context.fetch(FetchDescriptor<SourceDocument>()),
              let sources = await LibraryPublisher.sources(documents) else { return }
        if sources != library?.sources {
            await LibraryPublisher.publish(sources)
            guard !Task.isCancelled else { return }
        }
        library = (saves, sources)
    }

    /// What Siri can find: the facts it can name, and Spotlight's index if you turned it on.
    func updateSiri(in context: ModelContext, indexesKnowledge: Bool) async {
        guard let signature = await signature(in: context),
              siri?.signature != signature || siri?.indexesKnowledge != indexesKnowledge,
              // Siri asks for the facts right after this, and then finds them put together already.
              await KnowledgeSnapshot.prepare(in: context) != nil,
              UIApplication.shared.isProtectedDataAvailable,
              await KnowledgeIndexer.refresh()
        else { return }
        DossierShortcuts.updateAppShortcutParameters()
        siri = (signature, indexesKnowledge)
    }

    @concurrent
    nonisolated private static func save(_ entries: [FormEntry], _ family: AutoFillStore.Family?) async {
        AutoFillStore.save(entries)
        // You may have turned it off a moment ago.
        AutoFillStore.save(SafariSharing.sharesFamily ? family : nil)
    }

    // MARK: Signature

    private func signature(in context: ModelContext) async -> Int? {
        let saves = VaultSaves.count, day = SimpleDate.today
        if let read, read.saves == saves, read.day == day { return read.signature }
        guard let documents = try? context.fetch(FetchDescriptor<SourceDocument>()),
              let overrides = try? context.fetch(FetchDescriptor<ProfileOverride>()),
              let signature = await Self.signature(of: documents, overrides: overrides, day: day) else { return nil }
        read = (saves, day, signature)
        return signature
    }

    /// Everything that AutoFill and Siri read from the vault, as one number: it changes when one of them would
    /// show something else. Read in short turns. Nil when the task was cancelled, or when something was saved
    /// meanwhile.
    static func signature(of documents: [SourceDocument], overrides: [ProfileOverride], day: SimpleDate = .today) async -> Int? {
        // Documents and facts have no fixed order, so their numbers are added up.
        var sum = overrides.reduce(0) { $0 &+ $1.signature }
        var turns = VaultTurns()
        for document in documents {
            guard await turns.pause() else { return nil }
            if !document.isGone { sum = sum &+ document.signature }
        }
        var hasher = Hasher()
        hasher.combine(day)
        hasher.combine(sum)
        return hasher.finalize()
    }
}

// A value is sealed anew each time it's written, so its sealed data stands for it: nothing is opened here.

private extension SourceDocument {
    var signature: Int {
        var hasher = Hasher()
        hasher.combine(contentHash)
        hasher.combine(stateRaw)
        hasher.combine(kindRaw)
        hasher.combine(title)
        hasher.combine(ingestedAt)
        hasher.combine(placement?.person)
        hasher.combine(facts.reduce(0) { $0 &+ $1.signature })
        hasher.combine(travel.reduce(0) { $0 &+ $1.signature })
        return hasher.finalize()
    }
}

private extension Fact {
    var signature: Int {
        var hasher = Hasher()
        hasher.combine(keyRaw)
        hasher.combine(sealedValue)
        hasher.combine(sealedHint)
        hasher.combine(isSensitive)
        hasher.combine(fingerprint)
        hasher.combine(statusRaw)
        hasher.combine(checkRaw)
        hasher.combine(plainDate)
        hasher.combine(label)
        hasher.combine(relationRaw)
        hasher.combine(sealedPersonName)
        hasher.combine(section)
        hasher.combine(position)
        return hasher.finalize()
    }
}

private extension TravelEvent {
    var signature: Int {
        var hasher = Hasher()
        hasher.combine(sealedDate)
        hasher.combine(isArrival)
        hasher.combine(sealedPort)
        hasher.combine(sealedDestination)
        return hasher.finalize()
    }
}

private extension ProfileOverride {
    var signature: Int {
        var hasher = Hasher()
        hasher.combine(keyRaw)
        hasher.combine(sealedValue)
        hasher.combine(isSensitive)
        return hasher.finalize()
    }
}
