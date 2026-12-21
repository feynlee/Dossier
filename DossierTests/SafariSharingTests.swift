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

    /// The Safari page script copies the app's scan and fill code. Every line of the app's code must still be
    /// in it, so the two never drift apart.
    @Test func safariPageScriptHasTheAppsScanAndFillCode() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "DossierSafari/content.js")
        let script = try String(contentsOf: url, encoding: .utf8)
        // The helpers end in "};" with no newline, so the next line joins them. Split there too.
        let lines = (WebFillScript.scan + "\n" + WebFillScript.fill)
            .replacingOccurrences(of: "};", with: "};\n")
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "return fields;" && $0 != "return results;" }
        let missing = lines.filter { !script.contains($0) }
        #expect(missing.isEmpty, "Copy WebFillScript changes into DossierSafari/content.js: \(missing.prefix(3))")
    }
}
