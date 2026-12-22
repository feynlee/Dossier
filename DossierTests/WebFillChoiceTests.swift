import Testing
@testable import Dossier

@MainActor
struct WebFillChoiceTests {
    /// The person chosen for a site stays for that site only, until they leave the vault.
    @Test func remembersWhomEachSiteIsFor() {
        let people = ["Anna", "David", "Emma"], site = "choice.example", next = "other.example"
        defer { WebFillChoice.choose(nil, for: site) }
        #expect(WebFillChoice.person(for: site, among: people) == (nil, false))
        WebFillChoice.choose("Emma", for: site)
        #expect(WebFillChoice.person(for: site, among: people) == ("Emma", false))
        #expect(WebFillChoice.person(for: next, among: people) == (nil, false))
        #expect(WebFillChoice.person(for: site, among: ["Anna", "David"]) == (nil, true))
        #expect(WebFillChoice.person(for: site, among: people) == (nil, false), "Yours from then on")
        WebFillChoice.choose("David", for: site)
        WebFillChoice.choose(nil, for: site)
        #expect(WebFillChoice.person(for: site, among: people) == (nil, false))
    }
}
