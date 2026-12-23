import SwiftData
import SwiftUI

@main
struct DossierApp: App {
    private let container: ModelContainer
    @State private var importer = ImportCoordinator()
    @State private var appLock = AppLock()

    init() {
        Speed.begin(.firstFrame)
        Speed.begin(.vault)
        container = VaultStore.container
        ReminderTaps.listen()
        #if DEBUG
        if SampleVault.isRequested { SampleVault.load(into: VaultStore.container) } else { SampleVault.putKeyDocumentsBack() }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(importer)
                .environment(appLock)
                .tint(.dsTint)
        }
        .modelContainer(container)
    }
}

/// The one vault store, shared by the app and its App Intents.
enum VaultStore {
    static let container = makeContainer()

    /// Dossier was started with made-up documents. They are kept apart from yours.
    nonisolated static var isSample: Bool {
        #if DEBUG
        SampleVault.isRequested
        #else
        false
        #endif
    }

    /// The vault store lives in Application Support with complete file protection (unreadable while the
    /// phone is locked) and is excluded from iCloud and device backups.
    private static func makeContainer() -> ModelContainer {
        let mark = Speed.start(.store)
        defer { mark.end() }
        var directory = URL.applicationSupportDirectory.appending(path: isSample ? "Sample Vault" : "Vault", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete]
        )
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)

        // Never synced: the app's iCloud container is for files in iCloud Drive › Dossier, and without
        // `.none` SwiftData would try to mirror the vault to CloudKit.
        let configuration = ModelConfiguration(url: directory.appending(path: "vault.store"), cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: SourceDocument.self, Fact.self, TravelEvent.self, ProfileOverride.self, configurations: configuration)
        } catch {
            fatalError("The vault couldn’t be opened: \(error)")
        }
    }
}
