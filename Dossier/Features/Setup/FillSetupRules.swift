import Foundation

/// Whether Dossier's Safari extension can fill web forms, as far as Dossier can tell.
nonisolated enum SafariFillState: Equatable, Sendable {
    /// iOS didn't say, and the extension hasn't run lately.
    case unknown
    /// Allow Extension is off.
    case off
    /// On. Safari may still ask on each website.
    case on
    /// On, and allowed on every website: the Fill button shows by itself.
    case onEverywhere

    var isOn: Bool { self == .on || self == .onEverywhere }
}

/// Whether Dossier is on in Settings › General › AutoFill & Passwords.
nonisolated enum OtherAppsFillState: Equatable, Sendable {
    case unknown, off, on

    var isOn: Bool { self == .on }
}

/// The two switches on Dossier's page in Settings › Apps › Safari › Extensions, in the order you turn them on.
nonisolated enum SafariSwitch: Int, Equatable, Sendable {
    case allowExtension = 1
    case allWebsites = 2
}

/// What iOS and the extension say about filling in Safari, and what Dossier makes of it. iOS tells an app
/// whether its extension is on, but not on which websites. Only the extension knows that, and it can say so
/// only once Safari has loaded a page with it.
nonisolated struct SafariFillStatus: Equatable, Sendable {
    /// Allow Extension. Nil when neither iOS nor the extension can say.
    private(set) var isEnabled: Bool?
    /// The last time the extension ran in Safari, and whether it could run on every website then.
    private(set) var lastSeen: Date?
    private(set) var hasAllSites: Bool?
    /// When the guide last sent you to Settings, and to the practice form in Safari.
    var openedSettings: Date?
    var openedPractice: Date?

    /// An extension that ran this recently is on, even when iOS can't say.
    static let recently: TimeInterval = 24 * 60 * 60

    mutating func update(isEnabled: Bool?, lastSeen: Date?, hasAllSites: Bool?, now: Date = .now) {
        let ranRecently = lastSeen.map { now.timeIntervalSince($0) < Self.recently } ?? false
        self.isEnabled = isEnabled ?? (ranRecently ? true : nil)
        self.lastSeen = lastSeen
        self.hasAllSites = hasAllSites
    }

    var state: SafariFillState {
        switch isEnabled {
        case nil: .unknown
        case false?: .off
        case true?: isAllowedEverywhere == true ? .onEverywhere : .on
        }
    }

    /// Whether the extension may run on every website. Nil until it has run since your last trip to Settings:
    /// a "no" from before the trip says nothing about the switch now.
    var isAllowedEverywhere: Bool? {
        if hasAllSites == false, let openedSettings, (lastSeen ?? .distantPast) < openedSettings { return nil }
        return hasAllSites
    }

    /// You opened the practice form and the extension never ran on it, so Safari probably didn't let it. Its
    /// date can be up to a minute behind, so the guide asks about this instead of saying it.
    private var missedPractice: Bool {
        guard let openedPractice, openedPractice > (openedSettings ?? .distantPast) else { return false }
        return (lastSeen ?? .distantPast) < openedPractice
    }

    /// The first switch left to turn on. Allow Extension too when Dossier can't tell, since it comes first.
    var missingSwitch: SafariSwitch? {
        switch state {
        case .unknown, .off: .allowExtension
        case .on: isAllowedEverywhere == false || missedPractice ? .allWebsites : nil
        case .onEverywhere: nil
        }
    }

    /// One plain line for when you come back to the guide: the switch that is still off, or what happens now.
    var line: String {
        switch (state, missingSwitch) {
        case (.unknown, _): "Dossier can’t tell if it’s on. Open Safari to see."
        case (.off, _): "Allow Extension is still off."
        case (_, .allWebsites?) where missedPractice: "No Fill button on the practice form? Set All Websites to Allow."
        case (_, .allWebsites?): "All Websites isn’t set to Allow yet."
        default: "Dossier will show a Fill button on pages with a form."
        }
    }
}

/// When Dossier brings up filling by itself, and when it leaves you alone.
nonisolated enum FillSetupRules {
    /// What the Forms tab says about filling outside Dossier.
    enum FormsStatus: Equatable, Sendable {
        /// iOS hasn't answered yet.
        case loading
        case offerSafari
        case offerOtherApps
        /// Dossier fills forms in Safari.
        case ready
        /// Off, and you closed the offer.
        case closed

        /// The line at the end of the tab.
        var hint: String? {
            switch self {
            case .loading, .offerSafari: nil
            case .offerOtherApps, .ready: "In Safari you don’t need this page. Open a form there and tap Dossier’s Fill button."
            case .closed: "Dossier can fill forms in Safari too. Turn it on in the Settings tab, under AutoFill."
            }
        }
    }

    /// An offer you close doesn't come back. Settings still opens the guide.
    static func formsStatus(isLoaded: Bool, isOfferClosed: Bool, safari: SafariFillState, otherApps: OtherAppsFillState) -> FormsStatus {
        guard isLoaded else { return .loading }
        if !isOfferClosed {
            if !safari.isOn { return .offerSafari }
            if !otherApps.isOn { return .offerOtherApps }
        }
        return safari.isOn ? .ready : .closed
    }

    /// Whether to open the guide by itself, which happens at most once.
    enum Offer: Equatable, Sendable {
        /// Not now: no document has been read, or you're in the middle of something.
        case wait
        /// Never: it was offered before, or Safari is on already.
        case skip
        case open
    }

    static func offer(wasOffered: Bool, hasReadDocuments: Bool, isBusy: Bool, safari: SafariFillState) -> Offer {
        if wasOffered { return .skip }
        guard hasReadDocuments, !isBusy else { return .wait }
        return safari.isOn ? .skip : .open
    }

    /// iOS ignores a second request for its AutoFill alert within 10 seconds of the first.
    static func canAskApple(lastAsked: Date?, now: Date = .now) -> Bool {
        guard let lastAsked else { return true }
        return now.timeIntervalSince(lastAsked) >= 10
    }
}
