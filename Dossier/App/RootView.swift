import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppLock.self) private var lock
    /// Set once you've added your first documents. Only "Delete all extracted data" returns to onboarding.
    @AppStorage("hasOnboarded") private var hasOnboarded = false
    /// One document at most: this screen only needs to know whether there is any.
    @Query(RootView.anyDocument) private var documents: [SourceDocument]
    @State private var incoming = IncomingFiles()

    static var anyDocument: FetchDescriptor<SourceDocument> {
        var descriptor = FetchDescriptor<SourceDocument>()
        descriptor.fetchLimit = 1
        return descriptor
    }

    /// There's something to protect once you've added documents.
    private var isSetUp: Bool { hasOnboarded || !documents.isEmpty || FolderAccess.hasLegacyFolders }

    var body: some View {
        Group {
            // A vault with documents (or folders from an earlier version) never shows onboarding again.
            if isSetUp {
                MainTabView()
            } else {
                OnboardingView { hasOnboarded = true }
            }
        }
        // Files sent from other apps are handled once Dossier is unlocked.
        .modifier(IncomingFilesModifier(incoming: incoming, isLocked: lock.isLocked && isSetUp))
        .modifier(UnlimitedHost(incoming: incoming))
        .environment(incoming)
        .onAppear {
            // The first frame goes to the screen right after this.
            DispatchQueue.main.async { Speed.end(.firstFrame) }
            AppLock.learnMethodName()
            if !hasOnboarded, !documents.isEmpty || FolderAccess.hasLegacyFolders { hasOnboarded = true }
            if !isSetUp { lock.release() }
            updateCover()
            updateMemory()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: lock.didEnterBackground()
            case .active: if isSetUp { lock.didBecomeActive() }
            default: break
            }
            updateCover()
            updateMemory()
        }
        .onChange(of: lock.isLocked) {
            updateCover()
            updateMemory()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            // The iPhone is locking.
            VaultKeys.shared.forgetCachedKeys()
            VaultReader.stopKeepingValues()
            if isSetUp { lock.deviceDidLock() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            VaultReader.memoryWarning()
        }
    }

    /// What stays open in memory: the standard key while Dossier is on screen, and ordinary values while it's
    /// also unlocked. Numbers stay as long as the Face ID check that opened them (see `VaultSession`).
    private func updateMemory() {
        if scenePhase == .active { VaultKeys.shared.keepCachedKeys() }
        if scenePhase == .background { VaultKeys.shared.forgetCachedKeys() }
        if scenePhase == .background || lock.isLocked {
            VaultReader.stopKeepingValues()
        } else if scenePhase == .active {
            VaultReader.startKeepingValues()
        }
    }

    /// The lock screen, or in the app switcher a plain cover, in a window above everything including sheets.
    private func updateCover() {
        if lock.isLocked, isSetUp {
            CoverWindow.shared.show(LockedView(lock: lock))
        } else if scenePhase == .background || (scenePhase == .inactive && !Authenticator.isPrompting && !lock.isAuthenticating && !ReminderScheduler.isAsking) {
            CoverWindow.shared.show(PrivacyCover())
        } else {
            CoverWindow.shared.hide()
        }
    }
}

struct MainTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(ImportCoordinator.self) private var importer
    @Environment(\.modelContext) private var modelContext
    @AppStorage(Settings.usePrivateCloudKey) private var usePrivateCloud = true

    var body: some View {
        TabView {
            // Your details first: the values you copy most often, in full.
            Tab("Personal", systemImage: "person.crop.circle") {
                PersonalView()
            }
            Tab("Vault", systemImage: "folder") {
                VaultView()
            }
            Tab("Timeline", systemImage: "clock") {
                TimelineView()
            }
            Tab("Forms", systemImage: "doc.text") {
                FormsView()
            }
            Tab("Settings", systemImage: "gearshape") {
                SettingsView()
            }
        }
        .fillSetupHost()
        // Each time the app opens, read files that finished downloading from iCloud or changed since. A moment
        // later, so that what's on screen comes first. Face ID also takes Dossier out of the front and back, and
        // without the wait each unlock would look at every file twice.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { importer.start(context: modelContext, preferPrivateCloud: usePrivateCloud) }
        }
        // Keep what AutoFill, Files, Siri and Spotlight have of the vault up to date.
        .modifier(VaultUpdates())
        .reminders()
    }
}

struct ComingSoonView: View {
    let title: String
    let symbol: String
    let message: String

    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label("Coming soon", systemImage: symbol)
            } description: {
                Text(message)
            }
            .navigationTitle(title)
        }
    }
}

enum Settings {
    static let usePrivateCloudKey = "usePrivateCloudCompute"

    /// For code that isn't a view. On until you turn it off.
    static var usesPrivateCloud: Bool { UserDefaults.standard.object(forKey: usePrivateCloudKey) as? Bool ?? true }
}
