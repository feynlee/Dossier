import Foundation
import Testing
@testable import Dossier

struct SafariSharingTests {
    @Test func sortsSlotsIntoTheKindsYouChooseFrom() {
        #expect(SafariSharing.kind(ofSlot: "you.givenName") == .names)
        #expect(SafariSharing.kind(ofSlot: "you.dateOfBirth") == .names)
        #expect(SafariSharing.kind(ofSlot: "you.alienNumber") == .numbers)
        #expect(SafariSharing.kind(ofSlot: "passport.number") == .numbers)
        #expect(SafariSharing.kind(ofSlot: "licence.expiryDate") == .numbers)
        #expect(SafariSharing.kind(ofSlot: "address.street") == .address)
        #expect(SafariSharing.kind(ofSlot: "previousAddress.city") == .address)
        #expect(SafariSharing.kind(ofSlot: "you.detail.email") == .address)
        #expect(SafariSharing.kind(ofSlot: "you.detail.home-phone") == .address)
        #expect(SafariSharing.kind(ofSlot: "you.detail.cell-phone-number") == .address)
        #expect(SafariSharing.kind(ofSlot: "you.detail.emergency-contact-phone") == .other)
        #expect(SafariSharing.kind(ofSlot: "you.detail.blood-type") == .other)
        #expect(SafariSharing.kind(ofSlot: "trip.departure") == .travel)
        #expect(SafariSharing.kind(ofSlot: "family.father.fullName") == .family)
    }

    @Test func sharesNamesAddressAndNumbersByDefault() {
        let defaults = Set(SafariSharing.Kind.allCases.filter(\.isOnByDefault))
        #expect(defaults == [.names, .address, .numbers])
    }

    @Test func sharesNoNumberWhileNumbersAreOff() {
        func allows(_ slot: String, _ isSensitive: Bool, _ kinds: Set<SafariSharing.Kind>) -> Bool {
            SafariSharing.allows(FormEntry(slot: slot, label: slot, group: "You", kind: .text, isSensitive: isSensitive, sealed: Data()), in: kinds)
        }
        let withoutNumbers = Set(SafariSharing.Kind.allCases).subtracting([.numbers])
        for slot in ["you.detail.social-security-number", "family.father.passportNumber"] {
            #expect(!allows(slot, true, withoutNumbers))
            #expect(allows(slot, true, Set(SafariSharing.Kind.allCases)))
            #expect(!allows(slot, true, [.numbers]), "Its own kind counts too")
        }
        #expect(allows("you.detail.blood-type", false, withoutNumbers) && allows("family.father.fullName", false, withoutNumbers))
    }

    @Test func showsTheFillButtonUntilYouTurnItOff() {
        let before = SafariSharing.defaults.object(forKey: SafariSharing.fillButtonKey)
        defer { SafariSharing.defaults.set(before, forKey: SafariSharing.fillButtonKey) }
        SafariSharing.defaults.removeObject(forKey: SafariSharing.fillButtonKey)
        #expect(SafariSharing.showsFillButton)
        SafariSharing.showsFillButton = false
        #expect(!SafariSharing.showsFillButton)
    }

    /// The setup guide reads these: the date at most once a minute, a change of access at once.
    @Test func remembersWhenTheExtensionLastSpoke() {
        let before = (SafariSharing.lastSeen, SafariSharing.hasAllSites)
        defer { (SafariSharing.lastSeen, SafariSharing.hasAllSites) = before }
        SafariSharing.lastSeen = nil
        SafariSharing.hasAllSites = nil
        #expect(SafariSharing.lastSeen == nil && SafariSharing.hasAllSites == nil)

        let start = Date(timeIntervalSince1970: 1_800_000_000)
        SafariSharing.recordMessage(hasAllSites: false, at: start)
        #expect(SafariSharing.lastSeen == start && SafariSharing.hasAllSites == false)
        SafariSharing.recordMessage(hasAllSites: true, at: start + 30)
        #expect(SafariSharing.lastSeen == start && SafariSharing.hasAllSites == true)
        SafariSharing.recordMessage(hasAllSites: nil, at: start + 61)
        #expect(SafariSharing.lastSeen == start + 61 && SafariSharing.hasAllSites == true)
    }

    /// Whom you can choose: nobody while it's only you, and nobody with nothing you share.
    @Test func offersTheOthersWithSomethingToFill() {
        func person(_ name: String, _ slots: [String]) -> AutoFillStore.Family.Person {
            .init(name: name, entries: slots.map { FormEntry(slot: $0, label: $0, group: name, kind: .text, isSensitive: false, sealed: Data()) })
        }
        let kinds: Set<SafariSharing.Kind> = [.names, .numbers]
        func people(_ others: [AutoFillStore.Family.Person]) -> [String] {
            SafariSharing.people(in: .init(owner: "Anna", people: others), kinds: kinds)
        }
        #expect(SafariSharing.people(in: nil, kinds: kinds) == [])
        #expect(people([]) == [])
        #expect(people([person("David", ["address.city"])]) == [])
        #expect(people([person("Emma", ["you.givenName"]), person("Li", ["address.city"]), person("David", ["passport.number"])]) == ["Anna", "Emma", "David"])
    }

    /// The Safari page script copies the app's scan, fill and undo code. Every line of the app's code must still be
    /// in it, so the two never drift apart.
    @Test func safariPageScriptHasTheAppsCode() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "DossierSafari/content.js")
        func lines(_ script: String) -> [String] { script.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        let script = Set(lines(try String(contentsOf: url, encoding: .utf8)))
        for code in [WebFillScript.scan, WebFillScript.fill, WebFillScript.undo] {
            let missing = lines(code).filter { !script.contains($0) }
            #expect(missing.isEmpty, "Copy WebFillScript changes into DossierSafari/content.js: \(missing.prefix(3))")
        }
    }

    /// The setup guide draws the bar that the page script shows, and says the same.
    @Test func theGuideDrawsTheRealBar() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "DossierSafari/content.js")
        let script = try String(contentsOf: url, encoding: .utf8)
        let words = [
            (FillBarText.offer(5), "`Fill ${count} fields`"), (FillBarText.includes("passport number"), "`Includes your ${numbers[0]}`"),
            (FillBarText.done(5), "`Filled ${filled}${filled === 1 ? ' field' : ' fields'}`"), (FillBarText.undo, "'Undo'"),
        ]
        for (drawn, real) in words {
            #expect(script.contains(real), "The page's bar changed: change FillBarText too")
            let said = [("${count}", "5"), ("${numbers[0]}", "passport number"), ("${filled}", "5"), ("${filled === 1 ? ' field' : ' fields'}", " fields"), ("`", ""), ("'", "")]
                .reduce(real) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
            #expect(said == drawn)
        }
    }
}
