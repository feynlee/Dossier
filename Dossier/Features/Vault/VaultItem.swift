import Foundation
import SwiftData

/// A document as plain values, copied each time the documents change. A stored document is slow to read and its
/// values are sealed, so the Vault draws from copies: scrolling, typing and dragging never go back to the
/// database.
nonisolated struct VaultItem: Identifiable, Hashable, Sendable {
    let id: PersistentIdentifier
    /// The file's content hash. Key documents, drags and the card's flight go by it.
    let hash: String
    let kind: DocumentKind
    let state: DocumentState
    let decision: DocumentMatch?
    let title: String
    let fileName: String
    /// Its file, for the pictures of its first page.
    let bookmark: Data?
    /// Its pages show a number that Face ID protects.
    let showsNumber: Bool
    /// Whose it is, in the library.
    let person: String?
    let placement: LibraryPlacement?
    /// Its name in the library, or its title until it has one.
    let name: String
    let failureReason: String?
    let isFileMissing: Bool
    /// Its file is gone, and you haven't said yet to keep it without one.
    let asksForFile: Bool
    /// Fields that Dossier wasn't sure about.
    let toCheck: Int
    /// Read, or being read again with what was read before.
    let hasBeenRead: Bool
    let expiry: SimpleDate?
    /// From this document alone, without its renewals.
    let badge: TileBadge
    let period: DocumentPeriod
    let entry: DocumentLifecycle.Entry
    /// What its card shows. Only for documents that can be Key documents.
    let card: CardDetails?

    struct CardDetails: Hashable, Sendable {
        /// The document number, or the A-Number.
        var number: FieldValue?
        /// Given names, then surname, as printed.
        var holder: String?
    }

    /// Copies a document. Each of its properties and facts is read once.
    @MainActor
    init(_ document: SourceDocument, keys: KeyDocuments = KeyDocuments(), dates: Dates = Dates()) {
        let facts = CurrentFacts(document)
        let hash = document.contentHash, kind = document.kind, state = document.state
        let title = document.title, placement = document.placement
        let expiryDate = facts[.expiryDate]?.plainDate
        let isFileMissing = document.sourceMissing
        let hasBeenRead = state == .ready || (!facts.isEmpty && state != .failed && state != .awaitingDecision)
        let period = facts.period(of: kind)

        id = document.persistentModelID
        self.hash = hash
        self.kind = kind
        self.state = state
        decision = document.decision
        self.title = title
        fileName = document.fileName
        bookmark = document.bookmark
        showsNumber = facts.showsNumber
        person = document.libraryPerson
        self.placement = placement
        name = document.libraryName ?? title
        failureReason = document.failureReason
        self.isFileMissing = isFileMissing
        asksForFile = isFileMissing && !document.missingAcknowledged && state != .awaitingDecision
        toCheck = facts.toCheck
        self.hasBeenRead = hasBeenRead
        expiry = expiryDate.map { SimpleDate(utc: $0) }
        badge = switch state {
        case .queued, .downloading, .reading: .reading
        case .failed, .awaitingDecision: .review
        case .ready:
            if isFileMissing || facts.toCheck > 0 {
                .review
            } else if let expiryDate, expiryDate < dates.soon {
                .expiring
            } else {
                .verified
            }
        }
        self.period = period
        entry = DocumentLifecycle.entry(
            id: hash, kind: kind, person: placement?.person,
            nationality: kind == .passport ? facts[.nationality].flatMap { VaultReader.value(of: $0) } : nil,
            address: kind == .lease ? facts.text(.address) : nil,
            expiry: expiryDate, period: period, isReady: state == .ready, isRead: hasBeenRead, now: dates.now
        )
        card = keys.canContain(hash: hash, kind: kind) ? CardDetails(
            number: (facts[.documentNumber] ?? facts[.alienNumber]).flatMap(FieldValue.init),
            holder: WalletText.name(given: facts.text(.givenNames), surname: facts.text(.surname))
        ) : nil
    }

    /// The dates that a pass over the documents compares with, worked out once for all of them.
    struct Dates {
        let now: Date
        /// Documents that end before this are expiring soon.
        let soon: Date
        var today: SimpleDate { SimpleDate(utc: now) }
        var soonDay: SimpleDate { SimpleDate(utc: soon) }

        init(now: Date = .now) {
            self.now = now
            soon = Calendar.current.date(byAdding: .month, value: 6, to: now) ?? now
        }
    }
}

// MARK: Text and badges

nonisolated extension VaultItem {
    /// The badge for this document given its status: reading and review first, then renewed or expired, then
    /// expiring soon. A document whose renewal is waiting doesn't warn that it's expiring.
    func badge(_ status: DocumentLifecycle.Status) -> TileBadge {
        guard badge == .verified || badge == .expiring else { return badge }
        return switch status {
        case .renewed: .renewed
        case .expired: .expired
        case .renewing: .verified
        case .current: badge
        }
    }

    /// The document as a row, for its status in the whole vault. Without one, it goes by its own expiry date.
    func row(_ status: DocumentLifecycle.Status? = nil) -> VaultRow {
        let status = status ?? entry.status
        let (subtitle, tone) = rowSubtitle(status)
        return VaultRow(
            id: id, hash: hash, symbol: state == .ready || state == .awaitingDecision ? kind.symbol : "doc",
            badge: badge(status), title: title, subtitle: subtitle, tone: tone, name: name
        )
    }

    private func rowSubtitle(_ status: DocumentLifecycle.Status) -> (String, SubtitleTone) {
        switch state {
        case .queued: return ("Waiting to be read", .plain)
        case .downloading: return ("Downloading from iCloud", .plain)
        case .reading: return ("Reading…", .plain)
        case .failed: return ("Couldn’t read: \(failureReason ?? "unknown error")", .warning)
        case .awaitingDecision:
            return (decision == .duplicate ? "Same as a document in your vault · choose a file" : "Updated version · replace the old one?", .plain)
        case .ready: break
        }
        if isFileMissing { return ("File removed · attach a new one", .warning) }
        if toCheck > 0 { return (toCheck == 1 ? "1 field needs a look" : "\(toCheck) fields need a look", .plain) }
        switch status {
        case .renewed(let ended):
            // The end that counts is when the renewal started, not the date printed on this one.
            return (ended.map { "Renewed · ended \($0.display)" } ?? "Renewed", .renewed)
        case .expired(let date):
            return (date.map { "Expired \($0.display)" } ?? "Expired", .expired)
        case .renewing(let until):
            return ("Until \(until.display) · renewal ready", .plain)
        case .current:
            break
        }
        if let expiry { return ("Expires \(expiry.display)", badge == .expiring ? .warning : .plain) }
        return (fileName, .plain)
    }

    /// The document as a paper in its folder, for its status in the whole vault. Nil until it has a folder.
    func paper(_ status: DocumentLifecycle.Status, soon: SimpleDate) -> VaultPaper? {
        guard let placement else { return nil }
        let isSoon = endsSoon(status, soon: soon) != nil
        let (text, tone) = paperSubtitle(status, isSoon: isSoon)
        let own = badge(status)
        return VaultPaper(
            id: id, hash: hash, kind: kind, title: title,
            subtitle: [placement.person == LibraryPlacement.household ? nil : placement.person, text].compactMap { $0 }.joined(separator: " · "),
            tone: tone, badge: own == .verified && isSoon ? .expiring : own, fileName: fileName, bookmark: isFileMissing ? nil : bookmark,
            showsNumber: showsNumber, name: name, part: placement.folder
        )
    }

    /// The line under its name in a folder.
    private func paperSubtitle(_ status: DocumentLifecycle.Status, isSoon: Bool) -> (String, SubtitleTone) {
        guard state == .ready, !isFileMissing else {
            return switch state {
            case .queued: ("Waiting to be read", .plain)
            case .downloading: ("Downloading", .plain)
            case .reading: ("Reading…", .plain)
            case .failed: ("Couldn’t read", .warning)
            case .awaitingDecision: ("Needs a choice", .plain)
            case .ready: ("File removed", .warning)
            }
        }
        switch status {
        case .renewed: return ("Renewed", .renewed)
        case .expired: return ("Expired", .expired)
        case .current, .renewing: break
        }
        if let until = period.until ?? expiry { return ("Until \(until.display)", isSoon ? .warning : .plain) }
        if let day = period.single ?? period.from { return (day.display, .plain) }
        return (kind.displayName, .plain)
    }

    /// The day it ends, when that is before `soon` and nothing takes its place yet.
    func endsSoon(_ status: DocumentLifecycle.Status, soon: SimpleDate) -> SimpleDate? {
        guard state == .ready, status == .current, let end = period.until ?? expiry, end < soon else { return nil }
        return end
    }

    /// What it asks you to do, if anything.
    var notice: VaultNotice? {
        let type = kind.displayName.lowercased()
        if state == .awaitingDecision {
            return decision == .duplicate
                ? VaultNotice(id: id, need: .decision, symbol: kind.symbol, title: "Two files for the same \(type)", subtitle: "Choose which file to keep: \(fileName)")
                : VaultNotice(id: id, need: .decision, symbol: kind.symbol, title: "Updated \(type)", subtitle: "Replace the one in your vault with \(fileName)?")
        }
        guard asksForFile else { return nil }
        return VaultNotice(id: id, need: .file, symbol: kind.symbol, title: "File removed: \(title)", subtitle: "\(fileName) was deleted or can’t be found. Attach a new file.")
    }
}

/// A document in a list.
nonisolated struct VaultRow: Identifiable, Equatable, Sendable {
    let id: PersistentIdentifier
    let hash: String
    let symbol: String
    let badge: TileBadge
    let title: String
    let subtitle: String
    let tone: SubtitleTone
    /// Its name in the library, which UI tests find it by.
    let name: String
}

/// A document in its folder: a paper with its first page on it, and its name below.
nonisolated struct VaultPaper: Identifiable, Equatable, Sendable {
    let id: PersistentIdentifier
    /// Its content hash, which a dragged paper carries.
    let hash: String
    let kind: DocumentKind
    let title: String
    /// "Mei · Until 30 Apr 2026": whose it is, and what matters most now.
    let subtitle: String
    let tone: SubtitleTone
    let badge: TileBadge
    let fileName: String
    /// Nil when its file is gone.
    let bookmark: Data?
    /// Its pages show a number that Face ID protects.
    let showsNumber: Bool
    /// Its name in the library, which UI tests find it by.
    let name: String
    /// The kind of papers it's filed with: "EAD cards".
    let part: String

    var picture: PagePictures.Source { PagePictures.Source(hash: hash, bookmark: bookmark, fileName: fileName) }

    /// The content hashes that dragged papers carry.
    static func hashes(inPayload items: [String]) -> [String] {
        items.flatMap { $0.split(separator: "\n").map(String.init) }
    }
}

nonisolated extension DocumentKind {
    /// The shape of its page before its picture is known: cards are wide, and anything else is a letter page.
    var likelyAspect: CGFloat {
        switch self {
        case .driversLicense, .stateID, .greenCard, .employmentAuthorization: 1.586
        case .passport, .visa: 1.42
        default: 612.0 / 792
        }
    }
}

/// A document that needs you.
nonisolated struct VaultNotice: Identifiable, Equatable, Sendable {
    enum Need: Sendable {
        /// Two files for one document, or an updated version: you choose.
        case decision
        /// Its file is gone.
        case file
    }

    let id: PersistentIdentifier
    let need: Need
    let symbol: String
    let title: String
    let subtitle: String
}
