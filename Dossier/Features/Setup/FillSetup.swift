import Foundation
import Observation

/// What the guide asks of iOS, in one place, so its preview and the tests can answer instead.
struct FillSystem {
    /// Allow Extension for Dossier in Safari. Nil when iOS can't say.
    var isExtensionOn: () async -> Bool?
    /// The last time the extension ran in Safari, and whether it could run on every website then.
    var extensionReport: () -> (lastSeen: Date?, hasAllSites: Bool?)
    /// Opens Dossier's own page in Settings › Apps › Safari › Extensions.
    var openExtensionPage: () async throws -> Void
    /// Dossier's switch in Settings › General › AutoFill & Passwords. Nil when iOS doesn't answer.
    var isAutoFillOn: () async -> Bool?
    /// Apple's alert in the app, which turns that switch on. False when you say no, or iOS doesn't ask.
    var requestAutoFill: () async -> Bool
    /// Opens Settings › General › AutoFill & Passwords.
    var openAutoFillPage: () async throws -> Void
    /// Opens a form to practice on in Safari. False when it couldn't.
    var openPracticeForm: () async -> Bool
    /// Opening Settings or Safari doesn't leave Dossier, so nothing says when you're back. The preview only.
    var staysInDossier = false
}

/// Turning on the two ways Dossier fills: its Safari extension for whole web forms, and AutoFill for one
/// field in any app. iOS lets no app turn on either by itself. So this reads the switches, opens the exact
/// page in Settings, asks with Apple's own alert where there is one, and looks again when you come back.
@Observable
final class FillSetup {
    /// The pages of the guide.
    nonisolated enum Page: String, Identifiable, Sendable {
        case start, safari, otherApps

        var id: String { rawValue }
    }

    private(set) var safari = SafariFillStatus()
    private(set) var otherApps = OtherAppsFillState.unknown
    /// False until iOS has answered once, so nothing reads "Off" before Dossier knows.
    private(set) var isLoaded = false
    /// How often you've come back to the guide from Settings or Safari.
    private(set) var returns = 0
    /// The pages of the guide you've come back to. Each says what is still off only then.
    private(set) var returnedTo: Set<Page> = []
    /// Apple's alert is up.
    private(set) var isAsking = false
    /// Apple's alert didn't turn on AutoFill, so the guide shows the switch in Settings.
    private(set) var needsAutoFillPage = false
    /// Set when a page didn't open: where it is.
    private(set) var problem: String?
    /// The page the guide is open on. Nil while it's closed.
    var openPage: Page?

    /// Whether you closed the offer on the Forms tab. After that the guide opens only from Settings.
    nonisolated static let offerClosedKey = "fillSetupOfferClosed"

    @ObservationIgnored private let system: FillSystem
    @ObservationIgnored private var trip: Trip?
    @ObservationIgnored private var lastAsked: Date?

    /// Where the guide sent you, and when. It counts only once you're back, so the page you leave doesn't
    /// change while Settings opens over it.
    private enum Trip {
        case settings(Date)
        case practice(Date)
        case autoFill

        var page: Page {
            switch self {
            case .settings, .practice: .safari
            case .autoFill: .otherApps
            }
        }
    }

    var isAllOn: Bool { safari.missingSwitch == nil && otherApps.isOn }

    init(system: FillSystem) {
        self.system = system
    }

    /// Opens the guide.
    func open(_ page: Page) {
        returns = 0
        returnedTo = []
        needsAutoFillPage = false
        problem = nil
        openPage = page
    }

    /// Reads every switch again. Called each time Dossier is back in front and unlocked.
    func refresh() async {
        // Dossier is back in front as Apple's alert closes, a moment before iOS turns on AutoFill. The alert's
        // answer counts then, not the switch.
        let isAsking = isAsking
        let isAutoFillOn = await system.isAutoFillOn()
        let isExtensionOn = await system.isExtensionOn()
        let report = system.extensionReport()

        var status = safari
        switch trip {
        case .settings(let date)?: status.openedSettings = date
        case .practice(let date)?: status.openedPractice = date
        case .autoFill?, nil: break
        }
        status.update(isEnabled: isExtensionOn, lastSeen: report.lastSeen, hasAllSites: report.hasAllSites)
        // Only what changed, so nothing redraws each time Dossier opens.
        if status != safari { safari = status }
        // Without an answer, what iOS said last still counts.
        let apps: OtherAppsFillState = isAutoFillOn.map { $0 ? .on : .off } ?? otherApps
        if apps != otherApps, !isAsking { otherApps = apps }
        if let trip {
            returns += 1
            returnedTo.insert(trip.page)
        }
        trip = nil
        if !isLoaded { isLoaded = true }
    }

    // MARK: Safari

    /// Opens Dossier's own page in Settings, where both Safari switches are.
    func openSafariPage() async {
        await leave(for: .settings(.now), "Settings didn’t open. Go to Settings › Apps › Safari › Extensions › Dossier.") {
            try await system.openExtensionPage()
        }
    }

    /// Opens a made-up form in Safari to try the Fill button on.
    func openPracticeForm() async {
        await leave(for: .practice(.now), "The practice form didn’t open. Open any page with a form in Safari.") {
            guard await system.openPracticeForm() else { throw CancellationError() }
        }
    }

    // MARK: Other apps

    /// One tap in Apple's alert turns on AutoFill in every app. When it doesn't, the guide shows Settings.
    func turnOnOtherApps() async {
        problem = nil
        guard FillSetupRules.canAskApple(lastAsked: lastAsked) else {
            needsAutoFillPage = true
            return
        }
        lastAsked = .now
        isAsking = true
        let isOn = await system.requestAutoFill()
        isAsking = false
        if isOn {
            otherApps = .on
        } else {
            needsAutoFillPage = true
        }
    }

    func openAutoFillPage() async {
        await leave(for: .autoFill, "Settings didn’t open. Go to Settings › General › AutoFill & Passwords.") {
            try await system.openAutoFillPage()
        }
    }

    private func leave(for trip: Trip, _ message: String, open: () async throws -> Void) async {
        problem = nil
        self.trip = trip
        do {
            try await open()
            if system.staysInDossier { await refresh() }
        } catch {
            self.trip = nil
            problem = message
        }
    }
}

#if DEBUG
extension FillSetup {
    /// With `-FillSetupPreview` (and `-SampleVault`), the guide opens by itself with everything off, whatever
    /// this iPhone's switches say. It never leaves Dossier: the first trip to a page of Settings changes
    /// nothing, and the second turns on the switch, so one run can show every page.
    static let isPreview = ProcessInfo.processInfo.arguments.contains("-FillSetupPreview")
}

extension FillSystem {
    /// Answers for the preview, always the same.
    static func preview() -> FillSystem {
        final class Switches {
            var safariTrips = 0
            var autoFillTrips = 0
            var lastSeen: Date?
        }
        let switches = Switches()
        return FillSystem(
            isExtensionOn: { switches.safariTrips > 1 },
            extensionReport: { (switches.lastSeen, switches.lastSeen == nil ? nil : true) },
            openExtensionPage: { switches.safariTrips += 1 },
            isAutoFillOn: { switches.autoFillTrips > 1 },
            requestAutoFill: { false },
            openAutoFillPage: { switches.autoFillTrips += 1 },
            openPracticeForm: {
                switches.lastSeen = .now
                return true
            },
            staysInDossier: true
        )
    }
}
#endif
