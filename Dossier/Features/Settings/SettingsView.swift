import AppIntents
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @AppStorage(Settings.usePrivateCloudKey) private var usePrivateCloud = true
    @Environment(AppLock.self) private var appLock
    @Environment(FillSetup.self) private var fillSetup
    @State private var lockEnabled = true
    @State private var lockTimeout = AppLockPolicy.defaultTimeout
    @AppStorage(ScreenCheck.settingKey) private var checkEachScreen = false
    @State private var privateCloudStatus: String?
    @AppStorage(ScanFolders.autoCaptureKey) private var autoCapture = true
    @AppStorage(DetailRequest.findsUsefulDetailsKey) private var findsUsefulDetails = true
    @AppStorage(KnowledgeIndexer.settingKey) private var indexKnowledge = false
    @State private var requestedSummary = ""
    @State private var scanFolder: URL?
    @State private var lastScanFolder: URL?
    /// iCloud Drive › Dossier, when there is one: scans go there unless you choose a folder.
    @State private var libraryFolder: URL?
    @State private var isChoosingScanFolder = false
    @State private var scanFolderError: String?
    @Environment(ImportCoordinator.self) private var importer
    @Environment(\.modelContext) private var modelContext
    /// Your categories' filing signature when you opened Settings › Categories. Checked when you come back.
    @State private var filingAtOpen: String?
    @State private var showsRefile = false

    var body: some View {
        NavigationStack {
            List {
                UnlimitedSection()

                Section {
                    NavigationLink {
                        CategoriesSettingsView()
                            .onAppear { if filingAtOpen == nil { filingAtOpen = CategoryList.current.filingSignature } }
                    } label: {
                        TileRow(symbol: "square.stack.3d.up", badge: nil, title: "Categories", subtitle: "The Vault’s folders and how documents are filed")
                    }
                    .accessibilityIdentifier("settings categories")
                    NavigationLink {
                        KeyDocumentsSettingsView()
                    } label: {
                        TileRow(symbol: "rectangle.stack", badge: nil, title: "Key documents", subtitle: "The IDs at the top of the Vault")
                    }
                    .accessibilityIdentifier("settings key documents")
                    NavigationLink {
                        RemindersSettingsView()
                    } label: {
                        TileRow(symbol: "bell", badge: nil, title: "Reminders", subtitle: "Before a document expires")
                    }
                    .accessibilityIdentifier("settings reminders")
                } header: {
                    Text("Library")
                }

                Section {
                    Toggle(isOn: $usePrivateCloud) {
                        TileRow(symbol: "cloud", badge: nil, title: "Private Cloud Compute", subtitle: "More accurate. Pages aren’t kept.")
                    }
                    Toggle(isOn: $findsUsefulDetails) {
                        TileRow(symbol: "person.2", badge: nil, title: "Family and other details", subtitle: "Parents, spouse, children, height, employer…")
                    }
                    NavigationLink {
                        RequestedDetailsView()
                    } label: {
                        LabeledContent("Also look for", value: requestedSummary)
                    }
                    .onAppear { requestedSummary = Self.summary(DetailRequest.current.requested) }
                    NavigationLink {
                        CustomFieldsSettingsView()
                    } label: {
                        TileRow(symbol: "list.bullet.rectangle", badge: nil, title: "Custom fields", subtitle: "Ask for specific fields, per file or category")
                    }
                } header: {
                    Text("Reading")
                } footer: {
                    if usePrivateCloud, let privateCloudStatus {
                        Text("\(privateCloudStatus) Dossier reads on this iPhone until it’s available.")
                    } else if !usePrivateCloud {
                        Text("Reading on this iPhone is slower, and more facts will need review.")
                    }
                }

                Section {
                    Toggle(isOn: $autoCapture) {
                        TileRow(symbol: "camera.viewfinder", badge: nil, title: "Capture automatically", subtitle: "Takes the photo once the page is steady")
                    }
                    Menu {
                        Button("Choose Folder…", systemImage: "folder") { isChoosingScanFolder = true }
                        if scanFolder != nil {
                            Button(libraryFolder == nil ? "Use Last Folder" : "Use the Dossier Folder", systemImage: libraryFolder == nil ? "clock.arrow.circlepath" : "icloud") {
                                try? ScanFolders.setDefaultFolder(nil)
                                scanFolder = nil
                            }
                        }
                    } label: {
                        LabeledContent("Save scans to") {
                            Text((scanFolder ?? libraryFolder).map { FolderAccess.displayPath(for: $0) } ?? "Last folder used")
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    .foregroundStyle(.primary)
                } header: {
                    Text("Scanning")
                } footer: {
                    if scanFolder == nil, libraryFolder != nil {
                        Text("Dossier names each scan and files it with your other documents. You can choose another folder for each scan; it must be in iCloud Drive.")
                    } else if scanFolder == nil {
                        Text(lastScanFolder.map { "Scans go to the folder you saved to last (\(FolderAccess.displayPath(for: $0))). You can change the folder for each scan." }
                            ?? "Scans go to the folder you saved to last. You can change the folder for each scan; it must be in iCloud Drive.")
                    } else {
                        Text("You can still change the folder for each scan. Scan folders must be in iCloud Drive.")
                    }
                }

                Section {
                    Toggle(isOn: Binding(get: { lockEnabled }, set: { setLockEnabled($0) })) {
                        TileRow(symbol: "lock.shield", badge: nil, title: "Lock with \(AppLock.methodName)", subtitle: "Ask before showing anything")
                    }
                    if lockEnabled {
                        Picker("Require \(AppLock.methodName)", selection: Binding(get: { lockTimeout }, set: { setLockTimeout($0) })) {
                            ForEach(AppLockPolicy.timeoutChoices, id: \.self) { Text(AppLockPolicy.label(for: $0)).tag($0) }
                        }
                    }
                    Toggle(isOn: Binding(get: { checkEachScreen }, set: { setCheckEachScreen($0) })) {
                        TileRow(symbol: "faceid", badge: nil, title: "\(AppLock.methodName) for Each Screen", subtitle: "Personal, a Key document, or a document")
                    }
                    .accessibilityIdentifier("face id each screen")
                } header: {
                    Text("App lock")
                } footer: {
                    Text((lockEnabled
                        ? "Dossier always locks when it starts and when your iPhone locks. The time above is how long you can switch to another app and come back without unlocking."
                        : "Anyone who can open your unlocked iPhone can open Dossier. Numbers still need \(AppLock.methodName) to reveal.")
                        + " Once unlocked, every number shows in full. With \(AppLock.methodName) for Each Screen on, Dossier also asks each time you open the Personal tab, bring a Key document forward or open a document.")
                }

                Section {
                    TileRow(symbol: "questionmark.bubble", badge: nil, title: "Ask Dossier", subtitle: "“Ask Dossier when my lease ends”")
                    Toggle(isOn: $indexKnowledge) {
                        TileRow(symbol: "magnifyingglass", badge: nil, title: "Let Siri find facts", subtitle: "Without saying “Dossier”")
                    }
                    ShortcutsLink()
                        .shortcutsLinkStyle(.automaticOutline)
                    NavigationLink {
                        AskDossierTryView()
                    } label: {
                        TileRow(symbol: "text.bubble", badge: nil, title: "Try a question", subtitle: "See what Siri gets from Dossier")
                    }
                } header: {
                    Text("Siri")
                } footer: {
                    Text(indexKnowledge
                        ? "Dates, addresses and results are in Spotlight on this iPhone, so Siri can find them and they show in search while your iPhone is unlocked. Numbers never are."
                        : "Siri answers questions about your documents when you start with “Ask Dossier”. Numbers are only ever said as their last four characters.")
                }

                Section {
                    NavigationLink {
                        SafariSettingsView()
                    } label: {
                        FillStateRow(symbol: "safari", title: "Safari", subtitle: "Fill whole web forms, and choose what Safari can fill", isOn: fillSetup.safari.state.onOrOff)
                    }
                    .accessibilityIdentifier("settings safari")
                    Button { fillSetup.open(.otherApps) } label: {
                        FillStateRow(symbol: "character.cursor.ibeam", title: "Other apps", subtitle: "Touch and hold a field › AutoFill › Dossier", isOn: fillSetup.otherApps.onOrOff)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("settings other apps")
                    Button(fillSetup.isAllOn ? "How to Fill Forms" : "Turn On Filling", systemImage: "play.circle") { fillSetup.open(.start) }
                        .accessibilityIdentifier("settings fill guide")
                } header: {
                    Text("AutoFill")
                } footer: {
                    Text("Dossier fills a whole web form in Safari, or one field in any app. It asks for Face ID first, and it never presses Submit.")
                }

                Section {
                    TileRow(symbol: "faceid", badge: nil, title: "Face ID for numbers", subtitle: "Document numbers are encrypted to a key that only Face ID unlocks.")
                    TileRow(symbol: "lock", badge: nil, title: "Stays on this iPhone", subtitle: "Not included in iCloud or device backups.")
                } header: {
                    Text("Privacy")
                } footer: {
                    Text("Dossier has no analytics and doesn’t collect data. Your original files are never changed.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear(perform: checkRefile)
            .sheet(isPresented: $showsRefile) { RefileSheet() }
            .fileImporter(isPresented: $isChoosingScanFolder, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url):
                    do {
                        try ScanFolders.setDefaultFolder(url)
                        scanFolder = url
                    } catch {
                        scanFolderError = error.localizedDescription
                    }
                case .failure(let error):
                    scanFolderError = error.localizedDescription
                }
            }
            .alert("Couldn’t use that folder", isPresented: Binding(get: { scanFolderError != nil }, set: { if !$0 { scanFolderError = nil } })) {
                Button("OK") { scanFolderError = nil }
            } message: {
                Text(scanFolderError ?? "")
            }
            .task {
                scanFolder = ScanFolders.defaultFolder
                lastScanFolder = ScanFolders.lastFolder
                libraryFolder = await LibraryFolder.findRoot()
                privateCloudStatus = DocumentExtractor.privateCloudStatus()
                lockEnabled = appLock.isEnabled
                lockTimeout = appLock.timeout
            }
        }
    }

    /// Back from Settings › Categories: if names or lines changed, check where documents go now and show
    /// the moves for review. A change that moves nothing (a rename, new order) is saved without asking.
    private func checkRefile() {
        guard let before = filingAtOpen else { return }
        filingAtOpen = nil
        guard before != CategoryList.current.filingSignature else { return }
        let organizer = importer.organizer
        showsRefile = true
        Task {
            await organizer.proposeRefile(context: modelContext)
            if organizer.refileMoves?.isEmpty ?? true {
                await organizer.applyRefile(context: modelContext)
                showsRefile = false
            }
        }
    }

    static func summary(_ requested: [String]) -> String {
        switch requested.count {
        case 0: return "None"
        case 1, 2: return requested.joined(separator: ", ")
        default: return "\(requested.count) details"
        }
    }

    /// Turning the check for each screen off needs Face ID; turning it on doesn't.
    private func setCheckEachScreen(_ on: Bool) {
        guard !on else { checkEachScreen = true; return }
        Task {
            if await appLock.confirmChange(reason: "Stop asking for \(AppLock.methodName) on each screen") { checkEachScreen = false }
        }
    }

    /// Turning the lock off needs Face ID; turning it on doesn't.
    private func setLockEnabled(_ enabled: Bool) {
        guard !enabled else {
            appLock.isEnabled = true
            lockEnabled = true
            return
        }
        Task {
            if await appLock.confirmChange(reason: "Turn off the app lock") {
                appLock.isEnabled = false
                lockEnabled = false
            }
        }
    }

    /// A longer time is less strict, so it needs Face ID; a shorter one doesn't.
    private func setLockTimeout(_ timeout: Int) {
        guard timeout > lockTimeout else {
            appLock.timeout = timeout
            lockTimeout = timeout
            return
        }
        Task {
            if await appLock.confirmChange(reason: "Change when Dossier locks") {
                appLock.timeout = timeout
                lockTimeout = timeout
            }
        }
    }
}
