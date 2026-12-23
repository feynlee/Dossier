import Foundation

/// How long before a document ends a reminder comes.
nonisolated enum ReminderLead: String, CaseIterable, Codable, Sendable {
    case nineMonths, sixMonths, threeMonths, twoMonths, oneMonth, oneWeek

    /// The times you can choose in Settings, longest first.
    static let choices: [ReminderLead] = [.sixMonths, .threeMonths, .oneMonth, .oneWeek]

    /// "6 months", as in "ends in 6 months".
    var text: String {
        switch self {
        case .nineMonths: "9 months"
        case .sixMonths: "6 months"
        case .threeMonths: "3 months"
        case .twoMonths: "2 months"
        case .oneMonth: "1 month"
        case .oneWeek: "1 week"
        }
    }

    /// The day this long before `end`. A month back from the 31st is the last day of a shorter month.
    func day(before end: SimpleDate) -> SimpleDate {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let months: Int? = switch self {
        case .nineMonths: 9
        case .sixMonths: 6
        case .threeMonths: 3
        case .twoMonths: 2
        case .oneMonth: 1
        case .oneWeek: nil
        }
        let day = months.map { calendar.date(byAdding: .month, value: -$0, to: end.date) } ?? calendar.date(byAdding: .day, value: -7, to: end.date)
        return day.map { SimpleDate(utc: $0) } ?? end
    }

    /// The best times for a kind of document, longest first. Immigration documents take months to renew, and a
    /// passport has to be valid for six months after many trips.
    static func best(for kind: DocumentKind) -> [ReminderLead] {
        switch kind {
        case .passport: [.nineMonths, .sixMonths]
        case .greenCard, .employmentAuthorization: [.sixMonths, .threeMonths]
        case .lease, .i94: [.threeMonths, .oneMonth]
        case .driversLicense, .stateID: [.twoMonths, .oneWeek]
        case .visa, .uscisNotice, .other, .addedByYou: [.oneMonth]
        }
    }

    /// The times in `best`, in words, for Settings.
    static let bestSummary = "Passport 9 and 6 months before. Green card and EAD card 6 and 3 months. Lease and I-94 record 3 months and 1 month. Driver’s licence and state ID 2 months and 1 week. Insurance and everything else 1 month."
}

/// Your choices for reminders. Stored as JSON in UserDefaults under `storageKey`, so a view that reads it with
/// `@AppStorage(ReminderSettings.storageKey)` updates when it changes. Off until you turn them on.
nonisolated struct ReminderSettings: Codable, Equatable, Sendable {
    var isOn = false
    /// The day you turned them on. A reminder that should have come before it was missed.
    var since: SimpleDate?
    /// The same times for every document. Nil: the best times for each kind.
    var leads: [ReminderLead]?

    static let storageKey = "reminders"

    init() {}

    init(json: String) {
        self = (try? JSONDecoder().decode(ReminderSettings.self, from: Data(json.utf8))) ?? ReminderSettings()
    }

    var json: String {
        (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    static var current: ReminderSettings {
        ReminderSettings(json: UserDefaults.standard.string(forKey: storageKey) ?? "")
    }

    static func update(_ change: (inout ReminderSettings) -> Void) {
        var settings = current
        change(&settings)
        UserDefaults.standard.set(settings.json, forKey: storageKey)
    }
}

/// What a reminder needs to know of a document that ends.
nonisolated struct ReminderSubject: Identifiable, Equatable, Sendable {
    /// The document's content hash.
    let id: String
    let kind: DocumentKind
    /// Its name in Dossier: "Passport · Mei". Never in a notification.
    let title: String
    /// Whose it is. Nil when it's yours or your household's.
    let person: String?
    let category: String?
    let ends: SimpleDate
    /// The day it was read.
    let added: SimpleDate
    /// You don't want reminders for this one.
    let isOff: Bool

    /// What a notification calls it. Anyone who picks up the iPhone can read that, so it's the kind of document and
    /// never its own title, which can hold an address, an employer or a condition: "Your passport", "Mei’s lease",
    /// "Your document in Health".
    var publicName: String {
        let thing = switch kind {
        case .passport: "passport"
        case .greenCard: "green card"
        case .employmentAuthorization: "EAD card"
        case .visa: "visa"
        case .driversLicense: "driver’s licence"
        case .stateID: "state ID"
        case .lease: "lease"
        case .uscisNotice: "USCIS notice"
        case .i94: "I-94 record"
        case .other, .addedByYou:
            category == "Insurance" ? "insurance" : category.map { "document in \($0)" } ?? "document"
        }
        return "\(person?.possessive ?? "Your") \(thing)"
    }
}

/// A notification to come: which document, on which day, and what it says.
nonisolated struct ExpiryReminder: Identifiable, Equatable, Sendable {
    let document: String
    let day: SimpleDate
    let title: String

    /// Holds everything that shows and the calendar of its day, so a changed reminder is a new one and the old one is
    /// taken back.
    var id: String { "\(Self.prefix)gregorian|\(document)|\(day.iso)|\(title)" }

    static let prefix = "expiry|"
    static let body = "Tap to open it in Dossier."
    /// In the morning, in the time zone you're in that day.
    static let hour = 10
    /// iOS keeps 64 for an app and drops the others, so Dossier hands over the nearest ones and adds more later.
    static let limit = 60

    var time: DateComponents {
        // iOS reads a date without a calendar in the one that the iPhone is set to, and that one can count other years.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return DateComponents(calendar: calendar, year: day.year, month: day.month, day: day.day, hour: Self.hour)
    }

    /// The reminders still to come, nearest first.
    static func plan(
        _ subjects: [ReminderSubject], settings: ReminderSettings, now: Date = .now, calendar: Calendar = Calendar(identifier: .gregorian), limit: Int = limit
    ) -> [ExpiryReminder] {
        guard settings.isOn else { return [] }
        let all = subjects.filter { !$0.isOff }.flatMap { reminders(for: $0, settings: settings, now: now, calendar: calendar) }
        // The front and the back of a card can be two documents: what would show twice on one day comes once.
        var seen = Set<String>()
        return Array(all.sorted { ($0.day, $0.id) < ($1.day, $1.id) }.filter { seen.insert("\($0.day.iso) \($0.title)").inserted }.prefix(limit))
    }

    private static func reminders(for subject: ReminderSubject, settings: ReminderSettings, now: Date, calendar: Calendar) -> [ExpiryReminder] {
        let own = settings.leads ?? ReminderLead.best(for: subject.kind)
        // Before both of these, no reminder could reach you.
        let since = [settings.since, subject.added].compactMap { $0 }.max() ?? subject.added
        func isAhead(_ lead: ReminderLead) -> Bool {
            let day = lead.day(before: subject.ends)
            let time = DateComponents(year: day.year, month: day.month, day: day.day, hour: hour)
            return calendar.date(from: time).map { $0 > now } ?? false
        }
        func cameAfterStart(_ lead: ReminderLead) -> Bool { isAhead(lead) || lead.day(before: subject.ends) > since }

        var leads = own.filter(isAhead)
        // You added a document that ends sooner than all your times for it: the next usual time stands in for them.
        if leads.isEmpty, !own.isEmpty, !own.contains(where: cameAfterStart), let next = ReminderLead.choices.first(where: cameAfterStart), isAhead(next) {
            leads = [next]
        }
        return Set(leads).map {
            ExpiryReminder(document: subject.id, day: $0.day(before: subject.ends), title: "\(subject.publicName) ends in \($0.text)")
        }
    }
}
