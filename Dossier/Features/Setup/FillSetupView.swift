import Accessibility
import SwiftUI

/// The guide that turns on filling: what it does, a page for Safari and a page for other apps. Each page shows
/// what to tap as a drawing that moves, opens that exact place, and says what is still off when you come back.
struct FillSetupView: View {
    @Environment(FillSetup.self) private var setup
    @Environment(\.dismiss) private var dismiss
    @State private var path: [FillSetup.Page]

    init(opening page: FillSetup.Page) {
        _path = State(initialValue: page == .start ? [] : [page])
    }

    var body: some View {
        NavigationStack(path: $path) {
            FillStartPage(open: { path.append($0) }, close: { dismiss() })
                .navigationDestination(for: FillSetup.Page.self) { page in
                    destination(page)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Close", systemImage: "xmark") { dismiss() }
                            }
                        }
                }
        }
        .task { await setup.refresh() }
        .onChange(of: setup.returns) { AccessibilityNotification.Announcement(announcement).post() }
    }

    @ViewBuilder private func destination(_ page: FillSetup.Page) -> some View {
        switch page {
        case .start: EmptyView()
        case .safari: SafariGuidePage(next: next)
        case .otherApps: OtherAppsGuidePage(next: next)
        }
    }

    /// From one page to the other while it's off, then back to the start, which says that all is ready.
    private func next(_ page: FillSetup.Page?) {
        if let page { path.append(page) } else { path = [] }
    }

    /// What VoiceOver says when you come back.
    private var announcement: String {
        path.last == .otherApps ? (setup.otherApps.isOn ? "Dossier is on in other apps." : OtherAppsGuidePage.stillOff) : setup.safari.line
    }
}

// MARK: Start

/// What filling does, and the two places to turn it on. With both on, it's the end of the guide.
private struct FillStartPage: View {
    @Environment(FillSetup.self) private var setup
    let open: (FillSetup.Page) -> Void
    let close: () -> Void

    var body: some View {
        GuidePage(hasButtons: setup.isAllOn, hasBar: !setup.isAllOn) {
            GuideTitle(
                title: setup.isAllOn ? "Ready to fill" : "Fill forms in one tap",
                text: setup.isAllOn
                    ? "In Safari, tap Dossier’s Fill button on any form. In other apps, touch and hold a field, then tap AutoFill and Dossier."
                    : "Dossier types in what it knows from your documents, so you don’t have to."
            )
            drawing
            places
            Text("Dossier types values in only after Face ID, and it never presses Submit.")
                .guideFootnote()
        } buttons: {
            GuideButton(title: "Done", action: close)
        }
        .animation(.smooth(duration: 0.4), value: setup.isAllOn)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !setup.isAllOn {
                ToolbarItem(placement: .cancellationAction) { Button("Not Now", action: close) }
            }
        }
    }

    private var drawing: some View {
        GuidePlayer(
            loop: GuideLoop(setup.isAllOn ? [.filled] : FormStep.allCases),
            size: FormDrawing.size, label: FormDrawing.label
        ) { step in
            FormDrawing(step: step)
                .overlay { if setup.isAllOn { GuideCheck() } }
        } captions: { _ in
            EmptyView()
        }
    }

    private var places: some View {
        VStack(spacing: 12) {
            FillPlaceRow(symbol: "safari", title: "Safari", subtitle: "Whole web forms", offer: safariOffer) {
                open(.safari)
            }
            .accessibilityIdentifier("fill setup safari")
            FillPlaceRow(symbol: "character.cursor.ibeam", title: "Other apps", subtitle: "One field in any app", offer: setup.otherApps.isOn ? nil : "Turn On") {
                openOtherApps()
            }
            .disabled(setup.isAsking)
            .accessibilityIdentifier("fill setup other apps")
        }
    }

    /// "Finish" while the extension is on but one of its two switches is left.
    private var safariOffer: String? {
        if setup.safari.missingSwitch == nil { return nil }
        return setup.safari.state.isOn ? "Finish" : "Turn On"
    }

    /// Apple's alert comes up right here, so one tap can be enough. The page after it shows how to use AutoFill,
    /// or where its switch is.
    private func openOtherApps() {
        Task {
            if !setup.otherApps.isOn { await setup.turnOnOtherApps() }
            open(.otherApps)
        }
    }
}

/// A place Dossier can fill, and whether it's on. The whole row is the button.
private struct FillPlaceRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let symbol: String
    let title: String
    let subtitle: String
    /// What a tap offers. Nil once it's on.
    let offer: String?
    let action: () -> Void

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        Button(action: action) {
            layout {
                TileRow(symbol: symbol, badge: nil, title: title, subtitle: subtitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                state
            }
            .padding(14)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var state: some View {
        if let offer {
            Text(offer)
                .fontWeight(.semibold)
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.dsTintFill, in: Capsule())
        } else {
            Label("On", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Color.dsTint)
                .fontWeight(.medium)
        }
    }
}

// MARK: Safari

/// The two switches for Safari, as a drawing of the page that Open Settings opens. When you come back it's a
/// check, or the drawing goes on and one line says which switch is still off.
private struct SafariGuidePage: View {
    @Environment(FillSetup.self) private var setup
    let next: (FillSetup.Page?) -> Void

    private var status: SafariFillStatus { setup.safari }
    private var isDone: Bool { status.missingSwitch == nil }

    /// Only what is left to turn on.
    private var loop: GuideLoop<SafariStep> {
        switch status.missingSwitch {
        case .allowExtension: SafariStep.bothSwitches
        case .allWebsites: SafariStep.allWebsites
        case nil: SafariStep.done
        }
    }

    var body: some View {
        GuidePage {
            GuideTitle(title: title, text: text)
            GuidePlayer(loop: loop, size: SafariSettingsDrawing.size, label: SafariSettingsDrawing.label) { step in
                SafariSettingsDrawing(step: step)
                    .overlay { if isDone { GuideCheck() } }
            } captions: { step in
                VStack(spacing: 12) {
                    GuideCaption(number: 1, text: "Turn on Allow Extension", progress: step.progress(of: .allowExtension))
                    GuideCaption(number: 2, text: "Tap All Websites, then Allow", progress: step.progress(of: .allWebsites))
                }
            }
            footer
        } buttons: {
            buttons
        }
        .animation(.smooth(duration: 0.4), value: status)
        .sensoryFeedback(.success, trigger: isDone) { _, isDone in isDone }
        .navigationTitle("Safari")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var title: String {
        switch status.missingSwitch {
        case .allowExtension: "Two switches in Settings"
        case .allWebsites: "One switch left"
        case nil: "Dossier is on in Safari"
        }
    }

    private var text: String {
        switch status.missingSwitch {
        case .allowExtension: "Open Settings takes you straight to this page. Turn on both, then come back."
        case .allWebsites: "With it, the Fill button shows on every form by itself."
        case nil: status.line
        }
    }

    @ViewBuilder private var footer: some View {
        if let problem = setup.problem {
            GuideNote(text: problem)
        } else if status.missingSwitch == .allWebsites || (!status.state.isOn && setup.returnedTo.contains(.safari)) {
            GuideNote(text: status.line)
        }
        if isDone {
            Text("Try It opens a practice form. Dossier makes it on this iPhone, and nothing you fill in there is sent anywhere.")
                .guideFootnote()
        } else {
            Text("If Settings says Other Websites instead of All Websites, tap that.")
                .guideFootnote()
        }
    }

    @ViewBuilder private var buttons: some View {
        switch status.state {
        case .on where isDone:
            GuideButton(title: "Try It in Safari", action: tryIt)
            nextButton(isMain: false)
        case .onEverywhere:
            nextButton(isMain: true)
            GuideButton(title: "Try It in Safari", isMain: false, action: tryIt)
        case .unknown where setup.returnedTo.contains(.safari):
            openSettings
            GuideButton(title: "Try It in Safari", isMain: false, action: tryIt)
        default:
            openSettings
        }
    }

    private var openSettings: some View {
        GuideButton(title: "Open Settings") { Task { await setup.openSafariPage() } }
    }

    private func nextButton(isMain: Bool) -> some View {
        let page: FillSetup.Page? = setup.otherApps.isOn ? nil : .otherApps
        return GuideButton(title: page == nil ? "Continue" : "Next: Other Apps", isMain: isMain) { next(page) }
    }

    private func tryIt() {
        Task { await setup.openPracticeForm() }
    }
}

// MARK: Other apps

/// AutoFill in other apps: Apple's alert turns it on in one tap. After a no, the switch in Settings. Once it's
/// on, how to use it.
private struct OtherAppsGuidePage: View {
    @Environment(FillSetup.self) private var setup
    let next: (FillSetup.Page?) -> Void

    static let stillOff = "Dossier is still off in AutoFill & Passwords."

    private var isOn: Bool { setup.otherApps.isOn }
    private var showsSettings: Bool { !isOn && setup.needsAutoFillPage }

    var body: some View {
        GuidePage {
            GuideTitle(title: title, text: text)
            if showsSettings { settings } else { howTo }
            if let problem = setup.problem {
                GuideNote(text: problem)
            } else if showsSettings && setup.returnedTo.contains(.otherApps) {
                GuideNote(text: Self.stillOff)
            }
            if showsSettings {
                Text("If Dossier isn’t in the list, turn on AutoFill Passwords and Passkeys first.")
                    .guideFootnote()
            }
        } buttons: {
            if isOn {
                let page: FillSetup.Page? = setup.safari.missingSwitch == nil ? nil : .safari
                GuideButton(title: page == nil ? "Continue" : "Next: Safari") { next(page) }
            } else if showsSettings {
                GuideButton(title: "Open Settings") { Task { await setup.openAutoFillPage() } }
            } else {
                GuideButton(title: "Turn On") { Task { await setup.turnOnOtherApps() } }
                    .disabled(setup.isAsking)
            }
        }
        .animation(.smooth(duration: 0.4), value: [isOn, showsSettings])
        .sensoryFeedback(.success, trigger: isOn) { _, isOn in isOn }
        .navigationTitle("Other apps")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var title: String {
        if isOn { return "Dossier is on in other apps" }
        return showsSettings ? "One switch in Settings" : "Fill a field in any app"
    }

    private var text: String {
        if isOn { return "This is how you use it." }
        return showsSettings
            ? "Open Settings takes you straight to this page. Turn on Dossier, then come back."
            : "Turn On asks you once. After that, this works wherever you can type."
    }

    private var settings: some View {
        GuidePlayer(loop: GuideLoop(AutoFillStep.allCases), size: AutoFillSettingsDrawing.size, label: AutoFillSettingsDrawing.label) { step in
            AutoFillSettingsDrawing(step: step)
        } captions: { step in
            GuideCaption(number: 1, text: "Turn on Dossier under “AutoFill from:”", progress: step == .on ? .done : .now)
        }
    }

    private var howTo: some View {
        GuidePlayer(loop: GuideLoop(InsertStep.allCases), size: InsertDrawing.size, label: InsertDrawing.label) { step in
            InsertDrawing(step: step)
        } captions: { step in
            VStack(spacing: 12) {
                GuideCaption(number: 1, text: "Touch and hold a field", progress: step.progress(of: 1))
                GuideCaption(number: 2, text: "Tap AutoFill, then Dossier", progress: step.progress(of: 2))
                GuideCaption(number: 3, text: "Pick the value", progress: step.progress(of: 3))
            }
        }
    }
}

// MARK: Parts of a page

/// A page of the guide: its content scrolls, and its buttons stay at the bottom. At the accessibility text sizes
/// the buttons come after the content instead, so they don't cover half the screen.
private struct GuidePage<Content: View, Buttons: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var hasButtons = true
    /// Without a title and a button at the top, the page keeps its own distance from the edge of the sheet.
    var hasBar = true
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                content
                if hasButtons, typeSize.isAccessibilitySize { buttonStack }
            }
            .frame(maxWidth: 480)
            .padding(.horizontal, 20)
            .padding(.top, hasBar ? 0 : 20)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            if hasButtons, !typeSize.isAccessibilitySize {
                buttonStack
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
        }
    }

    private var buttonStack: some View {
        VStack(spacing: 8) { buttons }
            .frame(maxWidth: 480)
    }
}

private struct GuideTitle: View {
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .contentTransition(.opacity)
        // The whole text at any size, instead of an ellipsis.
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// What is still off, or what went wrong.
private struct GuideNote: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.circle")
            .foregroundStyle(Color.dsWarning)
            .frame(maxWidth: .infinity, alignment: .leading)
            .transition(.opacity)
    }
}

private struct GuideButton: View {
    let title: String
    var isMain = true
    let action: () -> Void

    var body: some View {
        if isMain {
            Button(action: action) {
                Text(title).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(Color.dsTintFill)
        } else {
            Button(title, action: action)
                .font(.headline)
                .padding(.vertical, 8)
        }
    }
}

private extension Text {
    func guideFootnote() -> some View {
        font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
    }
}
