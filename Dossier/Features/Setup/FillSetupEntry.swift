import SwiftData
import SwiftUI
import UIKit

// Where filling shows outside the guide: the tabs' host that opens the guide, the top of the Forms tab, and the
// rows in Settings.

extension View {
    /// Keeps track of what is on while Dossier is open, and shows the guide over the tabs.
    func fillSetupHost() -> some View { modifier(FillSetupHost()) }
}

private struct FillSetupHost: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @Environment(AppLock.self) private var lock
    @Environment(ImportCoordinator.self) private var importer
    @State private var setup = FillSetup(system: .current)
    /// The guide opens by itself once, ever.
    @AppStorage("fillSetupOffered") private var wasOffered = false

    /// In front and unlocked, so you see a switch change after Face ID, not behind it.
    private var isInUse: Bool { scenePhase == .active && !lock.isLocked }

    func body(content: Content) -> some View {
        content
            .sheet(item: $setup.openPage) { FillSetupView(opening: $0) }
            .environment(setup)
            #if DEBUG
            .onAppear { if FillSetup.isPreview { startPreview() } }
            #endif
            .task(id: isInUse) { await refresh() }
            .task(id: [isInUse, setup.isLoaded, importer.isRunning]) { await offerGuide() }
    }

    /// Reads the switches each time you come back, from Settings too.
    private func refresh() async {
        guard isInUse else { return }
        await setup.refresh()
        // The guide is waiting for a switch, and iOS can be a moment behind it. So look once more.
        guard setup.openPage != nil, !setup.isAllOn, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
        await setup.refresh()
    }

    #if DEBUG
    /// Every preview starts the same way: the guide is open, and the Forms tab has its offer again.
    private func startPreview() {
        UserDefaults.standard.removeObject(forKey: FillSetup.offerClosedKey)
        setup.open(.start)
    }
    #endif

    /// Opens the guide once, after the first documents are read and while nothing else is open.
    private func offerGuide() async {
        guard isInUse, setup.isLoaded, !importer.isRunning else { return }
        guard !wasOffered else { return }
        #if DEBUG
        // UI tests tap through the tabs: a sheet would be in the way.
        if SampleVault.isRequested { return }
        #endif
        // A moment to look at what was just read.
        guard (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
        let offer = FillSetupRules.offer(wasOffered: wasOffered, hasReadDocuments: hasReadDocuments, isBusy: isShowingSomething, safari: setup.safari.state)
        if offer != .wait { wasOffered = true }
        if offer == .open { setup.open(.start) }
    }

    private var hasReadDocuments: Bool {
        let ready = DocumentState.ready.rawValue
        let read = FetchDescriptor<SourceDocument>(predicate: #Predicate<SourceDocument> { $0.stateRaw == ready })
        return ((try? modelContext.fetchCount(read)) ?? 0) > 0
    }

    /// A sheet or the scanner is open.
    private var isShowingSomething: Bool {
        UIApplication.shared.connectedScenes.contains { scene in
            (scene as? UIWindowScene)?.windows.contains { $0.rootViewController?.presentedViewController != nil } ?? false
        }
    }
}

private extension FillSystem {
    static var current: FillSystem {
        #if DEBUG
        if FillSetup.isPreview { return .preview() }
        #endif
        return .live()
    }
}

// MARK: The Forms tab

/// The top of the Forms tab: an offer while something is off, or a row that says where Dossier is on.
struct FillSetupStatus: View {
    @Environment(FillSetup.self) private var setup
    let status: FillSetupRules.FormsStatus
    let closeOffer: () -> Void

    var body: some View {
        switch status {
        case .loading, .closed:
            EmptyView()
        case .offerSafari:
            Section {
                offer(symbol: "safari", title: "Let Dossier fill forms in Safari", text: "Turn it on once. After that, one tap fills a web form.", opens: .safari)
            }
        case .offerOtherApps:
            Section {
                offer(symbol: "character.cursor.ibeam", title: "Let Dossier fill fields in other apps", text: "Turn it on once. After that, touch and hold any field to fill it.", opens: .otherApps)
            }
        case .ready:
            Section {
                Button { setup.open(.start) } label: {
                    TileRow(symbol: "safari", badge: .verified, title: "Dossier fills forms for you", subtitle: setup.otherApps.isOn ? "On in Safari and other apps" : "On in Safari")
                }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("fill setup status")
            }
        }
    }

    private func offer(symbol: String, title: String, text: String, opens page: FillSetup.Page) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                BadgedTile(symbol: symbol, badge: nil, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(text).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: closeOffer) {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Not now")
                .accessibilityIdentifier("close fill setup offer")
            }
            Button { setup.open(page) } label: {
                Text("Show Me How").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(Color.dsTintFill)
            .accessibilityIdentifier("open fill setup")
        }
        .padding(.vertical, 6)
    }
}

// MARK: Settings

/// A row for a place Dossier can fill, with "On" or "Off" at its end.
struct FillStateRow: View {
    let symbol: String
    let title: String
    let subtitle: String
    /// Nil while Dossier can't tell.
    let isOn: Bool?

    var body: some View {
        // Not LabeledContent: with a two-line label it puts the value on a line of its own.
        HStack {
            TileRow(symbol: symbol, badge: nil, title: title, subtitle: subtitle)
            Spacer(minLength: 8)
            if let isOn { Text(isOn ? "On" : "Off").foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}

extension SafariFillState {
    /// For a row in Settings: nil while Dossier can't tell.
    var onOrOff: Bool? { self == .unknown ? nil : isOn }
}

extension OtherAppsFillState {
    var onOrOff: Bool? { self == .unknown ? nil : isOn }
}
