import Foundation
import SwiftData
import Testing
@testable import Dossier

/// Which reminders come before documents end, when, and what they say on the lock screen.
struct ReminderTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    /// 1 March 2026, 9 in the morning.
    private func now(_ day: String = "2026-03-01", hour: Int = 9) -> Date {
        let date = SimpleDate(iso: day)!
        return calendar.date(from: DateComponents(year: date.year, month: date.month, day: date.day, hour: hour))!
    }

    private func subject(
        _ kind: DocumentKind, ends: String, person: String? = nil, category: String? = nil, added: String = "2020-01-01", isOff: Bool = false, id: String? = nil
    ) -> ReminderSubject {
        ReminderSubject(
            id: id ?? "\(kind.rawValue) \(person ?? "")", kind: kind, title: "Secret title 88 Pine Ave", person: person, category: category,
            ends: SimpleDate(iso: ends)!, added: SimpleDate(iso: added)!, isOff: isOff
        )
    }

    private func settings(_ leads: [ReminderLead]? = nil, since: String = "2020-01-01") -> ReminderSettings {
        var settings = ReminderSettings()
        settings.isOn = true
        settings.leads = leads
        settings.since = SimpleDate(iso: since)
        return settings
    }

    private func days(_ subjects: [ReminderSubject], _ settings: ReminderSettings, now: Date? = nil) -> [String] {
        ExpiryReminder.plan(subjects, settings: settings, now: now ?? self.now(), calendar: calendar).map(\.day.iso)
    }

    @Test func offUntilYouTurnThemOn() {
        #expect(!ReminderSettings().isOn)
        #expect(ExpiryReminder.plan([subject(.passport, ends: "2027-03-14")], settings: ReminderSettings(), now: now()).isEmpty)
        #expect(ReminderSettings(json: "not json") == ReminderSettings())
        let chosen = settings([.oneWeek])
        #expect(ReminderSettings(json: chosen.json) == chosen)
    }

    @Test func eachKindHasItsOwnTimes() {
        #expect(days([subject(.passport, ends: "2027-03-14")], settings()) == ["2026-06-14", "2026-09-14"])
        #expect(days([subject(.driversLicense, ends: "2026-08-11")], settings()) == ["2026-06-11", "2026-08-04"])
        #expect(days([subject(.lease, ends: "2026-12-31")], settings()) == ["2026-09-30", "2026-11-30"])
        #expect(days([subject(.employmentAuthorization, ends: "2026-10-30")], settings()) == ["2026-04-30", "2026-07-30"])
        #expect(days([subject(.other, ends: "2026-06-15", category: "Insurance")], settings()) == ["2026-05-15"])
    }

    @Test func yourOwnTimesCountForEveryDocument() {
        let documents = [subject(.passport, ends: "2027-03-14"), subject(.lease, ends: "2026-12-31")]
        #expect(days(documents, settings([.sixMonths, .oneWeek])) == ["2026-06-30", "2026-09-14", "2026-12-24", "2027-03-07"])
        #expect(days(documents, settings([])).isEmpty)
    }

    @Test func aMonthBackFromTheEndOfAMonthStaysInTheMonthBefore() {
        #expect(ReminderLead.oneMonth.day(before: SimpleDate(iso: "2027-03-31")!).iso == "2027-02-28")
        #expect(ReminderLead.sixMonths.day(before: SimpleDate(iso: "2026-08-31")!).iso == "2026-02-28")
        #expect(ReminderLead.oneWeek.day(before: SimpleDate(iso: "2027-01-03")!).iso == "2026-12-27")
    }

    @Test func comesAtTenAndNeverLate() {
        let document = subject(.other, ends: "2026-04-01")
        let plan = ExpiryReminder.plan([document], settings: settings(), now: now(hour: 9), calendar: calendar)
        #expect(plan.first?.day.iso == "2026-03-01")
        #expect(plan.first?.time.hour == 10)
        #expect(days([document], settings(), now: now(hour: 11)).isEmpty, "It came an hour ago")
    }

    @Test func aDocumentThatEndsSoonStillGetsOne() {
        // The passport's times, 9 and 6 months before, were over when it was added.
        let late = subject(.passport, ends: "2026-08-01", added: "2026-02-20")
        #expect(days([late], settings()) == ["2026-05-01"])
        // Its reminder came: no more after that.
        #expect(days([late], settings(), now: now("2026-05-02")).isEmpty)
        // Reminders that came on time aren't made up for.
        #expect(days([subject(.passport, ends: "2026-08-01")], settings()).isEmpty)
        // Turned on today: what should have come before today was missed.
        #expect(days([subject(.passport, ends: "2026-08-01")], settings(since: "2026-03-01")) == ["2026-05-01"])
    }

    @Test func leavesOutTheOnesYouDoNotWant() {
        #expect(days([subject(.passport, ends: "2027-03-14", isOff: true)], settings()).isEmpty)
    }

    @Test func theNearestComeFirstAndIOSGetsNoMoreThanItKeeps() {
        let documents = (0..<100).map { index in
            subject(.driversLicense, ends: SimpleDate(iso: "2027-01-01")!.adding(days: index * 3).iso, person: "Person \(index)")
        }.shuffled()
        let plan = ExpiryReminder.plan(documents, settings: settings(), now: now(), calendar: calendar)
        #expect(plan.count == ExpiryReminder.limit && ExpiryReminder.limit < 64)
        #expect(plan.map(\.day) == plan.map(\.day).sorted())
        #expect(plan.first?.title == "Person 0’s driver’s licence ends in 2 months")
    }

    @Test func aCardSavedAsTwoFilesRemindsOnce() {
        let sides = ["front", "back"].map { subject(.driversLicense, ends: "2026-08-11", id: $0) }
        #expect(days(sides, settings()) == ["2026-06-11", "2026-08-04"])
    }

    @Test func theLockScreenShowsNoPrivateDetails() {
        let kinds = DocumentKind.allCases.filter { $0 != .addedByYou }
        let documents = kinds.flatMap { kind in
            [nil, "Mei"].map { subject(kind, ends: "2027-06-30", person: $0, category: kind == .other ? "Health" : nil) }
        }
        let titles = ExpiryReminder.plan(documents, settings: settings(ReminderLead.choices), now: now(), calendar: calendar, limit: 1000).map(\.title)
        #expect(titles.contains("Your driver’s licence ends in 1 month"))
        #expect(titles.contains("Mei’s passport ends in 6 months"))
        #expect(titles.contains("Your document in Health ends in 1 week"))
        for title in titles {
            #expect(!title.contains("Pine"))
            #expect(title.hasPrefix("Your ") || title.hasPrefix("Mei’s "))
            // The only digit is how long is left (an I-94 record is called that).
            #expect(title.replacingOccurrences(of: "I-94", with: "").filter(\.isNumber).count == 1)
        }
        #expect(subject(.other, ends: "2027-06-30", category: "Insurance").publicName == "Your insurance")
    }

    /// The Buddhist, the Hebrew and the Japanese calendar count other years than documents do.
    @Test func comesOnItsDayWhateverCalendarTheIPhoneIsSetTo() {
        let time = ExpiryReminder(document: "a", day: SimpleDate(iso: "2026-03-01")!, title: "").time
        #expect([time.year, time.month, time.day, time.hour] == [2026, 3, 1, 10])
        #expect(time.calendar?.identifier == .gregorian)
        #expect(time.timeZone == nil && time.calendar?.timeZone == .autoupdatingCurrent, "At ten where you are that day")
    }

    @Test func aChangedReminderIsANewOne() {
        let first = ExpiryReminder.plan([subject(.passport, ends: "2027-03-14", person: "Mei", id: "a")], settings: settings(), now: now(), calendar: calendar)
        let renamed = ExpiryReminder.plan([subject(.passport, ends: "2027-03-14", person: "Mei Lin", id: "a")], settings: settings(), now: now(), calendar: calendar)
        #expect(Set(first.map(\.id)).isDisjoint(with: renamed.map(\.id)))
        #expect(first.allSatisfy { $0.id.hasPrefix(ExpiryReminder.prefix) })
    }
}

/// Which documents in the vault get reminders.
@MainActor
struct ReminderSubjectTests {
    private let context: ModelContext

    init() throws {
        let container = try ModelContainer(
            for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        context = ModelContext(container)
    }

    @discardableResult
    private func add(_ hash: String, _ kind: DocumentKind, person: String = "Li", dates: [FactKey: SimpleDate], state: DocumentState = .ready) -> SourceDocument {
        let document = SourceDocument(contentHash: hash, fileName: "\(hash).pdf", kind: kind, title: "Lease for 88 Pine Ave", engine: .privateCloudCompute, pageCount: 1)
        document.placement = LibraryPlacement(person: person, category: "Identity", folder: "Folder", name: hash)
        document.state = state
        context.insert(document)
        for (key, date) in dates {
            let fact = Fact(key: key, sealedValue: Data(), sealedHint: nil, status: .verified, check: .pageText, page: 1)
            fact.plainDate = date.date
            fact.document = document
            context.insert(fact)
        }
        return document
    }

    private func day(_ offset: Int) -> SimpleDate { SimpleDate.today.adding(days: offset) }

    @Test func documentsInUseThatEnd() async throws {
        add("licence", .driversLicense, dates: [.issueDate: day(-700), .expiryDate: day(300)])
        add("lease", .lease, person: LibraryPlacement.household, dates: [.leaseStartDate: day(-30), .leaseEndDate: day(330)])
        add("mei", .employmentAuthorization, person: "Mei", dates: [.validFrom: day(-100), .validUntil: day(200)])
        add("mine", .stateID, dates: [.expiryDate: day(50)]).remindersOff = true
        add("expired", .visa, dates: [.expiryDate: day(-2)])
        add("notice", .uscisNotice, dates: [.noticeDate: day(-20)])
        add("failed", .passport, dates: [:], state: .failed)
        try context.save()

        let subjects = try #require(await ReminderScheduler.subjects(in: context))
        let found = Dictionary(uniqueKeysWithValues: subjects.map { ($0.id, $0) })
        #expect(Set(found.keys) == ["licence", "lease", "mei", "mine"])
        #expect(found["licence"]?.publicName == "Your driver’s licence")
        #expect(found["lease"]?.publicName == "Your lease", "The household's is yours too")
        #expect(found["mei"]?.publicName == "Mei’s EAD card")
        #expect(found["lease"]?.ends == day(330))
        #expect(found["mine"]?.isOff == true && found["licence"]?.isOff == false)
    }

    @Test func aRenewedDocumentGetsNoMoreReminders() async throws {
        let old = add("old", .driversLicense, dates: [.issueDate: day(-1400), .expiryDate: day(60)])
        let before = try #require(await ReminderScheduler.subjects(in: context))
        #expect(before.map(\.id) == ["old"])
        #expect(!ReminderScheduler.hasRenewal(old, in: context))

        // The new card is in the vault. It can start today, or in a month.
        let new = add("new", .driversLicense, dates: [.issueDate: day(30), .expiryDate: day(1500)])
        let after = try #require(await ReminderScheduler.subjects(in: context))
        #expect(after.map(\.id) == ["new"])
        #expect(ReminderScheduler.hasRenewal(old, in: context) && !ReminderScheduler.hasRenewal(new, in: context))
        // Someone else's newer licence renews nothing.
        #expect(add("mei", .driversLicense, person: "Mei", dates: [.issueDate: day(-10), .expiryDate: day(900)]).lifecycleEntry.series != old.lifecycleEntry.series)
    }

    @Test func saysWhenTheNextOneComes() throws {
        var settings = ReminderSettings()
        settings.isOn = true
        settings.since = SimpleDate(iso: "2026-01-01")
        let now = SimpleDate(iso: "2026-02-01")!.date
        func subject(_ ends: String, isOff: Bool = false) -> ReminderSubject {
            ReminderSubject(id: "a", kind: .passport, title: "Passport", person: nil, category: nil, ends: SimpleDate(iso: ends)!, added: SimpleDate(iso: "2026-01-01")!, isOff: isOff)
        }
        #expect(ReminderText.next(for: subject("2027-03-14"), settings: settings, now: now) == "Next on 14 Jun 2026 · ends 14 Mar 2027")
        #expect(ReminderText.next(for: subject("2026-02-05"), settings: settings, now: now) == "Ends 5 Feb 2026 · no more reminders")
        #expect(ReminderText.next(for: subject("2027-03-14", isOff: true), settings: settings, now: now) == "No reminders · ends 14 Mar 2027")
    }
}
