import Foundation
import LocalAuthentication
import SafariServices
import os

/// The native half of Dossier's Safari extension. The web half (popup and page script) sends the fields it
/// finds on a page; this side matches them to your values with the same rules as Fill in the app, and
/// opens values only after Face ID. It never sees the page itself, only field labels and names.
///
/// Messages, each a dictionary with `type`, and `allSites`: whether Safari lets the extension work everywhere.
/// `person` is the family member you fill the page for, by first name. Without it the values are yours.
/// - `match` {site, fields, person}: what each field would get, as labels and masked numbers. No values. The reply says
///   whose they are: `person`, or nothing for you. `people` are those you can choose from, you first.
/// - `reveal` {site, page, fields, picks: [{token, entry}], person, reason, quiet}: Face ID, then the values to write.
///   `page` is the site in the address bar when the fields are in a frame from another one. `quiet` never shows
///   Face ID: it works only right after a check that passed.
/// - `status`: whether Dossier has values, what you share with Safari, and what shows on web pages.
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    private static let logger = Logger(subsystem: "liziyue.Dossier", category: "Safari")

    nonisolated func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let received = item?.userInfo?[SFExtensionMessageKey] as? [String: Any] ?? [:]
        nonisolated(unsafe) let context = context
        nonisolated(unsafe) let message = received
        Task { @MainActor in
            let reply = await Self.handle(message)
            let response = NSExtensionItem()
            response.userInfo = [SFExtensionMessageKey: reply]
            context.completeRequest(returningItems: [response], completionHandler: nil)
        }
    }

    // MARK: Messages

    static func handle(_ message: [String: Any]) async -> [String: Any] {
        // For the setup guide in the app: the extension is on, and what Safari lets it see.
        SafariSharing.recordMessage(hasAllSites: message["allSites"] as? Bool)
        switch message["type"] as? String {
        case "status": return status()
        case "match": return match(message)
        case "reveal": return await reveal(message)
        default: return ["error": "unknownMessage"]
        }
    }

    private static func status() -> [String: Any] {
        let entries = AutoFillStore.load()?.entries ?? []
        return [
            "hasValues": !entries.isEmpty,
            "shared": SafariSharing.shared.map(\.rawValue).sorted(),
            "showSuggestions": SafariSharing.showsSuggestions,
            "showFillButton": SafariSharing.showsFillButton,
        ]
    }

    /// The values you share with Safari, as the catalog the matcher uses: yours, or only those of `person`. Nil when
    /// Dossier has none of theirs, or you don't share them any more.
    private static func catalog(for person: String?, in family: AutoFillStore.Family?) -> FormCatalog? {
        let shared = if let person { family?.people.first { $0.name == person }?.entries } else { AutoFillStore.load()?.entries }
        let kinds = SafariSharing.shared
        return shared.map { entries in FormCatalog(entries: entries.filter { SafariSharing.allows($0, in: kinds) }) }
    }

    /// The others you can fill for. Nil until you turn that on.
    private static func family() -> AutoFillStore.Family? { SafariSharing.sharesFamily ? AutoFillStore.loadFamily() : nil }

    private static func match(_ message: [String: Any]) -> [String: Any] {
        let family = family(), people = SafariSharing.people(in: family)
        // The one you chose may be gone since. Then it's you, and the page says so.
        let person = (message["person"] as? String).flatMap { people.dropFirst().contains($0) ? $0 : nil }
        guard let catalog = catalog(for: person, in: family) else { return ["error": "noValues", "fields": [Any]()] }
        let site = message["site"] as? String ?? ""
        let fields = descriptors(message["fields"])
        let matches = FormMatcher.matches(fields, slots: Set(catalog.entries.map(\.slot)), memory: FormMemory.matches(for: site))
        let assignment = FormMatcher.assign(fields, matches: matches, catalog: catalog)
        var result: [[String: Any]] = []
        for field in fields {
            guard let entryID = assignment.entries[field.id], let entry = catalog.entry(entryID) else { continue }
            var item = describe(entry)
            item["token"] = field.id
            item["field"] = field.label
            item["filled"] = !field.currentValue.isEmpty
            // One of several boxes for the same value, such as the day of a date.
            if let part = matches[field.id]?.part, !part.isLine { item["part"] = part.rawValue }
            item["alternatives"] = alternatives(to: entry, in: catalog).map { describe($0) }
            result.append(item)
        }
        var reply: [String: Any] = [
            "fields": result,
            "remaining": assignment.remaining,
            "showSuggestions": SafariSharing.showsSuggestions,
            "showFillButton": SafariSharing.showsFillButton,
        ]
        if !people.isEmpty { reply["people"] = people }
        if let person { reply["person"] = person }
        return reply
    }

    /// Other values that could go in the same field: the same fact for another person ("Spouse’s given
    /// names") or another row ("Previous address 2"). The matched entry is not among them.
    private static func alternatives(to entry: FormEntry, in catalog: FormCatalog) -> [FormEntry] {
        let last = entry.slot.split(separator: ".").last.map(String.init) ?? entry.slot
        let similar = catalog.entries.filter { other in
            guard other.id != entry.id, other.kind == entry.kind else { return false }
            if other.slot == entry.slot { return true }
            let otherLast = other.slot.split(separator: ".").last.map(String.init) ?? other.slot
            return otherLast == last || (last.hasPrefix("given") && otherLast.hasPrefix("given"))
        }
        return Array(similar.prefix(4))
    }

    /// An entry as the web half shows it: label and source, and the masked form of a number. Never the value.
    private static func describe(_ entry: FormEntry) -> [String: Any] {
        // "Spouse · JON LINDQVIST" says a value too. Before Face ID it's "Spouse", and "Child 2" when there are more.
        let isRelative = entry.slot.hasPrefix("family."), number = entry.row.map { " \($0 + 1)" } ?? ""
        var item: [String: Any] = [
            "entry": entry.id,
            "label": entry.label,
            "group": isRelative ? entry.group.components(separatedBy: " · ")[0] + number : entry.group,
            "sensitive": entry.isSensitive,
        ]
        if let masked = entry.masked { item["masked"] = masked }
        return item
    }

    /// Face ID, then the values for the picked fields, in the form each field takes.
    private static func reveal(_ message: [String: Any]) async -> [String: Any] {
        // Never yours in place of someone else's.
        let person = message["person"] as? String
        guard let catalog = catalog(for: person, in: family()) else { return ["error": person == nil ? "noValues" : "noPerson"] }
        let site = message["site"] as? String ?? ""
        let fields = descriptors(message["fields"])
        let picks = (message["picks"] as? [[String: Any]] ?? []).compactMap { pick -> (String, FormEntry)? in
            guard let token = pick["token"] as? String, let id = pick["entry"] as? String, let entry = catalog.entry(id) else { return nil }
            return (token, entry)
        }
        guard !picks.isEmpty else { return ["values": [Any]()] }

        let reason = message["reason"] as? String ?? "Fill this page with your values"
        let context: LAContext
        do {
            context = try await authenticate(for: message["page"] as? String ?? site, reason: reason, toOpen: picks.map(\.1), isQuiet: message["quiet"] as? Bool ?? false)
        } catch {
            let code = (error as? LAError)?.code
            logger.error("Face ID in Safari failed: \(String(describing: error), privacy: .public)")
            return [
                "error": code == .userCancel || code == .appCancel || code == .systemCancel || code == .notInteractive ? "cancelled" : "faceID",
                "detail": error.localizedDescription,
                "code": code?.rawValue ?? -1,
            ]
        }

        let matches = FormMatcher.matches(fields, slots: Set(catalog.entries.map(\.slot)), memory: FormMemory.matches(for: site))
        let byToken = Dictionary(fields.map { ($0.id, $0) }) { first, _ in first }
        var values: [[String: Any]] = []
        for (token, entry) in picks {
            guard let value = catalog.value(of: entry, context: context) else { continue }
            let field = byToken[token] ?? FieldDescriptor(id: token, memoryKey: token, label: entry.label)
            // Another value you picked for a split field is split the same way. Only a full address has lines.
            var part = matches[token]?.part ?? FormMatcher.datePart(field)
            if part?.isLine == true, !entry.slot.hasSuffix(".full") { part = nil }
            let candidates = FormMatcher.candidates(for: value, kind: entry.kind, part: part, field: field)
            guard !candidates.isEmpty else { continue }
            values.append([
                "token": token,
                "entry": entry.id,
                "candidates": candidates,
                "display": FormMatcher.shown(candidates, in: field) ?? value,
            ])
        }
        return ["values": values]
    }

    // MARK: Face ID

    /// The last check that passed, and the site it was for.
    private static var recent: (context: LAContext, site: String, until: Date)?

    /// Face ID, once for a form with several pages or frames: a check is used again on the same site for two
    /// minutes. It's kept only in memory, so it lasts no longer than iOS keeps the extension running, which can
    /// be less.
    private static func authenticate(for site: String, reason: String, toOpen entries: [FormEntry], isQuiet: Bool) async throws -> LAContext {
        if let recent, recent.site == site, recent.until > .now {
            // Never show a prompt from here: a check that can't open the numbers any more is dropped.
            recent.context.interactionNotAllowed = true
            let number = entries.first(where: \.isSensitive)
            if number.map({ (try? Sealer.shared.openSensitive($0.sealed, context: recent.context)) != nil }) ?? true { return recent.context }
        }
        if isQuiet { throw LAError(.notInteractive) }
        recent?.context.invalidate()
        recent = nil
        let context = try await Authenticator.authenticate(reason: reason)
        recent = (context, site, .now + 120)
        return context
    }

    // MARK: Fields

    /// The page's fields, as the page script describes them, in the form the matcher takes.
    private static func descriptors(_ raw: Any?) -> [FieldDescriptor] {
        (raw as? [[String: Any]] ?? []).compactMap(FieldDescriptor.init(webField:))
    }
}
