import Foundation
import Observation
import os
import SwiftData
import UserNotifications

/// Hands the reminders to iOS, and keeps them in step with the vault. They're made on this iPhone, and nothing is
/// sent anywhere.
final class ReminderScheduler {
    static let shared = ReminderScheduler()

    private static let logger = Logger(subsystem: "liziyue.Dossier", category: "Reminders")

    /// What iOS has now, so a save that changes no date costs nothing. Nil until the first time after a launch.
    private var handedOver: [ExpiryReminder]?
    /// Grows with each update: an older one that is still working then stops.
    private var updates = 0

    /// Works out the reminders again and hands over what changed. Documents that were removed, renewed or read with
    /// another date lose their old reminders here.
    func update(in context: ModelContext) async {
        updates += 1
        let mine = updates
        let settings = ReminderSettings.current
        guard settings.isOn else {
            if handedOver != [] { clear() }
            handedOver = []
            return
        }
        guard let subjects = await Self.subjects(in: context), mine == updates else { return }
        let plan = ExpiryReminder.plan(subjects, settings: settings)
        guard plan != handedOver else { return }
        handedOver = nil
        if await handOver(plan, isCurrent: { mine == self.updates }) { handedOver = plan }
    }

    /// Takes every reminder back, also the ones on the lock screen.
    func clear() {
        handedOver = nil
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }

    private func handOver(_ plan: [ExpiryReminder], isCurrent: () -> Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let waiting = Set(await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(ExpiryReminder.prefix) })
        guard isCurrent() else { return false }
        center.removePendingNotificationRequests(withIdentifiers: Array(waiting.subtracting(plan.map(\.id))))
        for reminder in plan where !waiting.contains(reminder.id) {
            do {
                try await center.add(Self.request(reminder))
            } catch {
                // Usually: notifications are off for Dossier.
                Self.logger.notice("Couldn't add a reminder: \(error.localizedDescription, privacy: .public)")
                return false
            }
            guard isCurrent() else { return false }
        }
        return true
    }

    private static func request(_ reminder: ExpiryReminder) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = ExpiryReminder.body
        content.sound = .default
        content.threadIdentifier = "expiry"
        content.userInfo = [ReminderTaps.documentKey: reminder.document]
        return UNNotificationRequest(
            identifier: reminder.id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: reminder.time, repeats: false)
        )
    }

    // MARK: Turning on

    /// Asks iOS for notifications the first time, and turns reminders on. False when notifications are off for
    /// Dossier in Settings: iOS asks only once.
    static func turnOn() async -> Bool {
        guard await isAllowed(asks: true) else { return false }
        ReminderSettings.update {
            $0.isOn = true
            $0.since = .today
        }
        return true
    }

    /// Whether iOS shows Dossier's notifications.
    static func isAllowed(asks: Bool = false) async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard asks else { return await center.notificationSettings().authorizationStatus != .denied }
        isAsking = true
        defer { isAsking = false }
        return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// iOS is asking to allow notifications. Dossier isn't active meanwhile, but you haven't left it.
    private(set) static var isAsking = false

    // MARK: Reading the vault

    /// The documents that end, the ones in use only. Nil when it stopped because something was saved meanwhile.
    static func subjects(in context: ModelContext) async -> [ReminderSubject]? {
        guard let documents = try? context.fetch(FetchDescriptor<SourceDocument>()) else { return nil }
        let dates = VaultItem.Dates()
        var read: [(item: VaultItem, added: Date, isOff: Bool)] = []
        var turns = VaultTurns()
        for document in documents {
            guard await turns.pause() else { return nil }
            if !document.isGone { read.append((VaultItem(document, dates: dates), document.ingestedAt, document.remindersOff)) }
        }
        let statuses = DocumentLifecycle.statuses(read.map(\.item.entry), today: .today)
        let owner = LibraryGroups.owner(read.compactMap(\.item.placement))
        return read.compactMap { item, added, isOff in
            ReminderSubject(item, status: statuses[item.hash] ?? item.entry.status, owner: owner, added: added, isOff: isOff)
        }
    }

    /// Whether a newer version of this document is in the vault. Only documents of its kind can be one.
    static func hasRenewal(_ document: SourceDocument, in context: ModelContext) -> Bool {
        let kind = document.kindRaw
        let same = (try? context.fetch(FetchDescriptor<SourceDocument>(predicate: #Predicate { $0.kindRaw == kind }))) ?? []
        let statuses = DocumentLifecycle.statuses(same.filter { !$0.isGone }.map(\.lifecycleEntry), today: .today)
        return switch statuses[document.contentHash] {
        case .renewed, .renewing: true
        case .current, .expired, nil: false
        }
    }
}

nonisolated extension ReminderSubject {
    /// Nil for a document that doesn't end, ended already, or was replaced by a newer version.
    init?(_ item: VaultItem, status: DocumentLifecycle.Status, owner: String?, added: Date, isOff: Bool, today: SimpleDate = .today) {
        guard status == .current, item.hasBeenRead, item.kind != .addedByYou,
              let ends = item.period.until ?? item.expiry, ends > today else { return nil }
        let person = item.person.flatMap { $0 == owner || $0 == LibraryPlacement.household ? nil : $0 }
        let day = Calendar.current.dateComponents([.year, .month, .day], from: added)
        self.init(
            id: item.hash, kind: item.kind,
            title: WalletText.title(kind: item.kind == .other ? item.title : item.kind.displayName, person: item.person),
            person: person, category: item.placement?.category, ends: ends,
            added: SimpleDate(year: day.year ?? 0, month: day.month ?? 0, day: day.day ?? 0) ?? today, isOff: isOff
        )
    }
}

/// Which document to open after a tap on its reminder. iOS also calls this when the tap started Dossier, so it
/// listens from the start of the app.
@Observable
final class ReminderTaps: NSObject {
    static let shared = ReminderTaps()
    nonisolated static let documentKey = "document"

    /// The document's content hash, until a screen opened it.
    var document: String?

    static func listen() { UNUserNotificationCenter.current().delegate = shared }
}

extension ReminderTaps: UNUserNotificationCenterDelegate {
    /// Dossier is open: the reminder shows all the same.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let hash = response.notification.request.content.userInfo[Self.documentKey] as? String
        Task { @MainActor in self.document = hash }
        completionHandler()
    }
}
