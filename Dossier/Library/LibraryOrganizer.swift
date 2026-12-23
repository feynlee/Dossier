import CryptoKit
import Foundation
import Observation
import os
import SwiftData
import UIKit

/// Keeps every document placed and named in the library: after documents are read, and once for documents
/// that were in Dossier before the library existed. Placements you set yourself are never changed.
@Observable
final class LibraryOrganizer {
    private(set) var isOrganizing = false
    /// Set when a pass is asked for while another one is busy, so that what changed meanwhile is sorted too.
    @ObservationIgnored private var needsAnotherPass = false

    @ObservationIgnored private let model = LibraryModel()
    @ObservationIgnored private let logger = Logger(subsystem: "liziyue.Dossier", category: "Library")
    /// Moves found by `proposeRefile`, waiting for you to review them. Nil when there's nothing to review.
    private(set) var refileMoves: [RefileMove]?
    /// True while `proposeRefile` asks the model about each document.
    private(set) var isCheckingRefile = false
    @ObservationIgnored private var refilePlan: [String: LibraryPlacement] = [:]

    func organize(context: ModelContext) async {
        guard !isOrganizing else {
            needsAnotherPass = true
            return
        }
        isOrganizing = true
        defer { isOrganizing = false }
        repeat {
            needsAnotherPass = false
            await sort(context: context)
        } while needsAnotherPass
    }

    /// One pass over the documents.
    private func sort(context: ModelContext) async {
        let documents = ((try? context.fetch(FetchDescriptor<SourceDocument>())) ?? [])
            .filter { $0.isReady && $0.kind != .addedByYou }
        let entries = await Self.entries(of: documents)
        // Names don't open while the iPhone is locked. Without them every document would go to "Me".
        guard UIApplication.shared.isProtectedDataAvailable else { return }

        let categories = CategoryList.current

        // The model places documents of kinds without a fixed place, one at a time, seeing the folders so far.
        var folders = Set(entries.compactMap(\.current).map { FolderKey(category: $0.category, folder: $0.folder) })
        var placed: [String: ModelPlacement] = [:]
        for entry in LibraryPlanner.needsModel(entries, categories: categories) {
            let existing = folders.filter { categories.resolve($0.category) != nil }.sorted { ($0.category, $0.folder) < ($1.category, $1.folder) }
            guard let placement = await model.place(title: entry.facts.title, kind: entry.facts.kind.displayName, existing: existing, categories: categories) else { continue }
            placed[entry.id] = placement
            folders.insert(FolderKey(category: placement.category, folder: placement.folder))
        }

        let people = await resolvePeople(entries)
        let plan = await Self.apart { [placed] in LibraryPlanner.plan(entries, model: placed, people: people, categories: categories) }

        // You can move a document meanwhile, or hand it back to Dossier. The plan was made before that.
        let before = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for document in documents where !document.isGone && !document.placementIsYours {
            guard let entry = before[document.contentHash], entry.current == document.placement else { continue }
            if let placement = plan[entry.id], placement != entry.current { document.placement = placement }
        }
        if context.hasChanges { try? context.save() }
        await arrangeFiles(documents, showingPerson: LibraryPlanner.showsPeople(plan.values), context: context)
    }

    /// What the library knows about each document, read in short turns.
    private static func entries(of documents: [SourceDocument]) async -> [LibraryEntry] {
        var entries: [LibraryEntry] = []
        var turns = ShortTurns()
        for document in documents {
            await turns.pause()
            // You can remove a document meanwhile.
            if !document.isGone { entries.append(document.libraryEntry) }
        }
        return entries
    }

    /// Works something out away from the main actor: the rules compare each document's names with all the others.
    @concurrent
    private static func apart<Result: Sendable>(_ work: @Sendable () -> Result) async -> Result { work() }

    // MARK: Refiling after you change your categories

    /// Works out where every document goes with your categories as they are now, asking the model again about
    /// each document without a fixed place. Sets `refileMoves` to the documents whose category changes. Your
    /// own placements never move.
    func proposeRefile(context: ModelContext) async {
        guard !isOrganizing, !isCheckingRefile else { return }
        isCheckingRefile = true
        defer { isCheckingRefile = false }
        refileMoves = nil

        let documents = ((try? context.fetch(FetchDescriptor<SourceDocument>())) ?? [])
            .filter { $0.isReady && $0.kind != .addedByYou && !$0.isGone }
        let entries = await Self.entries(of: documents)
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        let categories = CategoryList.current

        var folders = Set(entries.compactMap(\.current).compactMap { placement -> FolderKey? in
            categories.resolve(placement.category).map { FolderKey(category: $0, folder: placement.folder) }
        })
        var placed: [String: ModelPlacement] = [:]
        for entry in LibraryPlanner.needsModelForRefile(entries, categories: categories) {
            let existing = folders.sorted { ($0.category, $0.folder) < ($1.category, $1.folder) }
            guard let placement = await model.place(title: entry.facts.title, kind: entry.facts.kind.displayName, existing: existing, categories: categories) else { continue }
            placed[entry.id] = placement
            folders.insert(FolderKey(category: placement.category, folder: placement.folder))
        }
        let people = await resolvePeople(entries)
        let plan = await Self.apart { [placed] in LibraryPlanner.plan(entries, model: placed, people: people, categories: categories) }
        refilePlan = plan
        refileMoves = Self.moves(documents: documents.filter { !$0.isGone }, plan: plan, categories: categories)
    }

    /// The documents whose category changes. A category you renamed isn't a move.
    static func moves(documents: [SourceDocument], plan: [String: LibraryPlacement], categories: CategoryList) -> [RefileMove] {
        documents.compactMap { document in
            guard !document.placementIsYours, let target = plan[document.contentHash] else { return nil }
            let from = document.libraryCategory
            if let from, (categories.resolve(from) ?? from) == target.category { return nil }
            return RefileMove(id: document.contentHash, title: document.libraryName ?? document.title, from: from, to: target)
        }
        .sorted { ($0.to.category, $0.title) < ($1.to.category, $1.title) }
    }

    /// Saves the reviewed plan: every document gets its new place, and files in iCloud Drive › Dossier move.
    func applyRefile(context: ModelContext) async {
        let plan = refilePlan
        refileMoves = nil
        refilePlan = [:]
        guard !plan.isEmpty else { return }
        let documents = ((try? context.fetch(FetchDescriptor<SourceDocument>())) ?? []).filter { $0.isReady && !$0.isGone }
        for document in documents where !document.placementIsYours {
            if let placement = plan[document.contentHash], placement != document.placement {
                document.placement = placement
            }
        }
        if context.hasChanges { try? context.save() }
        await arrangeFiles(documents, showingPerson: LibraryPlanner.showsPeople(plan.values), context: context)
    }

    /// Drops the reviewed plan. Renamed categories and ones you deleted are still sorted out, as on any pass.
    func keepCurrentFolders(context: ModelContext) async {
        refileMoves = nil
        refilePlan = [:]
        await organize(context: context)
    }

    /// Who each document is about. The rules group documents they're sure of; when that leaves more than one
    /// person, the on-device model reviews them with their documents. Its answer is kept until the people
    /// change, so it isn't asked on every pass.
    private func resolvePeople(_ entries: [LibraryEntry]) async -> [String: String] {
        var groups = await Self.apart { PersonResolver.groups(entries) }
        if groups.count > 1 {
            let signature = Self.hash(PersonResolver.signature(of: groups))
            var decisions = Self.savedPeopleReview(for: signature)
            if decisions == nil, let answer = await model.people(groups) {
                decisions = answer
                Self.savePeopleReview(answer, for: signature)
            }
            if let decisions {
                let reviewed = await Self.apart { [groups] in PersonResolver.applying(decisions, to: groups, entries: entries) }
                if reviewed.count < groups.count { logger.info("People: \(groups.count, privacy: .public) found, \(reviewed.count, privacy: .public) after review") }
                groups = reviewed
            }
        }
        return PersonResolver.names(for: groups)
    }

    private static let peopleReviewKey = "libraryPeopleReview"

    nonisolated private struct PeopleReview: Codable {
        var signature: String
        var decisions: [PersonDecision]
    }

    private static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func savedPeopleReview(for signature: String) -> [PersonDecision]? {
        guard let data = UserDefaults.standard.data(forKey: peopleReviewKey),
              let review = try? JSONDecoder().decode(PeopleReview.self, from: data), review.signature == signature else { return nil }
        return review.decisions
    }

    /// Removes the model's answer, which holds first names. For when every document is removed.
    static func forgetPeople() {
        UserDefaults.standard.removeObject(forKey: peopleReviewKey)
    }

    private static func savePeopleReview(_ decisions: [PersonDecision], for signature: String) {
        guard let data = try? JSONEncoder().encode(PeopleReview(signature: signature, decisions: decisions)) else { return }
        UserDefaults.standard.set(data, forKey: peopleReviewKey)
    }

    /// Every document has a file in iCloud Drive › Dossier, filed and named as in the library, so the folder
    /// holds the whole vault and another device can add it in one go. Files Dossier keeps there are moved and
    /// renamed to match. A file you added from one of your own folders is copied in, and Dossier uses the copy
    /// from then on; your file stays where it is, untouched.
    private func arrangeFiles(_ documents: [SourceDocument], showingPerson: Bool, context: ModelContext) async {
        // Made-up documents don't go to your iCloud Drive.
        guard !VaultStore.isSample, let root = await LibraryFolder.findRoot() else { return }
        var copied = 0
        for document in documents where !document.isGone && !document.sourceMissing {
            guard let placement = document.placement, let bookmark = document.bookmark,
                  let file = await Self.arrange(bookmark, at: placement, showingPerson: showingPerson, modified: document.fileModifiedAt, root: root)
            else { continue }
            if file.isCopy { copied += 1 }
            // You can remove the document, or give it another file, meanwhile.
            guard !document.isGone, document.bookmark == bookmark else { continue }
            document.bookmark = file.bookmark
            document.fileName = file.name
            // The copy keeps the file's date, so it isn't taken for a changed file and read again.
            if let info = file.info {
                document.fileModifiedAt = info.modified ?? document.fileModifiedAt
                if let size = info.size { document.fileSize = size }
            }
        }
        if copied > 0 { logger.info("Copied \(copied, privacy: .public) files into the Dossier folder") }
        if context.hasChanges { try? context.save() }
        await Task.detached(priority: .utility) { LibraryFolder.removeEmptyFolders(in: root) }.value
    }

    /// A file that was just put where it belongs.
    nonisolated struct ArrangedFile: Sendable {
        var bookmark: Data
        var name: String
        var info: FileAccess.Info?
        /// A copy of a file of yours, not a file Dossier keeps.
        var isCopy: Bool
    }

    /// Puts the file behind a bookmark where it belongs. Nil when it's there already, or when it can't be done:
    /// it stays where it is then. Away from the main actor, because the answers come from the system, and for a
    /// file in iCloud they can take a while.
    @concurrent
    static func arrange(_ bookmark: Data, at placement: LibraryPlacement, showingPerson: Bool, modified: Date?, root: URL) async -> ArrangedFile? {
        guard let url = FileAccess.resolve(bookmark)?.url else { return nil }
        let target = LibraryFolder.destination(for: placement, showingPerson: showingPerson, fileExtension: url.pathExtension.lowercased(), root: root)
        let isKept = LibraryFolder.contains(url, root: root)
        let result: URL?
        if isKept {
            guard url.standardizedFileURL != target.standardizedFileURL else { return nil }
            result = LibraryFolder.move(url, to: target)
        } else {
            result = (try? FileAccess.read(url)).flatMap { LibraryFolder.copy($0, to: target, modified: modified) }
        }
        guard let result, result.standardizedFileURL != url.standardizedFileURL, let newBookmark = try? FileAccess.bookmark(for: result) else { return nil }
        return ArrangedFile(bookmark: newBookmark, name: result.lastPathComponent, info: FileAccess.info(for: result), isCopy: !isKept)
    }

    /// Your own placement for a document. Dossier keeps it from now on.
    static func setYourPlacement(_ placement: LibraryPlacement, for document: SourceDocument) {
        document.placement = placement
        document.placementIsYours = true
    }

    /// Hands a document back to Dossier to place and name.
    static func resetPlacement(of document: SourceDocument) {
        document.placement = nil
        document.placementIsYours = false
    }
}

extension SourceDocument {
    var libraryEntry: LibraryEntry {
        LibraryEntry(id: contentHash, facts: libraryFacts, current: placement, isYours: placementIsYours)
    }

    /// The non-sensitive facts the library's names are made from.
    var libraryFacts: LibraryFacts {
        let facts = CurrentFacts(self)
        let kind = kind
        let period = facts.period(of: kind)
        return LibraryFacts(
            kind: kind,
            title: title,
            givenNames: facts.text(.givenNames),
            surname: facts.text(.surname),
            category: facts.text(.uscisCategory),
            formType: facts.text(.formType),
            address: facts.text(.address),
            from: period.from,
            until: period.until,
            date: period.single,
            side: nil,
            fileExtension: (fileName as NSString).pathExtension.lowercased(),
            dateOfBirth: facts.text(.dateOfBirth).flatMap(SimpleDate.init(iso:)),
            identityKeys: facts[.alienNumber]?.fingerprint.map { ["A|" + $0.base64EncodedString()] } ?? []
        )
    }
}

/// One document that moves to another category after you change your categories.
nonisolated struct RefileMove: Identifiable, Equatable, Sendable {
    /// The document's content hash.
    var id: String
    var title: String
    /// Its category before, as saved. Nil when it had no place yet.
    var from: String?
    var to: LibraryPlacement
}
