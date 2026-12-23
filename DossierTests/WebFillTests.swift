import Foundation
import Testing
import UIKit
import WebKit
@testable import Dossier

/// Loads the sample web form into a real web view and fills it, so the page scripts are tested end to end.
@MainActor
struct WebFillTests {
    /// Choosing someone else takes back every fill, so their values and yours never meet in one form.
    @Test func takesBackEveryFillForSomeoneElse() async throws {
        let session = await load(html: "<label>Family name <input id='a'></label><label>Email <input id='b' value=''></label>")
        _ = await session.fillPage(from: FormCatalog(entries: [try entry("you.familyName", "ERIKSSON")]))
        _ = await session.fillPage(from: FormCatalog(entries: [try entry("you.detail.email", "anna@example.com")]))
        #expect(try await value("a", in: session) == "ERIKSSON")
        #expect(try await value("b", in: session) == "anna@example.com")
        await session.takeBack()
        #expect(try await value("a", in: session) == "")
        #expect(try await value("b", in: session) == "")
        #expect(!session.canUndo && !session.hasFilled)
    }

    func load(_ name: String = "Sample web form") async throws -> WebFillSession {
        let url = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "SampleDocuments/\(name).html")
        return await load(html: try String(contentsOf: url, encoding: .utf8))
    }

    /// In a session that's open already, or in a new one.
    @discardableResult
    func load(html: String, in open: WebFillSession? = nil) async -> WebFillSession {
        let session = open ?? WebFillSession()
        // As wide as a phone, so every field has a size.
        session.webView.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        await withCheckedContinuation { continuation in
            session.onPageLoaded = { continuation.resume() }
            session.webView.loadHTMLString(html, baseURL: URL(string: "https://example.test/"))
        }
        return session
    }

    func entry(_ slot: String, _ value: String, kind: FormValueKind = .text, row: Int? = nil) throws -> FormEntry {
        FormEntry(slot: slot, row: row, label: slot, group: "Test", kind: kind, isSensitive: false, sealed: try Sealer.shared.seal(value, sensitive: false))
    }

    func value(_ id: String, in session: WebFillSession) async throws -> String {
        try await session.webView.evaluateJavaScript("document.getElementById('\(id)').value") as? String ?? ""
    }

    @Test func readsAndFillsAWholePage() async throws {
        let session = try await load()
        let fields = await session.scan()
        #expect(fields.contains { $0.label == "Surnames" && $0.context.contains("Personal information") })
        let sex = try #require(fields.first { $0.inputType == "radio" })
        #expect(sex.options == ["Male", "Female"])
        #expect(sex.label == "Sex")
        #expect(fields.contains { $0.inputType == "file" })

        let catalog = FormCatalog(entries: [
            try entry("you.familyName", "ERIKSSON"), try entry("you.givenName", "ANNA"), try entry("you.givenNames", "ANNA MARIA"),
            try entry("you.dateOfBirth", "1990-08-12", kind: .date), try entry("you.sex", "F", kind: .sex),
            try entry("you.cityOfBirth", "STOCKHOLM"), try entry("you.nationality", "SWEDEN", kind: .country),
            try entry("passport.expiryDate", "2029-03-14", kind: .date),
            try entry("address.street", "88 Pine Ave"), try entry("address.city", "Portland"), try entry("address.postalCode", "97205"),
            try entry("previousAddress.street", "412 Alder St", row: 0), try entry("previousAddress.city", "Seattle", row: 0),
            try entry("previousAddress.street", "1 Main St", row: 1), try entry("previousAddress.city", "Boston", row: 1),
            try entry("previousAddress.street", "9 Elm St", row: 2), try entry("previousAddress.city", "Austin", row: 2),
            try entry("family.spouse.familyName", "LINDQVIST"), try entry("family.spouse.dateOfBirth", "1988-01-02", kind: .date),
            try entry("family.father.fullName", "ERIK ERIKSSON"), try entry("you.detail.email", "anna@example.com"),
        ])
        let slots = Set(catalog.slots.map(\.slot))
        var matches: [String: FieldMatch] = [:]
        for field in fields where field.inputType != "file" {
            if let match = FormMatcher.match(field, slots: slots) { matches[field.id] = match }
        }
        let assignment = FormMatcher.assign(fields, matches: matches, catalog: catalog)
        #expect(assignment.remaining["Previous addresses"] == 1)

        var values: [String: [String]] = [:]
        for field in fields {
            guard let id = assignment.entries[field.id], let entry = catalog.entry(id), let value = catalog.value(of: entry, context: nil) else { continue }
            values[field.id] = FormMatcher.candidates(for: value, kind: entry.kind, part: matches[field.id]?.part, field: field)
        }
        let results = await session.fill(values)
        #expect(results.values.allSatisfy { $0 })

        #expect(try await value("surname", in: session) == "ERIKSSON")
        #expect(try await value("given", in: session) == "ANNA MARIA")
        #expect(try await value("dobDay", in: session) == "12")
        #expect(try await value("dobMonth", in: session) == "AUG")
        #expect(try await value("dobYear", in: session) == "1990")
        #expect(try await session.webView.evaluateJavaScript("document.getElementById('sexF').checked") as? Bool == true)
        #expect(try await value("pobCity", in: session) == "STOCKHOLM")
        #expect(try await value("nat", in: session) == "SWEDEN")
        #expect(try await value("ppx", in: session) == "03/14/2029")
        #expect(try await value("street", in: session) == "88 Pine Ave")
        #expect(try await value("prev0", in: session) == "412 Alder St")
        #expect(try await value("prev1city", in: session) == "Boston")
        #expect(try await value("spouseSurname", in: session) == "LINDQVIST")
        #expect(try await value("spouseDob", in: session) == "01/02/1988")
        #expect(try await value("father", in: session) == "ERIK ERIKSSON")
        #expect(try await value("email", in: session) == "anna@example.com")
        // An eligibility question is left alone.
        #expect(try await value("ineligible", in: session) == "")
    }

    /// After "Add another" adds a row, filling again puts the next address in it, and leaves the rows
    /// already filled alone.
    @Test func continuesWithTheNextRow() async throws {
        let session = try await load()
        let catalog = FormCatalog(entries: [
            try entry("previousAddress.street", "412 Alder St", row: 0), try entry("previousAddress.street", "1 Main St", row: 1),
            try entry("previousAddress.street", "9 Elm St", row: 2),
        ])
        func fillPage() async {
            let fields = await session.scan()
            var matches: [String: FieldMatch] = [:]
            for field in fields { if let match = FormMatcher.match(field, slots: ["previousAddress.street"]) { matches[field.id] = match } }
            let assignment = FormMatcher.assign(fields, matches: matches, catalog: catalog)
            var values: [String: [String]] = [:]
            for field in fields where field.currentValue.isEmpty {
                guard let id = assignment.entries[field.id], let entry = catalog.entry(id), let value = catalog.value(of: entry, context: nil) else { continue }
                values[field.id] = [value]
            }
            _ = await session.fill(values)
        }
        await fillPage()
        // The site's "Add another" button adds a third row.
        _ = try await session.webView.evaluateJavaScript("""
            const row = document.createElement('div');
            row.innerHTML = '<label for="prev2">Street address</label><input id="prev2" name="dtlPrevAddr$ctl02$tbxStreet">';
            document.getElementById('prev1city').after(row); true
            """)
        await fillPage()
        #expect(try await value("prev0", in: session) == "412 Alder St")
        #expect(try await value("prev2", in: session) == "9 Elm St")
    }
}

/// Whole forms the way real sites build them, filled with one tap: a visa application, a rental application, a job
/// application with fields that React controls, an address with a list of states, and a phone in three boxes. A
/// field's `data-want` says what it should hold; every other field must stay empty.
extension WebFillTests {
    /// Every field that holds something else than it should.
    func wrongFields(in session: WebFillSession) async throws -> [String] {
        try await session.webView.evaluateJavaScript("""
            Array.from(document.querySelectorAll('input:not([type=hidden], [type=file], [type=checkbox]), select, textarea')).flatMap((el) => {
                const want = el.dataset.want ?? '', got = el.type === 'radio' ? (el.checked ? 'yes' : '') : el.tagName === 'SELECT' ? (el.selectedIndex > 0 ? el.options[el.selectedIndex].text : '') : el.value;
                return got === want || (want && el.value === want && el.type !== 'radio') ? [] : [`${el.id || el.name}: ${got}, not ${want}`];
            })
            """) as? [String] ?? ["No answer"]
    }

    func allValues(in session: WebFillSession) async throws -> [String] {
        try await session.webView.evaluateJavaScript("Array.from(document.querySelectorAll('input, select, textarea')).map((el) => (el.id || el.name) + '=' + (/checkbox|radio/.test(el.type) ? el.checked : el.value))") as? [String] ?? []
    }

    @Test(arguments: ["Visa application", "Rental application", "Job application", "Delivery address", "Clinic registration"])
    func fillsRealFormsWithOneTap(_ name: String) async throws {
        let session = try await load("Web forms/\(name)")
        let catalog = FormCatalog(entries: try SamplePerson.entries(isGated: false))
        let before = try await allValues(in: session)
        await session.countFillable(catalog: catalog)
        let count = session.fillableCount
        #expect(count > 4)
        #expect(!session.canUndo)

        let result = await session.fillPage(from: catalog)
        // The job application has a box that drops what you don't pick from its own list.
        #expect(result.refused == (name == "Job application" ? 1 : 0))
        #expect(result.filled + result.refused >= count)
        #expect(result.numbers == 0)
        #expect(try await wrongFields(in: session) == [])
        // Nothing is left to fill, not even that one again.
        #expect(session.fillableCount == 0)

        #expect(session.canUndo && session.hasFilled)
        #expect(await session.undo() >= result.filled)
        #expect(try await allValues(in: session) == before)
        #expect(!session.canUndo && !session.hasFilled)
    }

    /// What you typed stays, and Undo takes back only what Dossier wrote.
    @Test func keepsWhatYouTyped() async throws {
        let session = try await load()
        _ = try await session.webView.evaluateJavaScript("document.getElementById('surname').value = 'Svensson'; true")
        _ = await session.fillPage(from: FormCatalog(entries: [try entry("you.familyName", "ERIKSSON"), try entry("you.detail.email", "anna@example.com")]))
        #expect(try await value("surname", in: session) == "Svensson")
        #expect(try await value("email", in: session) == "anna@example.com")
        _ = try await session.webView.evaluateJavaScript("document.getElementById('email').value = 'me@example.com'; true")
        #expect(await session.undo() == 0)
        #expect(try await value("email", in: session) == "me@example.com")
    }

    /// A form from another site inside the page, such as a job application on a company's own page, is filled together
    /// with it. One that you can't see isn't.
    @Test func fillsFormsFromOtherSitesInThePage() async throws {
        func frame(_ name: String, _ style: String) -> String {
            let form = "<label>First name <input name='\(name)-first'></label><label>Last name <input name='\(name)-last'></label>"
            return "<iframe width='340' height='300' style='\(style)' src=\"data:text/html,\(form.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")\"></iframe>"
        }
        let session = await load(html: "<label>Email <input id='email'></label>" + frame("job", "") + frame("trap", "opacity: 0"))
        let catalog = FormCatalog(entries: try SamplePerson.entries(isGated: false))
        // A frame says so itself when it has fields.
        var fields: [FieldDescriptor] = []
        for _ in 0..<50 {
            fields = await session.scan()
            if fields.count > 1 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(fields.map(\.memoryKey) == ["id:email", "name:job-first", "name:job-last"])

        let result = await session.fillPage(from: catalog)
        #expect(result.filled == 3)
        #expect(await session.scan().map(\.currentValue) == ["anna@example.com", "ANNA", "ERIKSSON"])

        // Another fill on the page alone: Undo takes back only that one.
        _ = try await session.webView.evaluateJavaScript("document.getElementById('email').value = ''; true")
        #expect(await session.fillPage(from: catalog).filled == 1)
        #expect(await session.undo() == 1)
        #expect(await session.scan().map(\.currentValue) == ["", "ANNA", "ERIKSSON"])
    }

    /// Between Dossier's look at a page and the fill, the site can hide a frame or go on to another page. Neither gets
    /// anything then.
    @Test func fillsOnlyWhatYouReviewed() async throws {
        let field = "<label>Family name <input id='a'></label>"
        let session = await load(html: field + "<iframe width='340' height='300' src=\"data:text/html,<label>First name <input name='b'></label>\"></iframe>")
        let catalog = FormCatalog(entries: try SamplePerson.entries(isGated: false))
        var plan = await session.plan(for: catalog)
        for _ in 0..<50 where plan.fields.count < 2 {
            try await Task.sleep(for: .milliseconds(100))
            plan = await session.plan(for: catalog)
        }
        #expect(plan.items(in: catalog).count == 2)
        _ = try await session.webView.evaluateJavaScript("document.querySelector('iframe').style.opacity = 0; true")
        #expect(await session.fill(plan.items(in: catalog), on: plan.page, from: catalog).filled == 1)
        #expect(try await value("a", in: session) == "ERIKSSON")

        await load(html: field, in: session)
        #expect(await session.scan().count == 1)
        #expect(await session.fill(plan.items(in: catalog), on: plan.page, from: catalog).isEmpty)
        #expect(try await value("a", in: session) == "")
    }

    /// Sites hide fields to catch robots, and some to get more than you'd give. One can also go while Face ID or the
    /// review shows.
    @Test func leavesFieldsThatYouCannotSee() async throws {
        let hidden = ["opacity: .02", "filter: opacity(0)", "clip-path: inset(50%)", "height: 0; overflow: hidden", "position: fixed; left: 100vw"]
        let session = await load(html: "<label>Family name <input id='a'></label><label>Email <input id='b'></label>"
            + hidden.map { "<div style='\($0)'><label>Phone <input></label></div>" }.joined())
        let catalog = FormCatalog(entries: try SamplePerson.entries(isGated: false))
        let plan = await session.plan(for: catalog)
        #expect(plan.fields.map(\.memoryKey) == ["id:a", "id:b"])
        _ = try await session.webView.evaluateJavaScript("document.getElementById('b').style.opacity = 0; true")
        #expect(await session.fill(plan.items(in: catalog), on: plan.page, from: catalog).filled == 1)
        #expect(try await value("b", in: session) == "")
    }

    /// A state that comes up after the country, and one tap takes both.
    @Test func fillsWhatComesUpAfterAChoice() async throws {
        let session = await load(html: """
            <label>Email <input id="email"></label>
            <label>Country <select id="country"><option></option><option>Canada</option><option>United States</option></select></label>
            <div id="more"></div>
            <script>
                document.getElementById('country').addEventListener('change', () => setTimeout(() => {
                    document.getElementById('more').innerHTML = '<label>State <select id="state"><option></option><option>Ohio</option><option>Oregon</option></select></label>';
                }, 40));
            </script>
            """)
        let result = await session.fillPage(from: FormCatalog(entries: try SamplePerson.entries(isGated: false)))
        #expect(result.filled == 3)
        #expect(try await value("state", in: session) == "Oregon")
        #expect(await session.undo() >= 2)
        #expect(try await value("email", in: session) == "")
        #expect(try await value("country", in: session) == "")
    }

    /// The review marks what's on the page already, however the site writes it.
    @Test func knowsWhatsOnThePage() throws {
        let catalog = FormCatalog(entries: try SamplePerson.entries(isGated: false))
        func item(_ slot: String, holds value: String, options: [String] = []) throws -> WebFillItem {
            var field = FieldDescriptor(id: slot, memoryKey: slot, label: slot, inputType: options.isEmpty ? "text" : "select", options: options)
            field.currentValue = value
            return WebFillItem(field: field, entry: try #require(catalog.entries(slot: slot).first), part: nil)
        }
        #expect(try item("you.detail.phone", holds: "503.555.0134").isOnPage(in: catalog))
        #expect(try item("address.state", holds: "Oregon", options: ["", "Ohio", "Oregon"]).isOnPage(in: catalog))
        #expect(try !item("you.familyName", holds: "Svensson").isOnPage(in: catalog))
        #expect(try !item("you.familyName", holds: "").isOnPage(in: catalog))
        let blood = FormCatalog(entries: [try entry("you.detail.blood-type", "A-")])
        #expect(!WebFillItem(field: FieldDescriptor(id: "b", memoryKey: "b", label: "Blood type", currentValue: "A+"), entry: blood.entries[0], part: nil).isOnPage(in: blood))
    }

    /// "A-" isn't "A+", and "Married" isn't "Never married".
    @Test func picksTheChoiceThatSaysTheSame() async throws {
        let session = await load(html: """
            <label>Blood type <select id="a"><option></option><option>A+</option><option>A-</option></select></label>
            <label>Marital status <select id="b"><option></option><option>Never married</option><option>Currently married</option></select></label>
            """)
        _ = await session.fillPage(from: FormCatalog(entries: [try entry("you.detail.blood-type", "A-"), try entry("you.detail.marital-status", "Married")]))
        #expect(try await value("a", in: session) == "A-")
        #expect(try await value("b", in: session) == "Currently married")
    }

    @Test func saysWhatAFillDid() {
        #expect(WebFillNote(WebFillResult(filled: 21, left: 4, uploads: 1)).title == "Filled 21 fields")
        #expect(WebFillNote(WebFillResult(filled: 21, left: 4, uploads: 1)).details == "1 file to attach · 4 left for you")
        #expect(WebFillNote(WebFillResult(filled: 1, numbers: 2)).details == "2 numbers need Face ID")
        #expect(WebFillNote(WebFillResult(filled: 3, remaining: ["Previous addresses": 2])).hint == "For 2 more previous addresses, use the site’s Add button, then tap Fill.")
        #expect(WebFillNote(WebFillResult(refused: 2)).isWarning)
        #expect(WebFillNote(WebFillResult(attached: 1)).title == "Attached 1 file")
    }
}
