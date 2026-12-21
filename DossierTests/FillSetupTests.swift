import Foundation
import Testing
@testable import Dossier

/// What the guide says about filling in Safari, from what iOS and the extension report.
struct SafariFillStatusTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// A status read at `now`. The times are seconds before it.
    private func status(isEnabled: Bool?, seen: TimeInterval? = nil, allSites: Bool? = nil,
                        settings: TimeInterval? = nil, practice: TimeInterval? = nil) -> SafariFillStatus {
        var status = SafariFillStatus()
        status.openedSettings = settings.map { now.addingTimeInterval(-$0) }
        status.openedPractice = practice.map { now.addingTimeInterval(-$0) }
        status.update(isEnabled: isEnabled, lastSeen: seen.map { now.addingTimeInterval(-$0) }, hasAllSites: allSites, now: now)
        return status
    }

    @Test func nothingIsKnownAtFirst() {
        #expect(SafariFillStatus().state == .unknown)
        #expect(!SafariFillStatus().state.isOn)
    }

    @Test func isOffWhileAllowExtensionIsOff() {
        let status = status(isEnabled: false, seen: 60, allSites: true)
        #expect(status.state == .off)
        #expect(status.missingSwitch == .allowExtension)
        #expect(status.line == "Allow Extension is still off.")
    }

    @Test func isOnUntilTheExtensionSaysItRunsEverywhere() {
        let new = status(isEnabled: true)
        #expect(new.state == .on)
        #expect(new.missingSwitch == nil)
        #expect(new.line == "Dossier will show a Fill button on pages with a form.")
        #expect(status(isEnabled: true, seen: 60, allSites: true).state == .onEverywhere)
    }

    @Test func namesAllWebsitesWhenItIsNotSetToAllow() {
        let status = status(isEnabled: true, seen: 60, allSites: false)
        #expect(status.state == .on)
        #expect(status.missingSwitch == .allWebsites)
        #expect(status.line == "All Websites isn’t set to Allow yet.")
    }

    /// The extension last ran before you went to Settings, so its "no" is old. Its "yes" still counts.
    @Test func anAnswerFromBeforeSettingsIsOldOnlyWhenItIsNo() {
        let before = status(isEnabled: true, seen: 60, allSites: false, settings: 30)
        #expect(before.isAllowedEverywhere == nil)
        #expect(before.missingSwitch == nil)
        let after = status(isEnabled: true, seen: 10, allSites: false, settings: 30)
        #expect(after.missingSwitch == .allWebsites)
        #expect(status(isEnabled: true, seen: 60, allSites: true, settings: 30).state == .onEverywhere)
    }

    /// Safari showed the practice form and the extension never ran on it.
    @Test func pointsAtAllWebsitesAfterAPracticeFormWithNoFillButton() {
        let missed = status(isEnabled: true, seen: 300, allSites: nil, settings: 60, practice: 20)
        #expect(missed.missingSwitch == .allWebsites)
        #expect(missed.line == "No Fill button on the practice form? Set All Websites to Allow.")
        // It ran there: all is well.
        let ran = status(isEnabled: true, seen: 15, allSites: true, settings: 60, practice: 20)
        #expect(ran.state == .onEverywhere)
        #expect(ran.missingSwitch == nil)
        // Back in Settings since: the practice form says nothing about the switch now.
        #expect(status(isEnabled: true, seen: 300, allSites: nil, settings: 10, practice: 20).missingSwitch == nil)
    }

    @Test func countsAsOnWhenTheExtensionRanTodayEvenIfIOSCannotSay() {
        #expect(status(isEnabled: nil, seen: 60, allSites: true).state == .onEverywhere)
        #expect(status(isEnabled: nil, seen: 60).state == .on)
        let old = status(isEnabled: nil, seen: 3 * 24 * 60 * 60, allSites: true)
        #expect(old.state == .unknown)
        #expect(old.missingSwitch == .allowExtension)
        #expect(old.line == "Dossier can’t tell if it’s on. Open Safari to see.")
    }
}

/// When Dossier brings up filling by itself.
struct FillSetupRulesTests {
    @Test func formsOffersWhatIsOffUntilYouDismissIt() {
        func status(_ safari: SafariFillState, _ otherApps: OtherAppsFillState, dismissed: Bool = false) -> FillSetupRules.FormsStatus {
            FillSetupRules.formsStatus(isLoaded: true, isDismissed: dismissed, safari: safari, otherApps: otherApps)
        }
        #expect(status(.off, .off) == .offerSafari)
        #expect(status(.unknown, .on) == .offerSafari)
        #expect(status(.on, .off) == .offerOtherApps)
        #expect(status(.onEverywhere, .on) == .ready)
        #expect(status(.off, .off, dismissed: true) == .hidden)
        #expect(status(.on, .off, dismissed: true) == .ready)
    }

    @Test func formsShowsNothingBeforeDossierKnows() {
        #expect(FillSetupRules.formsStatus(isLoaded: false, isDismissed: false, safari: .unknown, otherApps: .unknown) == .hidden)
    }

    @Test func opensTheGuideOnceAfterTheFirstDocuments() {
        func offer(offered: Bool = false, read: Bool = true, busy: Bool = false, _ safari: SafariFillState = .off) -> FillSetupRules.Offer {
            FillSetupRules.offer(wasOffered: offered, hasReadDocuments: read, isBusy: busy, safari: safari)
        }
        #expect(offer() == .open)
        #expect(offer(offered: true) == .skip)
        #expect(offer(read: false) == .wait)
        #expect(offer(busy: true) == .wait)
        #expect(offer(.on) == .skip)
    }

    @Test func waitsTenSecondsBeforeAskingAppleAgain() {
        let now = Date.now
        #expect(FillSetupRules.canAskApple(lastAsked: nil, now: now))
        #expect(!FillSetupRules.canAskApple(lastAsked: now.addingTimeInterval(-9), now: now))
        #expect(FillSetupRules.canAskApple(lastAsked: now.addingTimeInterval(-10), now: now))
    }
}

/// The drawings' timing.
struct GuideLoopTests {
    /// A date with a fraction, as real ones have: this is where rounding could show the wrong step.
    private let start = Date(timeIntervalSinceReferenceDate: 819_504_321.123_456)

    @Test func theSafariLoopTakesAboutSixSeconds() {
        #expect(abs(SafariStep.bothSwitches.duration - 6.3) < 0.5)
        #expect(GuideLoop(FormStep.allCases).duration < 7)
        #expect(GuideLoop(InsertStep.allCases).duration < 8)
    }

    @Test func eachUpdateShowsTheNextStep() {
        let loop = SafariStep.bothSwitches
        let dates = loop.changes(startedAt: start, from: start).prefix(loop.steps.count * 200)
        for (count, date) in dates.enumerated() {
            let moment = loop.moment(after: date.timeIntervalSince(start))
            #expect(moment.count == count)
            #expect(moment.step == loop.steps[count % loop.steps.count])
            #expect(moment.round == count / loop.steps.count)
        }
    }

    /// SwiftUI asks for the updates from any moment, and shows the last one at or before it first.
    @Test func updatesStartWithTheStepThatIsShowing() throws {
        let loop = SafariStep.bothSwitches
        let date = start.addingTimeInterval(loop.duration * 3 + 1)
        let first = try #require(loop.changes(startedAt: start, from: date).first { _ in true })
        #expect(first <= date)
        #expect(loop.moment(after: first.timeIntervalSince(start)).step == .reachExtension)
        #expect(loop.moment(after: date.timeIntervalSince(start)) == loop.moment(after: first.timeIntervalSince(start)))
    }

    @Test func aPausedOrStillDrawingNeverUpdates() {
        #expect(Array(SafariStep.bothSwitches.changes(startedAt: start, from: start, isPaused: true)).count == 1)
        #expect(Array(SafariStep.done.changes(startedAt: start, from: start.addingTimeInterval(500))) == [start])
        #expect(SafariStep.done.moment(after: 500).round == 0)
    }

    @Test func theCaptionsGoInOrder() {
        #expect(SafariStep.bothSwitches.steps.map(\.caption.rawValue).isSorted)
        #expect(InsertStep.allCases.map(\.caption).isSorted)
        #expect(Set(InsertStep.allCases.map(\.caption)) == [1, 2, 3])
        #expect(SafariStep.allWebsites.steps.first == .extensionOn)
        #expect(SafariStep.allWebsites.steps.dropFirst().allSatisfy { $0.caption == .allWebsites })
    }

    /// With Reduce Motion each still stays long enough to read, and none has a finger on its way.
    @Test func reduceMotionShowsTheEndOfEachStep() {
        let stills = SafariStep.bothSwitches.stills
        #expect(stills.steps == [.extensionOn, .choices, .allowed])
        #expect(stills.duration == 7.5)
        #expect(SafariStep.allWebsites.stills.steps == [.extensionOn, .choices, .allowed])
        #expect(GuideLoop(InsertStep.allCases).stills.steps == [.menu, .apps, .values, .inserted])
        #expect(!GuideLoop(FormStep.allCases).stills.steps.isEmpty)
        #expect(!GuideLoop(AutoFillStep.allCases).stills.steps.isEmpty)
    }

    /// A clock set back, or an update before the start, still shows the first step.
    @Test func aDateBeforeTheStartShowsTheFirstStep() {
        #expect(SafariStep.bothSwitches.moment(after: -3).step == .page)
    }
}

private extension Array where Element: Comparable {
    var isSorted: Bool { zip(self, dropFirst()).allSatisfy(<=) }
}
