import Foundation
import LocalAuthentication
import SafariServices
import os

/// The native half of Dossier's Safari extension. The web half (popup and page script) sends the fields it
/// finds on a page; this side matches them to your values with the same rules as Fill in the app, and
/// opens values only after Face ID. It never sees the page itself, only field labels and names.
///
/// Messages, each a dictionary with `type`:
/// - `match` {site, fields}: what each field would get, as labels and masked numbers. No values.
/// - `reveal` {site, fields, picks: [{token, entry}], reason}: Face ID, then the values to write.
/// - `status`: whether Dossier has values, and what you share with Safari.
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
        ]
    }

    /// The values you share with Safari, as the catalog the matcher uses.
    private static func catalog() -> FormCatalog? {
        guard let snapshot = AutoFillStore.load() else { return nil }
        let kinds = SafariSharing.shared
        return FormCatalog(entries: snapshot.entries.filter { SafariSharing.allows($0, in: kinds) })
    }

    private static func match(_ message: [String: Any]) -> [String: Any] {
        guard let catalog = catalog() else { return ["error": "noValues", "fields": [Any]()] }
        let site = message["site"] as? String ?? ""
        let fields = descriptors(message["fields"])
        let slots = Set(catalog.entries.map(\.slot))
        let memory = FormMemory.matches(for: site)
        var matches: [String: FieldMatch] = [:]
        for field in fields where field.inputType != "file" {
            if let match = FormMatcher.match(field, slots: slots, memory: memory) { matches[field.id] = match }
        }
        let assignment = FormMatcher.assign(fields, matches: matches, catalog: catalog)
        var result: [[String: Any]] = []
        for field in fields {
            guard let entryID = assignment.entries[field.id], let entry = catalog.entry(entryID) else { continue }
            var item = describe(entry)
            item["token"] = field.id
            item["field"] = field.label
            item["filled"] = !field.currentValue.isEmpty
            item["alternatives"] = alternatives(to: entry, in: catalog).map { describe($0) }
            result.append(item)
        }
        return [
            "fields": result,
            "remaining": assignment.remaining,
            "showSuggestions": SafariSharing.showsSuggestions,
        ]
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
        var item: [String: Any] = [
            "entry": entry.id,
            "label": entry.label,
            "group": entry.group,
            "sensitive": entry.isSensitive,
        ]
        if let masked = entry.masked { item["masked"] = masked }
        return item
    }

    /// Face ID, then the values for the picked fields, in the form each field takes.
    private static func reveal(_ message: [String: Any]) async -> [String: Any] {
        guard let catalog = catalog() else { return ["error": "noValues"] }
        let fields = Dictionary(descriptors(message["fields"]).map { ($0.id, $0) }) { first, _ in first }
        let picks = (message["picks"] as? [[String: Any]] ?? []).compactMap { pick -> (String, FormEntry)? in
            guard let token = pick["token"] as? String, let id = pick["entry"] as? String, let entry = catalog.entry(id) else { return nil }
            return (token, entry)
        }
        guard !picks.isEmpty else { return ["values": [Any]()] }

        let reason = message["reason"] as? String ?? "Fill this page with your values"
        let context: LAContext
        do {
            context = try await Authenticator.authenticate(reason: reason)
        } catch {
            let code = (error as? LAError)?.code
            logger.error("Face ID in Safari failed: \(String(describing: error), privacy: .public)")
            return [
                "error": code == .userCancel || code == .appCancel || code == .systemCancel ? "cancelled" : "faceID",
                "detail": error.localizedDescription,
                "code": code?.rawValue ?? -1,
            ]
        }

        let site = message["site"] as? String ?? ""
        let memory = FormMemory.matches(for: site)
        let slots = Set(catalog.entries.map(\.slot))
        var values: [[String: Any]] = []
        for (token, entry) in picks {
            guard let value = catalog.value(of: entry, context: context) else { continue }
            let field = fields[token] ?? FieldDescriptor(id: token, memoryKey: token, label: entry.label)
            let part = FormMatcher.match(field, slots: slots, memory: memory).flatMap { $0.slot == entry.slot ? $0.part : nil }
                ?? FormMatcher.datePart(field)
            let candidates = FormMatcher.candidates(for: value, kind: entry.kind, part: part, field: field)
            values.append([
                "token": token,
                "entry": entry.id,
                "candidates": candidates,
                "display": FormMatcher.shown(candidates, in: field) ?? value,
            ])
        }
        return ["values": values]
    }

    // MARK: Fields

    /// The page's fields, as the page script describes them, in the form the matcher takes. Same mapping as
    /// `WebFillSession.scan` in the app.
    private static func descriptors(_ raw: Any?) -> [FieldDescriptor] {
        (raw as? [[String: Any]] ?? []).compactMap { item in
            guard let token = item["token"] as? String else { return nil }
            let name = item["name"] as? String ?? "", id = item["idAttr"] as? String ?? "", label = item["label"] as? String ?? ""
            return FieldDescriptor(
                id: token,
                memoryKey: name.isEmpty ? (id.isEmpty ? "label:\(label.lowercased())" : "id:\(id)") : "name:\(name)",
                label: label.isEmpty ? FormFieldMatcher.words(name.isEmpty ? id : name) : label,
                context: item["section"] as? String ?? "",
                name: [name, id].filter { !$0.isEmpty }.joined(separator: " "),
                autocomplete: (item["autocomplete"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                inputType: item["type"] as? String ?? "text",
                options: item["options"] as? [String] ?? [],
                placeholder: (item["placeholder"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                maxLength: (item["maxLength"] as? NSNumber).map(\.intValue).flatMap { $0 > 0 ? $0 : nil },
                currentValue: item["value"] as? String ?? ""
            )
        }
    }
}
