import Foundation

/// One picture of a looping drawing.
nonisolated protocol GuideStep: Equatable, Sendable {
    /// Seconds before the next picture.
    var duration: TimeInterval { get }
    /// With Reduce Motion the drawing shows only these, as still pictures one after another: where to tap,
    /// and what it looks like after.
    var isStill: Bool { get }
}

/// A numbered caption below a drawing.
nonisolated enum CaptionProgress: Equatable, Sendable {
    /// Its turn comes later.
    case waiting
    /// The drawing is showing it.
    case now
    case done
}

/// Steps that play in order, again and again. The drawing and the captions below it both read the step that
/// is showing, so they can't drift apart.
nonisolated struct GuideLoop<Step: GuideStep>: Equatable, Sendable {
    let steps: [Step]
    /// Seconds for one round.
    let duration: TimeInterval
    /// When each step starts in a round.
    private let starts: [TimeInterval]

    /// `steps` can't be empty. `seconds` gives every step the same time instead of its own.
    init(_ steps: [Step], each seconds: TimeInterval? = nil) {
        self.steps = steps
        var starts: [TimeInterval] = []
        var end: TimeInterval = 0
        for step in steps {
            starts.append(end)
            end += seconds ?? step.duration
        }
        self.starts = starts
        duration = end
    }

    /// The still pictures alone, with time to look at each.
    var stills: GuideLoop { GuideLoop(steps.filter(\.isStill), each: 2.5) }

    /// Where the loop is: the step, how often it has started again, and how many steps it has shown.
    struct Moment: Equatable, Sendable {
        let step: Step
        let round: Int
        let count: Int
    }

    func moment(after elapsed: TimeInterval) -> Moment {
        // A loop of one picture never starts again.
        guard steps.count > 1 else { return Moment(step: steps[0], round: 0, count: 0) }
        // Dates round, so an update can come a hair before its step.
        let time = max(0, elapsed) + 0.001
        let round = Int(time / duration)
        let index = starts.lastIndex { $0 <= time - Double(round) * duration } ?? 0
        return Moment(step: steps[index], round: round, count: round * steps.count + index)
    }

    /// When the picture changes, from the step that shows at `date` on.
    func changes(startedAt start: Date, from date: Date, isPaused: Bool = false) -> Changes {
        Changes(loop: self, start: start, count: moment(after: date.timeIntervalSince(start)).count, isPaused: isPaused)
    }

    struct Changes: Sequence, IteratorProtocol, Sendable {
        fileprivate let loop: GuideLoop
        fileprivate let start: Date
        fileprivate var count: Int
        fileprivate let isPaused: Bool
        private var isFirst = true

        fileprivate init(loop: GuideLoop, start: Date, count: Int, isPaused: Bool) {
            self.loop = loop
            self.start = start
            self.count = count
            self.isPaused = isPaused
        }

        mutating func next() -> Date? {
            // Paused, or only one picture: nothing changes after the first.
            guard isFirst || (!isPaused && loop.steps.count > 1) else { return nil }
            let (round, index) = count.quotientAndRemainder(dividingBy: loop.steps.count)
            isFirst = false
            count += 1
            return start.addingTimeInterval(Double(round) * loop.duration + loop.starts[index])
        }
    }
}

// MARK: The drawings, step by step

/// A web form that fills itself: a tap on Dossier's Fill button, Face ID, then one field after another.
nonisolated enum FormStep: CaseIterable, GuideStep {
    case empty, reachFill, pressFill, faceID, filled

    var duration: TimeInterval {
        switch self {
        case .empty: 1
        case .reachFill: 0.6
        case .pressFill: 0.2
        case .faceID: 0.9
        case .filled: 3
        }
    }

    var isStill: Bool { [.pressFill, .faceID, .filled].contains(self) }
}

/// Dossier's page in Settings › Apps › Safari › Extensions: Allow Extension, then All Websites.
nonisolated enum SafariStep: Int, CaseIterable, GuideStep {
    case page, reachExtension, pressExtension, extensionOn
    case reachWebsites, pressWebsites, choices, reachAllow, pressAllow, allowed

    var duration: TimeInterval {
        switch self {
        case .page: 0.9
        case .reachExtension: 0.6
        case .extensionOn: 0.9
        case .reachWebsites, .reachAllow: 0.55
        case .choices: 0.7
        case .pressExtension, .pressWebsites, .pressAllow: 0.2
        case .allowed: 1.6
        }
    }

    var isStill: Bool { [.extensionOn, .pressAllow, .allowed].contains(self) }

    var isExtensionOn: Bool { rawValue >= Self.extensionOn.rawValue }

    func progress(of item: SafariSwitch) -> CaptionProgress {
        switch item {
        case .allowExtension: isExtensionOn ? .done : .now
        case .allWebsites: self == .allowed ? .done : rawValue > Self.extensionOn.rawValue ? .now : .waiting
        }
    }

    static let bothSwitches = GuideLoop(allCases)
    /// Allow Extension is on already: only what is left to do.
    static let allWebsites = GuideLoop(allCases.filter(\.isExtensionOn))
    /// Nothing left to do.
    static let done = GuideLoop([allowed])
}

/// Settings › General › AutoFill & Passwords: the switch beside Dossier.
nonisolated enum AutoFillStep: CaseIterable, GuideStep {
    case page, reachDossier, pressDossier, on

    var duration: TimeInterval {
        switch self {
        case .page: 1
        case .reachDossier: 0.7
        case .pressDossier: 0.2
        case .on: 1.9
        }
    }

    var isStill: Bool { [.pressDossier, .on].contains(self) }
}

/// Filling one field in any app: touch and hold it, AutoFill, Dossier, then the value.
nonisolated enum InsertStep: Int, CaseIterable, GuideStep {
    case field, reachField, holdField, menu
    case reachAutoFill, pressAutoFill, apps, reachDossier, pressDossier
    case values, pressValue, inserted

    var duration: TimeInterval {
        switch self {
        case .field: 0.8
        case .reachField: 0.5
        case .holdField: 0.9
        case .menu, .apps: 0.55
        case .reachAutoFill, .reachDossier: 0.45
        case .pressAutoFill, .pressDossier, .pressValue: 0.2
        case .values: 1
        case .inserted: 1.8
        }
    }

    var isStill: Bool { [.holdField, .pressAutoFill, .pressDossier, .pressValue, .inserted].contains(self) }

    /// The captions: 1 touch and hold the field, 2 AutoFill, then Dossier, 3 pick the value.
    func progress(of caption: Int) -> CaptionProgress {
        let current = switch self {
        case .field, .reachField, .holdField, .menu: 1
        case .reachAutoFill, .pressAutoFill, .apps, .reachDossier, .pressDossier: 2
        case .values, .pressValue: 3
        case .inserted: 4
        }
        return caption < current ? .done : caption == current ? .now : .waiting
    }
}
