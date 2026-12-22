import Foundation
import LocalAuthentication
import Observation
import UniformTypeIdentifiers
import WebKit

/// A web page you're filling in. Dossier reads its fields, matches them to your values, and writes them when
/// you tap Fill. Undo takes them back. It never submits anything: the site's own buttons stay yours to press.
@MainActor
@Observable
final class WebFillSession: NSObject, WKNavigationDelegate, WKUIDelegate {
    /// Made when it's first shown: SwiftUI makes a session each time it draws around the browser, and keeps one.
    @ObservationIgnored private(set) lazy var webView: WKWebView = makeWebView()

    private(set) var url: URL?
    private(set) var title = ""
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isLoading = false
    private(set) var progress = 0.0
    /// Empty fields on the page that Dossier can fill, counted again when the page shows other fields.
    private(set) var fillableCount = 0
    private(set) var isFilling = false
    /// Whether Dossier filled fields on this page, and whether that can still be undone.
    private(set) var hasFilled = false
    private(set) var canUndo = false
    private(set) var loadError: String?
    /// A site's upload field is asking for files. Dossier's picker answers it.
    private(set) var upload: UploadRequest?
    /// The site shows a message, or asks something, and waits for you.
    private(set) var dialog: PageDialog?

    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    /// Forms from other sites inside the page, such as a job application on a company's own page. Scripts in the
    /// page can't read them.
    @ObservationIgnored private var frames: [(id: String, info: WKFrameInfo)] = []
    /// Where the last fill wrote: the page ("") or its frames.
    @ObservationIgnored private var written: Set<String> = []
    /// Where any fill wrote since the page loaded, and the upload fields that got a file.
    @ObservationIgnored private var touched: Set<String> = []
    @ObservationIgnored private var attached: Set<String> = []
    /// Fields of this page that didn't keep their value. They aren't filled again.
    @ObservationIgnored private var refused: Set<String> = []
    /// Grows with each new page. Values for one page never go into the next.
    @ObservationIgnored private(set) var page = 0
    @ObservationIgnored private var answered = Date.distantPast
    /// Dossier's scripts run here, out of the page's reach.
    private let world = WKContentWorld.world(name: "Dossier")

    /// The site, for remembering matches: "ceac.state.gov".
    var site: String { url?.host()?.lowercased() ?? "" }
    /// The site of the page that's shown. `site` is the next one's while that still loads.
    private(set) var pageSite = ""

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.defaultWebpagePreferences.preferredContentMode = .mobile
        for script in [WebFillScript.watchUploads, WebFillScript.watchFields] {
            configuration.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world))
        }
        configuration.userContentController.add(FieldsWatcher(session: self), contentWorld: world, name: "fields")
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        observations = [
            webView.observe(\.canGoBack) { [weak self] view, _ in MainActor.assumeIsolated { self?.canGoBack = view.canGoBack } },
            webView.observe(\.canGoForward) { [weak self] view, _ in MainActor.assumeIsolated { self?.canGoForward = view.canGoForward } },
            webView.observe(\.estimatedProgress) { [weak self] view, _ in MainActor.assumeIsolated { self?.progress = view.estimatedProgress } },
            webView.observe(\.url) { [weak self] view, _ in MainActor.assumeIsolated { self?.url = view.url } },
            webView.observe(\.title) { [weak self] view, _ in MainActor.assumeIsolated { self?.title = view.title ?? "" } },
        ]
        return webView
    }

    /// Opens an address, adding https:// when it's missing.
    func open(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let address = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: address) else { return }
        loadError = nil
        webView.load(URLRequest(url: url))
        WebFillHistory.record(url)
    }

    /// The browser is gone from the screen.
    func close() {
        onPageLoaded = nil
        onFieldsChanged = nil
        finishUpload(nil)
        answer(nil)
        webView.stopLoading()
        // The site has them now, or never will.
        UploadFiles.clear()
    }

    // MARK: Reading and writing

    /// Runs one of Dossier's scripts in the page, or in a frame of it. Nil when the frame is gone, or shows another
    /// page now.
    private func run(_ script: String, _ arguments: [String: Any] = [:], in frame: String = "") async -> Any? {
        guard !frame.isEmpty else { return try? await webView.callAsyncJavaScript(script, arguments: arguments, contentWorld: world) }
        guard let info = frames.first(where: { $0.id == frame })?.info else { return nil }
        let check = "if (window.__dossierFrame !== frameID) return null;\n"
        return try? await webView.callAsyncJavaScript(check + script, arguments: arguments.merging(["frameID": frame]) { $1 }, in: info, contentWorld: world)
    }

    /// The page's fields, and those of the forms inside it, described for the matcher.
    func scan() async -> [FieldDescriptor] {
        var fields = Self.fields(await run(WebFillScript.scan), in: "")
        for frame in await shownFrames() { fields += Self.fields(await run(WebFillScript.scan, in: frame), in: frame) }
        return fields
    }

    /// The frames you can see now. A site could ask for more in the others than it shows.
    private func shownFrames() async -> [String] {
        guard !frames.isEmpty, let places = await run(WebFillScript.shownFrames) as? [String] else { return [] }
        var shown: [String] = []
        for frame in frames.map(\.id) {
            if let place = await run(WebFillScript.framePlace, in: frame) as? String, places.contains(place) { shown.append(frame) }
        }
        return shown
    }

    /// A frame's fields have its name before their token: "k3x9/d4".
    private static func fields(_ found: Any?, in frame: String) -> [FieldDescriptor] {
        (found as? [[String: Any]] ?? []).compactMap { item in
            guard var field = FieldDescriptor(webField: item) else { return nil }
            if !frame.isEmpty { field.id = "\(frame)/\(field.id)" }
            return field
        }
    }

    private static func place(of id: String) -> (frame: String, token: String) {
        guard let slash = id.firstIndex(of: "/") else { return ("", id) }
        return (String(id[..<slash]), String(id[id.index(after: slash)...]))
    }

    /// Writes values into fields: field id → ways to write the value. Returns which kept theirs. `more` adds to the
    /// last fill, so `undo` takes back both.
    func fill(_ values: [String: [String]], more: Bool = false) async -> [String: Bool] {
        var results: [String: Bool] = [:]
        if !more { written = [] }
        // The site can hide a frame while Face ID or the review shows.
        let shown = await shownFrames()
        for (frame, values) in Dictionary(grouping: values, by: { Self.place(of: $0.key).frame }).sorted(by: { $0.key < $1.key }) where frame.isEmpty || shown.contains(frame) {
            let items: [[String: Any]] = values.map { ["token": Self.place(of: $0.key).token, "candidates": $0.value] }
            let kept = await run(WebFillScript.fill, ["items": items, "more": more && written.contains(frame)], in: frame) as? [String: Bool] ?? [:]
            for (token, isKept) in kept { results[frame.isEmpty ? token : "\(frame)/\(token)"] = isKept }
            written.insert(frame)
            touched.insert(frame)
        }
        if results.values.contains(true) {
            hasFilled = true
            canUndo = true
        }
        return results
    }

    /// Puts back what the fields held before the last fill. Returns how many it put back.
    func undo() async -> Int {
        var count = 0
        for frame in written { count += await run(WebFillScript.undo, in: frame) as? Int ?? 0 }
        written = []
        hasFilled = false
        canUndo = false
        return count
    }

    /// Takes back everything Dossier wrote on this page, in every fill, and the files it attached. For filling it for
    /// someone else, so that two people's values never meet in one form. What you changed since stays.
    func takeBack() async {
        isFilling = true
        defer { isFilling = false }
        let (frames, files) = (touched, attached)
        (touched, attached, written, refused) = ([], [], [], [])
        hasFilled = false
        canUndo = false
        fillableCount = 0
        for frame in frames { _ = await run(WebFillScript.undoAll, in: frame) }
        for id in files {
            let (frame, token) = Self.place(of: id)
            _ = await run(WebFillScript.detach, ["token": token], in: frame)
        }
    }

    /// Attaches a file to an upload field.
    func attach(_ data: Data, name: String, type: String, to id: String) async -> Bool {
        let (frame, token) = Self.place(of: id)
        let isAttached = await run(WebFillScript.attach, ["token": token, "name": name, "type": type, "base64": data.base64EncodedString()], in: frame) as? Bool ?? false
        if isAttached { attached.insert(id) }
        return isAttached
    }

    // MARK: Filling a form

    /// The page's fields with the values Dossier knows for them, by its rules and by what you chose on this site.
    func plan(for catalog: FormCatalog) async -> WebFillPlan {
        let page = self.page, fields = await scan()
        let matches = FormMatcher.matches(fields, slots: Set(catalog.slots.map(\.slot)), memory: FormMemory.matches(for: site))
        return WebFillPlan(page: page, site: site, fields: fields, matches: matches)
    }

    /// Counts what the Fill button can do, when the page shows other fields.
    func countFillable(catalog: FormCatalog) async {
        guard !isFilling else { return }
        let count = open(in: await plan(for: catalog), catalog: catalog).count
        if count != fillableCount, !isFilling { fillableCount = count }
    }

    /// The empty fields Dossier has a value for.
    private func open(in plan: WebFillPlan, catalog: FormCatalog) -> [WebFillItem] {
        plan.items(in: catalog).filter { $0.field.currentValue.isEmpty && !refused.contains($0.field.id) }
    }

    /// One tap: writes every empty field Dossier knows, then the ones that come up because of it, such as the
    /// state after the country.
    func fillPage(from catalog: FormCatalog) async -> WebFillResult {
        await fill(from: catalog, on: page) { [self] done in
            open(in: await plan(for: catalog), catalog: catalog).filter { !done.contains($0.field.id) }
        }
    }

    /// Writes the values you chose in the review of a page, and attaches the files (upload field → file).
    func fill(_ items: [WebFillItem], attaching files: [String: URL] = [:], on page: Int, from catalog: FormCatalog) async -> WebFillResult {
        await fill(from: catalog, attaching: files, on: page) { done in done.isEmpty ? items : [] }
    }

    /// Writes what `next` gives, in two rounds at most. It asks for Face ID once, and only for a number. Without
    /// Face ID the numbers are left, and the rest still goes in. It stops when the site goes on to another page.
    private func fill(from catalog: FormCatalog, attaching files: [String: URL] = [:], on page: Int, next: (Set<String>) async -> [WebFillItem]) async -> WebFillResult {
        isFilling = true
        defer { isFilling = false }
        var result = WebFillResult()
        var context: LAContext?
        var hasAsked = false
        var done: Set<String> = [], skipped: Set<String> = []
        for round in 0..<2 {
            let items = await next(done)
            guard !items.isEmpty, page == self.page else { break }
            done.formUnion(items.map(\.field.id))
            if !hasAsked, items.contains(where: \.entry.isSensitive) {
                context = try? await Authenticator.authenticate(reason: "Fill your document numbers")
                hasAsked = true
            }
            var values: [String: [String]] = [:]
            for item in items {
                let candidates = item.candidates(in: catalog, context: context)
                if !candidates.isEmpty { values[item.field.id] = candidates } else if item.entry.isSensitive { skipped.insert(item.field.id) }
            }
            guard page == self.page else { break }
            let kept = await fill(values, more: round > 0)
            result.filled += kept.values.filter { $0 }.count
            let lost = kept.filter { !$0.value }.keys
            result.refused += lost.count
            refused.formUnion(lost)
        }
        for (field, file) in files {
            guard let data = await UploadFiles.read(file), page == self.page else { continue }
            if await attach(data, name: file.lastPathComponent, type: UploadFiles.type(of: file), to: field) { result.attached += 1 }
        }
        let after = await plan(for: catalog)
        result.numbers = skipped.count
        result.left = after.fields.filter { $0.isLeftForYou && !skipped.contains($0.id) && !refused.contains($0.id) }.count
        result.uploads = after.fields.filter { $0.inputType == "file" && $0.currentValue.isEmpty }.count
        result.remaining = after.remaining(in: catalog)
        fillableCount = open(in: after, catalog: catalog).count
        return result
    }

    /// The page as a PDF, such as a confirmation, to keep in the vault.
    func pagePDF() async -> Data? {
        try? await webView.pdf()
    }

    // MARK: Uploads

    /// A site's upload field, tapped: Dossier shows its own picker, with the documents that fit first.
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let field = try? await webView.callAsyncJavaScript(WebFillScript.lastUpload, in: frame, contentWorld: world) as? [String: Any]
        upload?.finish(nil)
        return await withCheckedContinuation { continuation in
            upload = UploadRequest(
                label: field?["label"] as? String ?? "",
                accept: field?["accept"] as? String ?? "",
                allowsMultiple: parameters.allowsMultipleSelection
            ) { continuation.resume(returning: $0) }
        }
    }

    /// Answers the upload field: the files to attach, or nil when you cancel.
    func finishUpload(_ urls: [URL]?) {
        upload?.finish(urls)
        upload = nil
    }

    // MARK: The site's dialogs

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        _ = await ask(message, .message)
    }

    /// Without this the answer is always no, and some forms never save or go on.
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await ask(message, .question) != nil
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        await ask(prompt, .text(defaultText ?? ""))
    }

    private func ask(_ message: String, _ kind: PageDialog.Kind) async -> String? {
        dialog?.finish(nil)
        // One that follows right after another waits until that is off the screen.
        if answered.timeIntervalSinceNow > -0.5 { try? await Task.sleep(for: .milliseconds(500)) }
        return await withCheckedContinuation { continuation in
            dialog = PageDialog(message: message, kind: kind) { continuation.resume(returning: $0) }
        }
    }

    /// Answers the site's dialog: your text, "" for OK, or nil for Cancel.
    func answer(_ text: String?) {
        guard let dialog else { return }
        self.dialog = nil
        answered = .now
        dialog.finish(text)
    }

    // MARK: Navigation

    @ObservationIgnored var onPageLoaded: (() -> Void)?
    /// The page shows other fields than before, or you changed one.
    @ObservationIgnored var onFieldsChanged: (() -> Void)?

    fileprivate func fieldsChanged(in frame: String, _ info: WKFrameInfo) {
        if !frame.isEmpty, !frames.contains(where: { $0.id == frame }) { frames.append((frame, info)) }
        onFieldsChanged?()
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        loadError = nil
    }

    /// Another page is there now.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        page += 1
        pageSite = webView.url?.host()?.lowercased() ?? ""
        frames = []
        written = []
        touched = []
        attached = []
        refused = []
        fillableCount = 0
        hasFilled = false
        canUndo = false
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        onPageLoaded?()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        // Cancelled, or a file to download (102): the page you were on is still there.
        if ![NSURLErrorCancelled, 102].contains((error as NSError).code) { loadError = error.localizedDescription }
    }

    /// Links that open a new window open here instead.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }

    /// Clears sign-ins and cookies for every site opened in Dossier.
    static func clearWebsiteData() async {
        let store = WKWebsiteDataStore.default()
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }
}

/// Passes on what the page script says when other fields show. A web view keeps its handlers, so this one doesn't
/// keep the session.
@MainActor
private final class FieldsWatcher: NSObject, WKScriptMessageHandler {
    private weak var session: WebFillSession?

    init(session: WebFillSession) {
        self.session = session
        super.init()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        session?.fieldsChanged(in: message.body as? String ?? "", message.frameInfo)
    }
}

// MARK: What goes where

/// A value for one field, not opened yet.
struct WebFillItem {
    let field: FieldDescriptor
    let entry: FormEntry
    let part: ValuePart?

    /// The ways to write it, best first. None for a number without Face ID.
    func candidates(in catalog: FormCatalog, context: LAContext?) -> [String] {
        guard let value = catalog.value(of: entry, context: context) else { return [] }
        return FormMatcher.candidates(for: value, kind: entry.kind, part: part, field: field)
    }

    /// What the field will show. A number shows only its last digits.
    func shown(in catalog: FormCatalog) -> String {
        if entry.isSensitive { return entry.masked ?? "•••• ••" }
        let candidates = candidates(in: catalog, context: nil)
        return FormMatcher.shown(candidates, in: field) ?? candidates.first ?? "—"
    }

    /// Whether the field holds this value already, however the site writes it: "(503) 555-0134".
    func isOnPage(in catalog: FormCatalog) -> Bool {
        let plain = { (text: String) in FormMatcher.signed(text).lowercased().filter { $0.isLetter || $0.isNumber } }
        let now = plain(field.currentValue)
        guard !now.isEmpty else { return false }
        // Only the last digits of a number are known without Face ID, and a third of one has none of those.
        guard !entry.isSensitive else { return part != nil || now.hasSuffix(plain(entry.masked ?? "")) }
        return (candidates(in: catalog, context: nil) + [shown(in: catalog)]).contains { plain($0) == now }
    }
}

/// A page's fields, and which value Dossier would put in each.
struct WebFillPlan: Identifiable {
    let id = UUID()
    /// Which page of the browser this is about.
    var page = 0
    let site: String
    let fields: [FieldDescriptor]
    var matches: [String: FieldMatch]

    /// Each matched field with its value. Fields that hold something already count too, so a second previous
    /// address goes in the second row.
    func items(in catalog: FormCatalog) -> [WebFillItem] {
        let entries = FormMatcher.assign(fields, matches: matches, catalog: catalog).entries
        return fields.compactMap { field in
            entries[field.id].flatMap(catalog.entry).map { WebFillItem(field: field, entry: $0, part: matches[field.id]?.part) }
        }
    }

    /// Rows the page has no room for yet: "Previous addresses" → 2.
    func remaining(in catalog: FormCatalog) -> [String: Int] {
        FormMatcher.assign(fields, matches: matches, catalog: catalog).remaining
    }
}

/// What a fill did, and what's left on the page.
struct WebFillResult: Equatable {
    /// Fields that kept their value, and fields the site changed or emptied.
    var filled = 0, refused = 0
    /// Numbers left out, because Face ID didn't pass.
    var numbers = 0
    var attached = 0
    /// Empty fields, and upload fields without a file.
    var left = 0, uploads = 0
    /// Rows the page has no room for yet: "Previous addresses" → 2.
    var remaining: [String: Int] = [:]

    /// Dossier had nothing for this page.
    var isEmpty: Bool { filled + refused + numbers + attached == 0 }
}

extension FieldDescriptor {
    /// Whether it's empty and yours to fill. A list that starts with a real choice may be right as it is.
    nonisolated var isLeftForYou: Bool {
        guard inputType != "file", currentValue.isEmpty else { return false }
        guard inputType == "select", let first = options.first, !FormFieldMatcher.words(first).isEmpty else { return true }
        return first.range(of: #"^\W*(select|choose|please|pick)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// Whom you fill each website for, when it isn't you. Kept only while the app runs.
enum WebFillChoice {
    private static var names: [String: String] = [:]

    /// `name` is nil for you.
    static func choose(_ name: String?, for site: String) {
        names[site] = name
    }

    /// Whom to fill `site` for, of `people` (you first): nil for you. `isGone` when the person chosen there is no
    /// longer one of them. The site is yours again then.
    static func person(for site: String, among people: [String]) -> (name: String?, isGone: Bool) {
        guard let name = names[site] else { return (nil, false) }
        guard people.dropFirst().contains(name) else {
            names[site] = nil
            return (nil, true)
        }
        return (name, false)
    }
}

/// Sites you've filled, most recent first, for the start page. Only addresses are kept.
nonisolated enum WebFillHistory {
    private static let key = "webFillRecentSites"

    static var recent: [URL] {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(URL.init(string:))
    }

    static func record(_ url: URL) {
        guard let host = url.host(), let origin = URL(string: "https://\(host)") else { return }
        var list = UserDefaults.standard.stringArray(forKey: key) ?? []
        list.removeAll { $0 == origin.absoluteString }
        list.insert(origin.absoluteString, at: 0)
        UserDefaults.standard.set(Array(list.prefix(8)), forKey: key)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

/// A site's own dialog, answered once.
@MainActor
final class PageDialog: Identifiable {
    enum Kind: Equatable { case message, question, text(String) }

    let id = UUID()
    let message: String
    let kind: Kind
    private var respond: ((String?) -> Void)?

    init(message: String, kind: Kind, respond: @escaping (String?) -> Void) {
        self.message = message
        self.kind = kind
        self.respond = respond
    }

    func finish(_ answer: String?) {
        respond?(answer)
        respond = nil
    }
}

/// A site's request for files, answered once.
@MainActor
final class UploadRequest: Identifiable {
    let id = UUID()
    /// What the field says it's for, such as "Upload a copy of your passport".
    let label: String
    /// The field's accepted types, such as "image/*,.pdf".
    let accept: String
    let allowsMultiple: Bool
    private var respond: (([URL]?) -> Void)?

    init(label: String, accept: String, allowsMultiple: Bool, respond: @escaping ([URL]?) -> Void) {
        self.label = label
        self.accept = accept
        self.allowsMultiple = allowsMultiple
        self.respond = respond
    }

    func finish(_ urls: [URL]?) {
        respond?(urls)
        respond = nil
    }
}

/// Files handed to a site: copies of your documents in a temporary folder, named as in your library.
nonisolated enum UploadFiles {
    static var directory: URL { FileManager.default.temporaryDirectory.appending(path: "Uploads", directoryHint: .isDirectory) }

    /// Writes the data under the name, in a folder of its own so names never collide.
    static func write(_ data: Data, name: String) throws -> URL {
        let folder = directory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    @concurrent
    static func read(_ url: URL) async -> Data? { try? Data(contentsOf: url) }

    static func type(of url: URL) -> String {
        UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }

    /// Copies handed to earlier pages, once they're done with.
    static func clear() {
        try? FileManager.default.removeItem(at: directory)
    }
}
