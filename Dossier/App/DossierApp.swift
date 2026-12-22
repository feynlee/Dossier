import SwiftData
import SwiftUI

@main
struct DossierApp: App {
    private let container = VaultStore.container
    @State private var importer = ImportCoordinator()
    @State private var appLock = AppLock()

    init() {
        ReminderTaps.listen()
        #if DEBUG
        if SampleVault.isRequested { SampleVault.load(into: VaultStore.container) }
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

    private static var hasReadAhead = false

    /// Fetches every document with its facts and trips together. Call it before the first pass over the
    /// documents: without it, that pass fetches each document's facts on their own, and then each fact. Only
    /// the first call after a launch does something.
    static func readAhead(in context: ModelContext) {
        guard !hasReadAhead else { return }
        hasReadAhead = true
        var everything = FetchDescriptor<SourceDocument>()
        everything.relationshipKeyPathsForPrefetching = [\.facts, \.travel]
        let documents = try? context.fetch(everything)
        // They stay until the first screens have read them.
        Task {
            try? await Task.sleep(for: .seconds(10))
            withExtendedLifetime(documents) {}
        }
    }

    /// The vault store lives in Application Support with complete file protection (unreadable while the
    /// phone is locked) and is excluded from iCloud and device backups.
    private static func makeContainer() -> ModelContainer {
        var directory = URL.applicationSupportDirectory.appending(path: "Vault", directoryHint: .isDirectory)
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
