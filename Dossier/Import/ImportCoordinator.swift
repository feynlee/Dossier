import Foundation
import Observation
import os
import SwiftData
import UIKit

/// Reads the files you add to the vault, one at a time: download from iCloud if needed, read the pages
/// locally, extract with PCC, verify, and save one sealed result per file. Only files you added are read; a
/// file that changed since it was read is read again and its old result replaced.
@Observable
final class ImportCoordinator {
    private(set) var isRunning = false
    /// The document being read and how many are left, for progress.
    private(set) var current: (name: String, remaining: Int)?
    /// Files you picked that Dossier can't read (Word documents…), from the last add.
    private(set) var unsupportedFiles: [String] = []
    /// Files you added that were already in the vault, from the last add.
    private(set) var duplicates: [KnownFile] = []
    /// Files you added past the free documents. They wait here, not saved, until you unlock more or let them go.
    private(set) var held: [SourceDocument] = []
    /// How many of the duplicates were noticed only while they were being read, after you were told they were added.
    private(set) var copiesFound = 0
    private(set) var lastEngine: ExtractionEngine?
    /// Files you chose to read with Private Cloud Compute when it's back, and when it said it would be.
    private(set) var waitingForCloud = 0
    private(set) var cloudStatus: String?

    @ObservationIgnored private let extractor = DocumentExtractor()
    /// Places and names documents in the library after each pass.
    @ObservationIgnored let organizer = LibraryOrganizer()
    @ObservationIgnored private let sealer: Sealer
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Set when files are added or queued while a pass is reading, so another pass picks them up.
    @ObservationIgnored private var needsAnotherPass = false
    /// Your choice when a pass was last asked for.
    @ObservationIgnored private var prefersPrivateCloud = true
    /// Counts the passes, so that one that was stopped doesn't end the one after it.
    @ObservationIgnored private var passes = 0
    @ObservationIgnored private let logger = Logger(subsystem: "liziyue.Dossier", category: "Import")

    @ObservationIgnored private let unlimited: Unlimited

    init(sealer: Sealer = .shared, unlimited: Unlimited = .shared) {
        self.sealer = sealer
        self.unlimited = unlimited
    }

    /// How often to look again while iCloud is still downloading files: every 15 seconds for the first five
    /// minutes, then every minute until everything has arrived. Checks also run each time the app opens.
    static func recheckDelay(after rechecks: Int) -> Duration {
        rechecks < 20 ? .seconds(15) : .seconds(60)
    }

    /// A file you added that was already in the vault.
    struct KnownFile: Equatable {
        var file: String
        /// What the document is called in the vault.
        var name: String

        init(_ file: String, as document: SourceDocument) {
            self.file = file
            name = document.libraryName ?? document.title
        }
    }

    // MARK: Adding

    /// Adds files you picked and starts reading them. Pass the folder when the files came from a folder you
    /// picked. Files past the free documents are held, unless there is no way to show the unlock screen. Returns how
    /// many were added.
    /// What you chose for a file in the add sheet before it's read.
    struct AddOptions {
        /// Fields for the file; nil uses its category's rule or the default.
        var fields: ReadingFields?
        /// What it seemed to be before reading.
        var guess: FileGuess?
    }

    @discardableResult
    func add(
        _ urls: [URL], within folder: URL? = nil, options: [URL: AddOptions] = [:], waitForCloud: Bool = false, holdsExtra: Bool = true,
        context: ModelContext, preferPrivateCloud: Bool
    ) -> Int {
        // Only a document with the same file name can have the same file. The system takes a while to find a file,
        // above all one in iCloud, so the others aren't looked for. One that you renamed is noticed when it's read.
        let names = urls.map(\.lastPathComponent)
        let existing = (try? context.fetch(FetchDescriptor<SourceDocument>(predicate: #Predicate { names.contains($0.fileName) }))) ?? []
        let existingPaths = Dictionary(existing.compactMap { document in
            document.bookmark.flatMap(FileAccess.resolve).map { ($0.url.standardizedFileURL.path, document) }
        }, uniquingKeysWith: { first, _ in first })
        dismissUnsupported()
        dismissDuplicates()
        let room = unlimited.room(in: context)
        var added = 0
        for url in urls {
            guard FileAccess.isReadable(url) else {
                unsupportedFiles.append(url.lastPathComponent)
                continue
            }
            if let known = existingPaths[url.standardizedFileURL.path] {
                duplicates.append(KnownFile(url.lastPathComponent, as: known))
                continue
            }
            do {
                let bookmark = try FileAccess.bookmark(for: url, within: folder)
                let document = SourceDocument.pending(fileName: url.lastPathComponent, bookmark: bookmark)
                if let chosen = options[url] {
                    document.ownFields = chosen.fields
                    document.guessedType = chosen.guess?.type
                    document.guessedCategory = chosen.guess?.category
                }
                document.waitsForCloud = waitForCloud && preferPrivateCloud
                guard added < room else {
                    if holdsExtra { held.append(document) }
                    continue
                }
                context.insert(document)
                added += 1
            } catch {
                logger.error("Couldn't bookmark a file: \(error.localizedDescription, privacy: .public)")
                unsupportedFiles.append(url.lastPathComponent)
            }
        }
        try? context.save()
        start(context: context, preferPrivateCloud: preferPrivateCloud)
        return added
    }

    /// Adds the files that waited, now that there is room for them.
    func addHeld(context: ModelContext, preferPrivateCloud: Bool) {
        for document in held { context.insert(document) }
        held = []
        try? context.save()
        start(context: context, preferPrivateCloud: preferPrivateCloud)
    }

    func dropHeld() { held = [] }

    /// Closes the message about files Dossier can't read.
    func dismissUnsupported() {
        unsupportedFiles = []
    }

    /// Closes the message about files that were already in the vault.
    func dismissDuplicates() {
        duplicates = []
        copiesFound = 0
    }

    /// Whether the vault has this very file, byte for byte, and can still open its own. Asked before a copy is
    /// saved, so you don't choose a place for a file you already have.
    func hasFile(_ url: URL, context: ModelContext) async -> Bool {
        guard let hash = try? await Self.load(url).hash else { return false }
        let found = try? context.fetch(FetchDescriptor<SourceDocument>(predicate: #Predicate { $0.contentHash == hash })).first
        return found.map { !$0.isGone && !$0.sourceMissing && $0.state != .failed } ?? false
    }

    /// Reads a document again from its file.
    func reread(_ document: SourceDocument, context: ModelContext, preferPrivateCloud: Bool) {
        reread([document], context: context, preferPrivateCloud: preferPrivateCloud)
    }

    /// Reads documents again from their files, replacing what was read. What you confirmed or corrected stays. When the
    /// file has changed and says something else, you're asked which is right.
    func reread(_ documents: [SourceDocument], context: ModelContext, preferPrivateCloud: Bool) {
        for document in documents where Self.canReread(document) {
            askedToRead.insert(document.contentHash)
            document.state = .queued
            document.failureReason = nil
        }
        try? context.save()
        start(context: context, preferPrivateCloud: preferPrivateCloud)
    }

    /// An exact copy of another document isn't read until you choose between them: reading it would choose for you.
    private static func canReread(_ document: SourceDocument) -> Bool {
        document.bookmark != nil && !(document.state == .awaitingDecision && document.contentHash.hasPrefix(SourceDocument.pendingPrefix))
    }

    /// How Read Again chooses fields for each document.
    enum FieldChoice {
        /// Each keeps its own fields, its category's rule or the default.
        case same
        /// These fields become each document's own.
        case own(ReadingFields)
        /// Each uses its category's rule: its own fields are removed.
        case categoryRule
        /// What Dossier thinks is important: own fields are removed and rules aren't used.
        case standard
    }

    /// Reads documents again with the fields you chose.
    func reread(_ documents: [SourceDocument], fields choice: FieldChoice, context: ModelContext, preferPrivateCloud: Bool) {
        for document in documents where Self.canReread(document) {
            switch choice {
            case .same: break
            case .own(let fields): document.ownFields = fields
            case .categoryRule: document.ownFields = nil
            // An empty set of own fields that reads everything useful: the default, even in a category with a rule.
            case .standard: document.ownFields = ReadingFields()
            }
            askedToRead.insert(document.contentHash)
            document.state = .queued
            document.failureReason = nil
            document.waitsForCloud = false
        }
        try? context.save()
        start(context: context, preferPrivateCloud: preferPrivateCloud)
    }

    // MARK: Processing

    func start(context: ModelContext, preferPrivateCloud: Bool) {
        prefersPrivateCloud = preferPrivateCloud
        // A pass is already reading: it took its queue when it began, so ask for another pass for the files
        // added since. Without this, files added while others were being read waited until the next launch.
        guard !isRunning else {
            needsAnotherPass = true
            return
        }
        task?.cancel()
        task = Task {
            var rechecks = 0
            while !Task.isCancelled {
                needsAnotherPass = false
                let waiting = await run(context: context, preferPrivateCloud: prefersPrivateCloud)
                if needsAnotherPass { continue }
                guard waiting > 0 || waitingForCloud > 0 else { break }
                // Files still downloading from iCloud: look again until they arrive. Files waiting for Private
                // Cloud Compute: look every two minutes until it can be used.
                try? await Task.sleep(for: waiting > 0 ? Self.recheckDelay(after: rechecks) : .seconds(120))
                rechecks += 1
            }
        }
    }

    func cancel() {
        task?.cancel()
        passes += 1
        needsAnotherPass = false
        isRunning = false
        current = nil
    }

    /// One pass over the queue. Returns how many files are still downloading.
    private func run(context: ModelContext, preferPrivateCloud: Bool) async -> Int {
        passes += 1
        let pass = passes
        isRunning = true
        defer {
            if pass == passes {
                isRunning = false
                current = nil
            }
        }
        migrateFolderDocuments(context: context)
        if !UserDefaults.standard.bool(forKey: Self.sealedNumbersKey), UIApplication.shared.isProtectedDataAvailable,
           (try? await sealNumbers(context: context)) != nil {
            UserDefaults.standard.set(true, forKey: Self.sealedNumbersKey)
        }

        let all = (try? context.fetch(FetchDescriptor<SourceDocument>(sortBy: [SortDescriptor(\.ingestedAt)]))) ?? []
        // Nobody asked to read these again. When this pass does, Dossier is newer now, or the file was edited.
        let ready = all.filter(\.isReady)
        await checkSources(all)
        // Files waiting for Private Cloud Compute stay queued until it can be used.
        let status = preferPrivateCloud ? await DocumentExtractor.checkPrivateCloud() : nil
        if cloudStatus != status { cloudStatus = status }
        // You can remove documents while their files are looked at.
        let documents = all.filter { !$0.isGone }
        stopWaitingForRemoved(documents)
        let outdated = outdated(documents, canUsePrivateCloud: preferPrivateCloud && !privateCloudFailed && status == nil)
        for document in documents where document.waitsForCloud && (status == nil || !preferPrivateCloud) {
            document.waitsForCloud = false
        }
        let waitingCount = documents.filter(\.waitsForCloud).count
        if waitingForCloud != waitingCount { waitingForCloud = waitingCount }
        var queue = documents.filter { [.queued, .downloading, .reading].contains($0.state) && !$0.waitsForCloud } + outdated
        var waiting = 0

        while !queue.isEmpty, !Task.isCancelled {
            let document = queue.removeFirst()
            // Removed from the vault while waiting.
            guard !document.isGone else { continue }
            let file = await Self.find(document.bookmark)
            guard !document.isGone else { continue }
            guard let resolved = file?.resolved else {
                couldNotRead(document, hash: nil, wasAsked: askedToRead.remove(document.contentHash) != nil, Self.fileNotFound)
                continue
            }
            if let refreshed = resolved.refreshed { document.bookmark = refreshed }
            let info = file?.info
            let isOwnIdea = !askedToRead.contains(document.contentHash) && ready.contains { $0 === document }

            if info?.isDownloaded == false || info?.downloadError != nil {
                await Self.requestDownload(resolved.url)
                guard !document.isGone else { continue }
                if waitForFile(of: document, isOwnIdea: isOwnIdea, error: info?.downloadError) { waiting += 1 }
                continue
            }

            current = (document.fileName, queue.count)
            document.state = .reading
            try? context.save()
            let wasAsked = askedToRead.remove(document.contentHash) != nil
            var hash: String?
            do {
                let loaded = try await Self.load(resolved.url)
                hash = loaded.hash
                guard !document.isGone else { continue }
                if let other = documents.first(where: { $0 !== document && !$0.isGone && $0.contentHash == loaded.hash }) {
                    if settle(document, sameAs: other, info: info, context: context) { queue.append(other) }
                    continue
                }
                let pages = try await PageReader.read(loaded.data, fileName: document.fileName)
                // You can remove the document while it's read: then nothing may touch it any more.
                guard !document.isGone else { continue }
                guard !pages.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                guard let source = await fieldSource(for: document, pages: pages) else { continue }
                // You can turn Private Cloud Compute off while other files are read: no page leaves after that.
                let usesPrivateCloud = preferPrivateCloud && Settings.usesPrivateCloud
                let (reading, engine) = try await extractor.extract(pages: pages, preferPrivateCloud: usesPrivateCloud, request: .reading(source.fields))
                lastEngine = engine
                if usesPrivateCloud, engine == .onDevice { privateCloudFailed = true }
                guard !document.isGone else { continue }
                document.askedFieldsJSON = source.fields?.json
                document.fieldSourceRaw = source.raw
                document.engineNote = engine == .onDevice
                    ? (usesPrivateCloud
                        ? (DocumentExtractor.privateCloudStatus() ?? "Private Cloud Compute couldn’t read it right now.")
                        : "Private Cloud Compute is off in Settings.")
                    : nil
                // A document already in the vault that's read again (after an update, or Read Again) stays
                // where it is: only a newly added file is compared with the others, and one you haven't decided about.
                let isOpen = document.contentHash.hasPrefix(SourceDocument.pendingPrefix) || document.decision != nil
                if keepsReading(of: document, insteadOf: reading, engine: engine, hash: loaded.hash, wasAsked: wasAsked) { continue }
                try save(reading, engine: engine, pages: pages, hash: loaded.hash, info: info, into: document, context: context)
                if isOpen {
                    finishDecision(document)
                    classify(document, among: documents)
                }
                // Readings you already confirmed on another document don't need confirming again.
                SharedConfirmation.apply(to: document, context: context)
                try? context.save()
            } catch {
                guard !document.isGone else { continue }
                // The iPhone locked meanwhile, and then neither the file nor the vault key opens. The document stays
                // in the queue for when you open Dossier again.
                guard UIApplication.shared.isProtectedDataAvailable else {
                    if wasAsked { askedToRead.insert(document.contentHash) }
                    document.state = isOwnIdea ? .ready : .queued
                    break
                }
                logger.error("Couldn't read \(document.fileName, privacy: .private): \(error.localizedDescription, privacy: .public)")
                couldNotRead(document, hash: hash, wasAsked: wasAsked, error.localizedDescription)
            }
        }
        if context.hasChanges { try? context.save() }
        // Every pass ends with the library up to date, including documents from before it existed.
        if !Task.isCancelled { await organizer.organize(context: context) }
        await Self.tidyPictures(context: context)
        return waiting
    }

    /// The fields to read a document with. A new file in a category that has a rule is identified from its
    /// first page first, unless that was done before it was added, so the rule applies on its first read. Nil when
    /// the document was removed meanwhile.
    private func fieldSource(for document: SourceDocument, pages: [ReadPage]) async -> FieldSource? {
        if document.ownFields == nil, document.ruleCategory == nil, !FieldRules.all.isEmpty,
           let guess = await FileIdentifier.identify(fileName: document.fileName, pages: pages), !document.isGone {
            document.guessedType = guess.type
            document.guessedCategory = guess.category
        }
        return document.isGone ? nil : document.fieldSource
    }

    /// Reads the files waiting for Private Cloud Compute on this iPhone now.
    func readWaitingNow(context: ModelContext, preferPrivateCloud: Bool) {
        let documents = (try? context.fetch(FetchDescriptor<SourceDocument>())) ?? []
        for document in documents where document.waitsForCloud { document.waitsForCloud = false }
        waitingForCloud = 0
        try? context.save()
        // Private Cloud Compute is unavailable, so these are read on this iPhone and again with it later.
        start(context: context, preferPrivateCloud: preferPrivateCloud)
    }

    /// The other useful details: the holder's (height, phone…) and their family's. Each is checked
    /// against the page text like a fact; identification numbers are sealed behind Face ID.
    private func detailFacts(
        _ details: [ReadDetail], kind: DocumentKind, pages: [ReadPage], dismissed: Set<String>, showsNumber: (String) -> Bool
    ) throws -> [Fact] {
        let pageLines = pages.map(\.lines)
        let order = Verifier.numericDateOrder(in: pageLines, kind: kind)
        var facts: [Fact] = []
        // The holder's standard facts are already read; don't repeat them as details.
        let standard = Set(FactKey.allCases.map { $0.label.lowercased() } + ["name", "full name", "date of birth", "place of birth", "nationality", "sex", "gender"])
        var seen = Set<String>()
        for detail in details.prefix(40) {
            let label = Verifier.masked(detail.label.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !label.isEmpty else { continue }
            let relation = Relation(rawValue: detail.person)
            let personName = relation == nil ? nil : detail.personName.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            if relation == nil, standard.contains(label.lowercased()) { continue }
            let id = Fact.detailID(label: label, relation: relation?.rawValue, personName: personName)
            guard !dismissed.contains(id), seen.insert(id).inserted,
                  let item = Verifier.verifyDetail(detail.value, isConfident: detail.confidence != "low", page: max(1, detail.page), pages: pageLines, order: order)
            else { continue }

            let sensitive = (detail.isNumber == "yes" && Verifier.isIdentifier(detail.value)) || showsNumber("\(label): \(item.value)")
            let fact = Fact(
                key: .detail,
                sealedValue: try sealer.seal(item.value, sensitive: sensitive),
                sealedHint: sensitive ? try sealer.seal(Verifier.hint(item.value), sensitive: false) : nil,
                status: item.status,
                check: item.check,
                page: item.page
            )
            fact.isSensitive = sensitive
            fact.label = label
            fact.relationRaw = relation?.rawValue
            fact.sealedPersonName = try personName.map { try sealer.seal($0, sensitive: false) }
            if let line = item.context, !sensitive, !showsNumber(line) {
                fact.sealedContext = try sealer.seal(line, sensitive: false)
            }
            fact.cropRevealsNumber = item.context.map(showsNumber) ?? false
            if let location = item.location, pages.indices.contains(location.page), pages[location.page].boxes.indices.contains(location.line) {
                fact.setCrop(page: location.page + 1, rect: pages[location.page].boxes[location.line])
            }
            facts.append(fact)
        }
        return facts
    }

    /// Everything else the document records (test results, vaccine doses, tax boxes), in reading order,
    /// checked against the page text like details. Identification numbers are sealed behind Face ID.
    private func contentFacts(
        _ entries: [ReadEntry], kind: DocumentKind, pages: [ReadPage], dismissed: Set<String>, showsNumber: (String) -> Bool
    ) throws -> [Fact] {
        let pageLines = pages.map(\.lines)
        let order = Verifier.numericDateOrder(in: pageLines, kind: kind)
        var facts: [Fact] = []
        var seen = Set<String>()
        for (position, entry) in entries.prefix(Self.maxEntries).enumerated() {
            let section = Verifier.masked(entry.section.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Other")
            var label = Verifier.masked(entry.label.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !label.isEmpty else { continue }
            // Two rows with the same label, such as two "Dose" rows: number them so both are kept.
            let base = label
            var number = 2
            while seen.contains(Fact.entryID(section: section, label: label)) {
                label = "\(base) (\(number))"
                number += 1
            }
            let id = Fact.entryID(section: section, label: label)
            guard !dismissed.contains(id),
                  let item = Verifier.verifyEntry(entry.value, isConfident: entry.confidence != "low", page: max(1, entry.page), pages: pageLines, order: order)
            else { continue }
            seen.insert(id)

            let sensitive = (entry.isNumber == "yes" && Verifier.isIdentifier(entry.value)) || showsNumber("\(label): \(item.value)")
            let fact = Fact(
                key: .detail,
                sealedValue: try sealer.seal(item.value, sensitive: sensitive),
                sealedHint: sensitive ? try sealer.seal(Verifier.hint(item.value), sensitive: false) : nil,
                status: item.status,
                check: item.check,
                page: item.page
            )
            fact.isSensitive = sensitive
            fact.label = label
            fact.section = section
            fact.position = position
            if let line = item.context, !sensitive, !showsNumber(line) {
                fact.sealedContext = try sealer.seal(line, sensitive: false)
            }
            fact.cropRevealsNumber = item.context.map(showsNumber) ?? false
            if let location = item.location, pages.indices.contains(location.page), pages[location.page].boxes.indices.contains(location.line) {
                fact.setCrop(page: location.page + 1, rect: pages[location.page].boxes[location.line])
            }
            facts.append(fact)
        }
        return facts
    }

    /// Enough for a vaccination booklet or a long lab report.
    static let maxEntries = 200

    /// Documents read with older instructions, or on this iPhone when Private Cloud Compute can be used now,
    /// are read again, unless you've confirmed or corrected something on them. Set when Private Cloud
    /// Compute failed during this launch, so the same documents aren't read on this iPhone over and over.
    @ObservationIgnored private var privateCloudFailed = false
    /// Documents that you asked to read again, by content hash: you're told when that doesn't work.
    @ObservationIgnored private var askedToRead: Set<String> = []
    /// Documents that couldn't be read again during this launch, by content hash.
    @ObservationIgnored private var unreadable: Set<String> = []

    private func outdated(_ documents: [SourceDocument], canUsePrivateCloud: Bool) -> [SourceDocument] {
        let wanted = canUsePrivateCloud ? DocumentExtractor.readingVersion : DocumentExtractor.readingVersion - 1
        return documents.filter { document in
            document.isReady && !document.sourceMissing && document.bookmark != nil && document.kind != .addedByYou
                && document.readVersion < wanted && !unreadable.contains(document.contentHash)
                && !document.facts.contains { $0.check == .userConfirmed }
        }
    }

    /// iCloud hasn't delivered the file. A document that Dossier reads again on its own stays in use as it is, and when
    /// iCloud can't deliver the file now, the next pass asks for it again. Returns whether to look again soon.
    /// Not private: tested without iCloud.
    func waitForFile(of document: SourceDocument, isOwnIdea: Bool, error: String?) -> Bool {
        var state: DocumentState = isOwnIdea ? .ready : .downloading
        if let error {
            let wasAsked = askedToRead.remove(document.contentHash) != nil
            guard !wasAsked, !document.facts.isEmpty else {
                fail(document, "iCloud couldn’t download it: \(error)")
                return false
            }
            state = .ready
        }
        if document.state != state { document.state = state }
        return error == nil
    }

    private static func version(readBy engine: ExtractionEngine) -> Int {
        engine == .privateCloudCompute ? DocumentExtractor.readingVersion : DocumentExtractor.readingVersion - 1
    }

    /// Dossier read the same file again on its own, and found nothing in it this time. What was read before stays: without
    /// its dates, an expired card would come back as one in use. Not private: tested without a model.
    func keepsReading(of document: SourceDocument, insteadOf reading: DocumentReading, engine: ExtractionEngine, hash: String, wasAsked: Bool) -> Bool {
        guard !wasAsked, hash == document.contentHash, !document.facts.isEmpty,
              reading.fields.isEmpty, reading.details.isEmpty, reading.contents.isEmpty, reading.travel.isEmpty else { return false }
        document.readVersion = Self.version(readBy: engine)
        document.state = .ready
        return true
    }

    /// Reading a file didn't work. A document that Dossier read again on its own (with newer instructions, say)
    /// keeps what was read from the same file before, and isn't tried again during this launch.
    /// `hash` is the file's now, or nil when it isn't there or doesn't open. Not private: tested without a model.
    func couldNotRead(_ document: SourceDocument, hash: String?, wasAsked: Bool, _ reason: String) {
        guard !wasAsked, hash == nil || hash == document.contentHash, !document.facts.isEmpty else { return fail(document, reason) }
        unreadable.insert(document.contentHash)
        document.state = .ready
    }

    private func fail(_ document: SourceDocument, _ reason: String) {
        document.state = .failed
        document.failureReason = reason
    }

    // MARK: Saving

    /// Replaces the document's result with this reading: one result per file.
    /// Not private: `HealthRecordEvaluation` saves its readings exactly as the app does.
    func save(
        _ reading: DocumentReading, engine: ExtractionEngine, pages: [ReadPage], hash: String, info: FileAccess.Info?,
        into document: SourceDocument, context: ModelContext
    ) throws {
        let pageLines = pages.map(\.lines)
        let mrz = MRZParser.find(in: pages)
        let license = pages.flatMap(\.barcodes).lazy.compactMap(AAMVAParser.parse).first
        let kind = DocumentKind(rawValue: reading.kind) ?? .other

        // Only the important facts for this kind of document are kept.
        let important = Set(kind.importantKeys)
        let inputs = reading.fields.compactMap { field -> Verifier.Input? in
            guard let key = FactKey(rawValue: field.key), important.contains(key) else { return nil }
            return Verifier.Input(key: key, value: field.value, page: max(1, field.page), isConfident: field.confidence != "low")
        }
        let verified = Verifier.verify(inputs, pages: pageLines, mrz: mrz, license: license, kind: kind).filter { important.contains($0.key) }

        // Lines that show a sensitive number: their text isn't stored and their crop needs Face ID.
        let showsNumber = { (line: String) in Verifier.line(line, showsAnyOf: verified) }

        // Everything new is made and sealed before anything old goes. The key can't be read while the iPhone is
        // locked, so sealing can fail, and then the document keeps what was read from it before.
        let dismissed = Set(document.dismissedFields)
        var facts: [Fact] = []
        for item in verified where !dismissed.contains(item.key.rawValue) {
            let fact = Fact(
                key: item.key,
                sealedValue: try sealer.seal(item.value, sensitive: item.key.isSensitive),
                sealedHint: item.key.isSensitive ? try sealer.seal(Verifier.hint(item.value), sensitive: false) : nil,
                status: item.status,
                check: item.check,
                page: item.page
            )
            if let profileKey = ProfileKey.allCases.first(where: { $0.factKey == item.key }), profileKey.isSensitive {
                fact.fingerprint = try sealer.fingerprint(Reconciler.normalize(item.value, for: profileKey))
            }
            if let alternate = item.alternate { fact.sealedAlternate = try sealer.seal(alternate, sensitive: item.key.isSensitive) }
            if let line = item.context, !item.key.isSensitive, !showsNumber(line) {
                fact.sealedContext = try sealer.seal(line, sensitive: false)
            }
            fact.cropRevealsNumber = item.context.map(showsNumber) ?? false
            // Only non-personal dates go in the clear, for sorting and expiry badges.
            if item.key.isDate, item.key != .dateOfBirth { fact.plainDate = SimpleDate(iso: item.value)?.date }
            if let location = item.location, pages.indices.contains(location.page), pages[location.page].boxes.indices.contains(location.line) {
                fact.setCrop(page: location.page + 1, rect: pages[location.page].boxes[location.line])
            }
            facts.append(fact)
        }
        facts += try detailFacts(reading.details, kind: kind, pages: pages, dismissed: dismissed, showsNumber: showsNumber)
        facts += try contentFacts(reading.contents, kind: kind, pages: pages, dismissed: dismissed, showsNumber: showsNumber)

        // Fingerprints for spotting another file of the same document later, taken while the values are in
        // the clear. Only fingerprints are stored.
        var values: [FactKey: String] = [:]
        for item in verified where values[item.key] == nil { values[item.key] = item.value }
        let rows = kind == .i94 ? reading.travel.map { "\($0.date) \($0.kind) \($0.port.uppercased())" } : []
        let plain = DocumentIdentity.plainKeys(kind: kind, values: values, travel: rows)
        let identityKey = try plain.identity.map { try sealer.fingerprint($0).base64EncodedString() }
        let versionKey = try plain.version.map { try sealer.fingerprint($0).base64EncodedString() }
        let contentSignature = try sealer.fingerprint(plain.signature).base64EncodedString()

        var travel: [TravelEvent] = []
        for row in reading.travel where kind == .i94 {
            guard let date = SimpleDate(iso: row.date) else { continue }
            travel.append(TravelEvent(
                sealedDate: try sealer.seal(date.iso, sensitive: false),
                isArrival: row.kind == "arrival",
                sealedPort: try sealer.seal(row.port.uppercased(), sensitive: false)
            ))
        }

        // The same file again: what you confirmed or corrected on it stays. An edited file, or another one: a value
        // that isn't what you confirmed is for you to check, and so is one that isn't found any more.
        let isSameFile = document.contentHash == hash
        let yours = document.facts.filter { [.userConfirmed, .differsFromYours].contains($0.check) }
        if isSameFile {
            let kept = Set(yours.map(\.fieldID))
            facts.removeAll { kept.contains($0.fieldID) }
        } else {
            try compare(facts, with: yours, readsTheSame: document.contentSignature == contentSignature)
        }
        Self.keepDestinations(of: document.travel, on: travel)

        let found = Set(facts.map(\.fieldID))
        for fact in document.facts {
            if found.contains(fact.fieldID) || !yours.contains(where: { $0 === fact }) {
                context.delete(fact)
            } else if !isSameFile {
                fact.status = .needsReview
                // Another line can be in its place now, one with a number too.
                fact.cropPage = nil
            }
        }
        for event in document.travel { context.delete(event) }

        // It turned out to be something else: the library finds another place for it, unless you chose this one.
        if document.kindRaw != kind.rawValue, !document.placementIsYours { document.placement = nil }
        Self.rehash(document, to: hash, context: context)
        document.kindRaw = kind.rawValue
        // Documents often print titles in capitals; the design system uses sentence case.
        let title = LibraryNaming.withoutNumbers(reading.title)
        document.title = title.isEmpty || title == title.uppercased() ? kind.displayName : title
        document.engineRaw = engine.rawValue
        document.pageCount = pages.count
        document.fileSize = info?.size ?? 0
        document.fileModifiedAt = info?.modified
        // When it was added, not when it was last read: the newest document's details are the ones forms use.
        if !isSameFile { document.ingestedAt = .now }
        document.readVersion = Self.version(readBy: engine)
        document.identityKey = identityKey
        document.versionKey = versionKey
        document.contentSignature = contentSignature
        for fact in facts {
            fact.document = document
            context.insert(fact)
        }
        for event in travel {
            event.document = document
            context.insert(event)
        }
        document.state = .ready
        document.failureReason = nil
        try context.save()
    }

    /// Brings what you confirmed on the file before this one to the new readings. The same value stays confirmed, and so
    /// does a correction when the pages still say what you corrected. Any other value is for you to check, with yours as
    /// its second reading.
    private func compare(_ facts: [Fact], with yours: [Fact], readsTheSame: Bool) throws {
        for before in yours {
            guard let fact = facts.first(where: { $0.fieldID == before.fieldID }) else { continue }
            // A detail can be a number in one reading and plain text in the other. Then both are numbers.
            if fact.isSensitive != before.isSensitive {
                try sealAsNumber(fact)
                try sealAsNumber(before)
            }
            // When you haven't chosen since the last reading, yours is still the second one.
            let isOpen = before.check == .differsFromYours
            guard let value = isOpen ? before.sealedAlternate : before.sealedValue else { continue }
            let text = fact.isSensitive ? nil : VaultReader.open(value)
            guard fact.isSensitive || text != nil else { continue }

            let isSame: Bool?
            if let text {
                let readings = [VaultReader.value(of: fact), VaultReader.alternate(of: fact, context: nil)].compactMap { $0 }
                isSame = readings.contains { Verifier.matches(text, $0, key: fact.key) }
            } else if !isOpen, let old = before.fingerprint, let new = fact.fingerprint {
                isSame = old == new
            } else {
                // Two numbers with the same end can be the same one. Without Face ID nothing tells.
                isSame = !isOpen && VaultReader.masked(before) == VaultReader.masked(fact) ? nil : false
            }

            let staysConfirmed = isSame == true || (readsTheSame && before.status == .verified && fact.key != .detail)
            // Check digits or a barcode say that a number or a date is right. For any other value, only you can.
            if !staysConfirmed, fact.key.isMonospaced, [.mrz, .barcode, .conflict].contains(fact.check) { continue }
            if staysConfirmed || isSame == nil {
                fact.sealedValue = value
                fact.sealedHint = before.sealedHint
                fact.fingerprint = before.fingerprint
                if fact.key.isDate, fact.key != .dateOfBirth { fact.plainDate = text.flatMap(SimpleDate.init(iso:))?.date }
                FactEditor.markConfirmed(fact)
                if !staysConfirmed { fact.status = .needsReview }
            } else {
                fact.status = .needsReview
                fact.check = .differsFromYours
                fact.sealedAlternate = value
            }
        }
    }

    /// Seals the value of a detail that was plain text until now.
    private func sealAsNumber(_ fact: Fact) throws {
        guard !fact.isSensitive, let value = VaultReader.value(of: fact) else { return }
        let sealed = try sealer.seal(value, sensitive: true)
        fact.sealedHint = try sealer.seal(Verifier.hint(value), sensitive: false)
        fact.sealedAlternate = try VaultReader.alternate(of: fact, context: nil).map { try sealer.seal($0, sensitive: true) }
        fact.sealedValue = sealed
        fact.sealedContext = nil
        fact.isSensitive = true
    }

    /// Where you said you went belongs to the trip, not to one reading of it. Departures on the same day are the
    /// same trip.
    private static func keepDestinations(of before: [TravelEvent], on events: [TravelEvent]) {
        let known = before.filter { !$0.isArrival && $0.sealedDestination != nil }
        guard !known.isEmpty else { return }
        let places = Dictionary(known.compactMap { event in
            VaultReader.open(event.sealedDate).map { ($0, event.sealedDestination) }
        }, uniquingKeysWith: { first, _ in first })
        for event in events where !event.isArrival && event.sealedDestination == nil {
            if let place = VaultReader.open(event.sealedDate).flatMap({ places[$0] }) { event.sealedDestination = place }
        }
    }

    // MARK: Same document, several files

    /// Settles a file that is, byte for byte, one that's already in the vault, in another place. There's nothing
    /// new to read and nothing to ask: the file you just added is let go, and the document in the vault stays
    /// with everything you confirmed. It gets the new file only when its own is gone. Returns whether that
    /// document must be read again, because reading it failed.
    func settle(_ copy: SourceDocument, sameAs other: SourceDocument, info: FileAccess.Info?, context: ModelContext) -> Bool {
        // The new file's own size and date, so a later change to it is noticed.
        copy.fileSize = info?.size ?? 0
        copy.fileModifiedAt = info?.modified
        guard copy.contentHash.hasPrefix(SourceDocument.pendingPrefix) else {
            // Not a new file: a document of its own, whose file now holds another document's pages. Ask which
            // file to keep. What it showed when it was read is gone, and so is the hash of that.
            Self.rehash(copy, to: "\(SourceDocument.pendingPrefix)\(UUID().uuidString)", context: context)
            copy.state = .awaitingDecision
            copy.decisionRaw = "duplicate"
            copy.relatedHash = other.contentHash
            copy.kindRaw = other.kindRaw
            copy.title = other.title
            try? context.save()
            return false
        }
        duplicates.append(KnownFile(copy.fileName, as: other))
        copiesFound += 1
        let hadFailed = other.state == .failed
        if other.sourceMissing || (hadFailed && other.failureReason == Self.fileNotFound) {
            moveFile(of: copy, to: other, context: context)
        } else {
            context.delete(copy)
        }
        if hadFailed {
            other.state = .queued
            other.failureReason = nil
        }
        try? context.save()
        return hadFailed
    }

    /// Why a document failed whose file isn't there.
    static let fileNotFound = "The file can’t be found. It may have been moved or deleted."

    /// Makes one document's file the source of another with the same content, and removes the first. The facts,
    /// and anything you confirmed, stay.
    private func moveFile(of document: SourceDocument, to other: SourceDocument, context: ModelContext) {
        let (bookmark, name, size, modified, hash) = (document.bookmark, document.fileName, document.fileSize, document.fileModifiedAt, document.contentHash)
        context.delete(document)
        try? context.save()
        other.bookmark = bookmark
        other.fileName = name
        other.fileSize = size
        other.fileModifiedAt = modified
        // An exact copy has no hash of its own ("pending-…"): the content is the same, so keep the hash.
        if !hash.hasPrefix(SourceDocument.pendingPrefix) { Self.rehash(other, to: hash, context: context) }
        other.sourceMissing = false
        other.missingAcknowledged = false
    }

    /// Compares a newly read document with the rest of the vault. A duplicate or an update waits for you to
    /// choose; a renewal (same number, new dates) is simply another document.
    func classify(_ document: SourceDocument, among documents: [SourceDocument]) {
        guard document.keys.identity != nil else { return }
        var found: (match: DocumentMatch, other: SourceDocument)?
        for other in documents where other !== document && !other.isGone && other.isReady && other.kind == document.kind {
            guard !document.keptAlongside.contains(other.contentHash), !other.keptAlongside.contains(document.contentHash) else { continue }
            let match = DocumentIdentity.match(document.keys, against: other.keys)
            // Every travel history has the same keys, so a family member's looks like a newer one of yours.
            if match != .none, document.kind == .i94, document.namesSomeoneElse(than: other) { continue }
            if match == .duplicate { found = (match, other); break }
            if match == .update, found == nil { found = (match, other) }
        }
        guard let found else { return }
        document.state = .awaitingDecision
        document.decisionRaw = found.match == .duplicate ? "duplicate" : "update"
        document.relatedHash = found.other.contentHash
    }

    enum Decision {
        /// Duplicate: keep the file already in the vault; forget the new one.
        case keepExisting
        /// Duplicate: use the new file as the source, keeping everything already confirmed.
        case useNewFile
        /// Update: the new file replaces the old document.
        case replace
        /// Update: keep both as separate documents.
        case keepBoth
        /// Update: don't add the new file.
        case discardNew
    }

    func resolve(_ document: SourceDocument, with decision: Decision, context: ModelContext) {
        let other = document.relatedHash.flatMap { hash in
            try? context.fetch(FetchDescriptor<SourceDocument>(predicate: #Predicate { $0.contentHash == hash })).first
        }
        var freed = [document]
        switch decision {
        case .keepExisting, .discardNew:
            context.delete(document)
        case .useNewFile:
            if let other {
                moveFile(of: document, to: other, context: context)
            } else {
                finishDecision(document)
            }
        case .replace:
            finishDecision(document)
            if let other { freed += replace(other, with: document, context: context) }
        case .keepBoth:
            if let other { document.keptAlongside.append(other.contentHash) }
            finishDecision(document)
        }
        try? context.save()
        // An exact copy isn't read until you choose.
        if freed.contains(where: { !$0.isGone && $0.state == .queued }) { start(context: context, preferPrivateCloud: Settings.usesPrivateCloud) }
    }

    /// Puts a newer version in the place of the old document: its place among the Key documents and in the library
    /// when you chose them, no reminders when you turned them off, and where you went on each trip. Returns the
    /// other files that waited for you to compare them with the old one: now they may update this one.
    private func replace(_ old: SourceDocument, with document: SourceDocument, context: ModelContext) -> [SourceDocument] {
        let (hash, newHash) = (old.contentHash, document.contentHash)
        if KeyDocuments.current.mentions(hash) { KeyDocuments.update { $0.rename(hash, to: newHash) } }
        if old.placementIsYours, !document.placementIsYours, let placement = old.placement { LibraryOrganizer.setYourPlacement(placement, for: document) }
        if old.remindersOff { document.remindersOff = true }
        Self.keepDestinations(of: old.travel, on: document.travel)
        PagePictures.shared.forget(hash)
        context.delete(old)
        let waiting = ((try? context.fetch(FetchDescriptor<SourceDocument>())) ?? []).filter { $0.state == .awaitingDecision && $0.relatedHash == hash }
        for other in waiting {
            finishDecision(other)
            if other.isReady { classify(other, among: [document]) }
        }
        return waiting
    }

    /// Gives a document its new content hash (its file changed, after Edit Pages say) and moves everything
    /// keyed by the old one along: its place in Key documents, and "Keep both" and "Same as" links on others.
    static func rehash(_ document: SourceDocument, to hash: String, context: ModelContext) {
        let old = document.contentHash
        document.contentHash = hash
        guard old != hash else { return }
        if old.hasPrefix(SourceDocument.pendingPrefix) { PagePictures.shared.rename(old, to: hash) } else { PagePictures.shared.forget(old) }
        if KeyDocuments.current.mentions(old) { KeyDocuments.update { $0.rename(old, to: hash) } }
        let others = (try? context.fetch(FetchDescriptor<SourceDocument>())) ?? []
        for other in others where other !== document {
            if other.relatedHash == old { other.relatedHash = hash }
            if other.keptAlongside.contains(old) {
                other.keptAlongside = other.keptAlongside.map { $0 == old ? hash : $0 }
            }
        }
    }

    // MARK: Removing

    /// Removes documents and everything read from them. The files themselves aren't touched. A file that was
    /// waiting for you to choose between it and a removed document becomes a document of its own.
    func remove(_ removed: [SourceDocument], context: ModelContext, preferPrivateCloud: Bool) {
        let hashes = Set(removed.map(\.contentHash))
        let all = (try? context.fetch(FetchDescriptor<SourceDocument>())) ?? []
        var requeued = false
        for document in all where document.state == .awaitingDecision && !hashes.contains(document.contentHash) {
            guard let related = document.relatedHash, hashes.contains(related) else { continue }
            if document.decision == .duplicate {
                // An exact copy isn't read until you choose, so read it now.
                finishDecision(document)
                document.state = .queued
                requeued = true
            } else {
                finishDecision(document)
            }
        }
        for document in removed { context.delete(document) }
        for hash in hashes { PagePictures.shared.forget(hash) }
        try? context.save()
        if requeued { start(context: context, preferPrivateCloud: preferPrivateCloud) }
    }

    /// Removes every document, everything read from them, your edits, and the encryption keys, so nothing
    /// Dossier stored can be read again. The files themselves aren't touched.
    func removeAll(context: ModelContext) {
        cancel()
        Self.deleteAllRecords(context: context)
        VaultKeys.shared.destroyAll()
        VaultReader.forgetAll()
        AutoFillStore.clear()
        ReminderScheduler.shared.clear()
        // Names, content hashes and copies of files that aren't in the vault itself.
        LibraryOrganizer.forgetPeople()
        UserDefaults.standard.removeObject(forKey: KeyDocuments.storageKey)
        Task {
            await LibraryPublisher.remove()
            await KnowledgeIndexer.clear()
            await Task.detached(priority: .utility) { UploadFiles.clear() }.value
        }
        FolderAccess.forgetLegacyFolders()
        dismissUnsupported()
        dismissDuplicates()
        lastEngine = nil
    }

    /// Deleted one by one, not with a batch delete, so screens showing these records update instead of
    /// reading records that no longer exist.
    static func deleteAllRecords(context: ModelContext) {
        for document in (try? context.fetch(FetchDescriptor<SourceDocument>())) ?? [] { context.delete(document) }
        for fact in (try? context.fetch(FetchDescriptor<Fact>())) ?? [] { context.delete(fact) }
        for event in (try? context.fetch(FetchDescriptor<TravelEvent>())) ?? [] { context.delete(event) }
        for override in (try? context.fetch(FetchDescriptor<ProfileOverride>())) ?? [] { context.delete(override) }
        try? context.save()
    }

    /// A file that waits for you to compare it with a document that's gone has nothing left to compare. `remove`
    /// sees to this at once; a document can also go another way. Not private: tested.
    func stopWaitingForRemoved(_ documents: [SourceDocument]) {
        let hashes = Set(documents.map(\.contentHash))
        for document in documents where document.state == .awaitingDecision {
            if let related = document.relatedHash, hashes.contains(related) { continue }
            finishDecision(document)
        }
    }

    private func finishDecision(_ document: SourceDocument) {
        // An exact copy isn't read until you choose, so there may be nothing to show yet.
        document.state = document.contentHash.hasPrefix(SourceDocument.pendingPrefix) ? .queued : .ready
        document.decisionRaw = nil
        document.relatedHash = nil
    }

    /// Removes page pictures of documents that are gone, however they went.
    private static func tidyPictures(context: ModelContext) async {
        guard !Task.isCancelled, let documents = try? context.fetch(FetchDescriptor<SourceDocument>()) else { return }
        let hashes = Set(documents.map(\.contentHash))
        await Task.detached(priority: .utility) { PagePictures.shared.keepOnly(hashes) }.value
    }

    // MARK: Source files

    /// Notices files that were deleted, follows files that were moved, and queues files that you edited since
    /// they were read (see `SourceCheck`).
    private func checkSources(_ documents: [SourceDocument]) async {
        for document in documents where !document.isGone {
            guard let bookmark = document.bookmark else {
                let isMissing = !document.relativePath.isEmpty
                if document.sourceMissing != isMissing { document.sourceMissing = isMissing }
                continue
            }
            let check = await SourceCheck.of(bookmark)
            guard !Task.isCancelled else { return }
            // You can remove the document, or give it another file, while this one is looked at.
            if !document.isGone, document.bookmark == bookmark { check.apply(to: document) }
        }
    }

    /// Gives a document a new source file (after its file was removed) and reads it again.
    func attach(_ url: URL, within folder: URL? = nil, to document: SourceDocument, context: ModelContext, preferPrivateCloud: Bool) throws {
        document.bookmark = try FileAccess.bookmark(for: url, within: folder)
        document.fileName = url.lastPathComponent
        document.sourceMissing = false
        document.missingAcknowledged = false
        document.state = .queued
        try context.save()
        start(context: context, preferPrivateCloud: preferPrivateCloud)
    }

    // MARK: Earlier versions

    /// Earlier versions found files through folders. Give each of those documents a bookmark to its own file,
    /// so it can be shown and re-read like a file you added.
    private func migrateFolderDocuments(context: ModelContext) {
        guard FolderAccess.hasLegacyFolders else { return }
        let folders = FolderAccess.legacyFolders()
        let documents = (try? context.fetch(FetchDescriptor<SourceDocument>())) ?? []
        for document in documents where document.bookmark == nil && !document.relativePath.isEmpty {
            let candidates = folders.filter { document.folderID.isEmpty || $0.id == document.folderID }
            for folder in candidates {
                let url = folder.url.appending(path: document.relativePath)
                if let bookmark = try? FileAccess.bookmark(for: url, within: folder.url),
                   FileAccess.resolve(bookmark) != nil {
                    document.bookmark = bookmark
                    break
                }
            }
        }
        try? context.save()
        FolderAccess.forgetLegacyFolders()
    }

    private static let sealedNumbersKey = "hasSealedNumbers"

    /// Earlier versions kept a number as an ordinary value when it wasn't alone in its row. Seals those, so that no
    /// document has to be read again for it. Titles and the names of rows are plain text: there the number goes.
    func sealNumbers(context: ModelContext) async throws {
        var turns = ShortTurns()
        for document in try context.fetch(FetchDescriptor<SourceDocument>()) {
            await turns.pause()
            // You can remove a document meanwhile.
            guard !document.isGone else { continue }
            let title = LibraryNaming.withoutNumbers(document.title)
            if title != document.title { document.title = title.isEmpty ? document.kind.displayName : title }
            let dismissed = document.dismissedFields.map(Verifier.masked)
            if dismissed != document.dismissedFields { document.dismissedFields = dismissed }
            for fact in document.facts {
                if let line = VaultReader.context(of: fact), !Verifier.numbers(in: line).isEmpty {
                    fact.sealedContext = nil
                    fact.cropRevealsNumber = true
                }
                guard fact.key == .detail else { continue }
                let label = fact.label.map(Verifier.masked), section = fact.section.map(Verifier.masked)
                if label != fact.label { fact.label = label }
                if section != fact.section { fact.section = section }
                if let value = VaultReader.value(of: fact), !Verifier.numbers(in: "\(label ?? ""): \(value)").isEmpty { try sealAsNumber(fact) }
            }
        }
        if context.hasChanges { try context.save() }
    }

    // MARK: Off the main actor

    /// The file behind a bookmark, and what iCloud and the file system say about it.
    @concurrent
    private static func find(_ bookmark: Data?) async -> (resolved: (url: URL, refreshed: Data?), info: FileAccess.Info?)? {
        guard let resolved = bookmark.flatMap({ FileAccess.resolve($0) }) else { return nil }
        return (resolved, FileAccess.info(for: resolved.url))
    }

    @concurrent
    private static func requestDownload(_ url: URL) async {
        FileAccess.requestDownload(url)
    }

    @concurrent
    private static func load(_ url: URL) async throws -> (data: Data, hash: String) {
        let data = try FileAccess.read(url)
        return (data, FileAccess.contentHash(data))
    }
}
