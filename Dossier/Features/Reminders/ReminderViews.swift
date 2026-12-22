import SwiftData
import SwiftUI

// MARK: On a document

/// On the page of a document that ends: the switch for its reminders, and when the next one comes. The first time,
/// it turns reminders on for the whole vault, which is when iOS asks to allow notifications.
///
/// It draws nothing for a document that doesn't end, has ended, or was replaced by a newer version. So it can go on
/// every document's page, in a list or anywhere else.
struct DocumentReminderRow: View {
    let document: SourceDocument
    /// As a section of its own in a list.
    var isSection = false

    @Environment(\.modelContext) private var modelContext
    @AppStorage(ReminderSettings.storageKey) private var json = ""
    @State private var wasRenewed = false
    @State private var isBlocked = false

    var body: some View {
        if !wasRenewed, let subject {
            if isSection {
                Section { row(subject) }
            } else {
                row(subject)
            }
        }
    }

    private func row(_ subject: ReminderSubject) -> some View {
        let settings = ReminderSettings(json: json)
        let isOn = settings.isOn && !subject.isOff
        return Toggle(isOn: Binding(get: { isOn }, set: { set($0) })) {
            TileRow(
                symbol: "bell", badge: nil, title: "Remind me before it \(subject.kind == .lease ? "ends" : "expires")",
                subtitle: !settings.isOn ? "Turns on reminders for every document that expires"
                    : isOn ? ReminderText.next(for: subject, settings: settings) : nil
            )
        }
        .accessibilityIdentifier("remind before expiry")
        .task(id: document.contentHash) { wasRenewed = ReminderScheduler.hasRenewal(document, in: modelContext) }
        .notificationsBlocked($isBlocked)
    }

    /// The row shows no name, so whose it is doesn't matter here.
    private var subject: ReminderSubject? {
        let item = VaultItem(document)
        return ReminderSubject(item, status: item.entry.status, owner: item.person, added: document.ingestedAt, isOff: document.remindersOff)
    }

    private func set(_ on: Bool) {
        Task {
            if on, !ReminderSettings.current.isOn {
                guard await ReminderScheduler.turnOn() else { isBlocked = true; return }
            }
            document.remindersOff = !on
            try? modelContext.save()
            await ReminderScheduler.shared.update(in: modelContext)
        }
    }
}

// MARK: Settings

/// Settings › Reminders: on or off, when they come, and which documents get one.
struct RemindersSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ReminderSettings.storageKey) private var json = ""
    /// The documents that end, the soonest first. Nil until they're read.
    @State private var subjects: [ReminderSubject]?
    @State private var isAllowed = true
    @State private var isBlocked = false

    private var settings: ReminderSettings { ReminderSettings(json: json) }

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(get: { settings.isOn }, set: { turn($0) })) {
                    TileRow(symbol: "bell", badge: nil, title: "Remind me before documents expire", subtitle: "A notification at 10 in the morning")
                }
                .accessibilityIdentifier("reminders on")
                if settings.isOn, !isAllowed {
                    Button { UIApplication.shared.openNotificationSettings() } label: {
                        TileRow(symbol: "bell.slash", badge: nil, title: "Notifications are off for Dossier", subtitle: "Tap to turn them on in Settings", subtitleIsWarning: true)
                    }
                    .foregroundStyle(.primary)
                }
            } footer: {
                Text("A notification says only which document it is, such as “Your passport ends in 6 months”. It never shows a number, an address or a document’s own title.")
            }

            if settings.isOn {
                times
                documents
            }
        }
        .navigationTitle("Reminders")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scenePhase) {
            // Back from Settings, maybe with notifications turned on.
            guard scenePhase == .active else { return }
            isAllowed = await ReminderScheduler.isAllowed()
        }
        .task { await load() }
        .notificationsBlocked($isBlocked)
    }

    private var times: some View {
        Section {
            Picker("When", selection: Binding(get: { settings.leads == nil }, set: { best in
                change { $0.leads = best ? nil : [.sixMonths, .oneMonth] }
            })) {
                Text("Best time for each document").tag(true)
                Text("The same for every document").tag(false)
            }
            .pickerStyle(.inline)
            .labelsHidden()
            if let leads = settings.leads {
                ForEach(ReminderLead.choices, id: \.self) { lead in
                    Toggle("\(lead.text) before", isOn: Binding(get: { leads.contains(lead) }, set: { on in
                        change { $0.leads = ReminderLead.choices.filter { $0 == lead ? on : leads.contains($0) } }
                    }))
                    .accessibilityIdentifier("remind \(lead.rawValue)")
                }
            }
        } header: {
            Text("When")
        } footer: {
            if let leads = settings.leads {
                Text(leads.isEmpty ? "Choose at least one time, or no reminders come." : "If a document ends sooner than that when you add it, one reminder comes at the next of these times.")
            } else {
                Text(ReminderLead.bestSummary)
            }
        }
    }

    @ViewBuilder private var documents: some View {
        if let subjects {
            Section {
                if subjects.isEmpty {
                    Text("No document in your vault expires.").foregroundStyle(.secondary)
                }
                ForEach(subjects) { subject in
                    Toggle(isOn: Binding(get: { !subject.isOff }, set: { set(subject, on: $0) })) {
                        TileRow(symbol: subject.kind.symbol, badge: nil, title: subject.title, subtitle: ReminderText.next(for: subject, settings: settings))
                    }
                    .accessibilityIdentifier("remind \(subject.title)")
                }
            } header: {
                Text("Documents that expire")
            } footer: {
                if !subjects.isEmpty { Text("A document you renewed gets no more reminders.") }
            }
        }
    }

    // MARK: Changes

    private func turn(_ on: Bool) {
        guard on else { return change { $0.isOn = false } }
        Task {
            guard await ReminderScheduler.turnOn() else { isBlocked = true; return }
            isAllowed = true
            await ReminderScheduler.shared.update(in: modelContext)
        }
    }

    private func change(_ change: (inout ReminderSettings) -> Void) {
        withAnimation { ReminderSettings.update(change) }
        Task { await ReminderScheduler.shared.update(in: modelContext) }
    }

    private func set(_ subject: ReminderSubject, on: Bool) {
        let hash = subject.id
        guard let document = try? modelContext.fetch(FetchDescriptor<SourceDocument>(predicate: #Predicate { $0.contentHash == hash })).first else { return }
        document.remindersOff = !on
        try? modelContext.save()
        Task {
            await load()
            await ReminderScheduler.shared.update(in: modelContext)
        }
    }

    private func load() async {
        guard let found = await ReminderScheduler.subjects(in: modelContext) else { return }
        subjects = found.sorted { ($0.ends, $0.title) < ($1.ends, $1.title) }
    }
}

/// When the next reminder for a document comes, in words.
nonisolated enum ReminderText {
    static func next(for subject: ReminderSubject, settings: ReminderSettings, now: Date = .now) -> String {
        guard !subject.isOff else { return "No reminders · ends \(subject.ends.display)" }
        guard let next = ExpiryReminder.plan([subject], settings: settings, now: now).first else { return "Ends \(subject.ends.display) · no more reminders" }
        return "Next on \(next.day.display) · ends \(subject.ends.display)"
    }
}

private extension UIApplication {
    func openNotificationSettings() {
        if let url = URL(string: Self.openNotificationSettingsURLString) { open(url) }
    }
}

private extension View {
    /// Says that iOS doesn't let Dossier show notifications, with a way to its settings: iOS asks only once.
    func notificationsBlocked(_ isShown: Binding<Bool>) -> some View {
        alert("Notifications are off for Dossier", isPresented: isShown) {
            Button("Open Settings") { UIApplication.shared.openNotificationSettings() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Turn them on in Settings, then try again.")
        }
    }
}

// MARK: For the whole app

/// Keeps the reminders up to date: after each save (reading files ends with one) and each time Dossier opens. It
/// also opens the document of a reminder that you tapped, on top of the screen you're on.
private struct ReminderHost: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppLock.self) private var lock
    @State private var saves = 0
    @State private var opens = 0
    @State private var opened: SourceDocument?

    private struct Start: Equatable {
        var saves: Int
        var opens: Int
        var isLocked: Bool
    }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in saves += 1 }
            .onChange(of: scenePhase) { _, phase in if phase == .active { opens += 1 } }
            .task(id: Start(saves: saves, opens: opens, isLocked: lock.isLocked)) {
                guard !lock.isLocked else { return }
                // After what a save starts for AutoFill, Files and Siri (see `VaultUpdates`).
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled { await ReminderScheduler.shared.update(in: modelContext) }
            }
            .onChange(of: ReminderTaps.shared.document, initial: true) { openTapped() }
            .onChange(of: lock.isLocked) { openTapped() }
            .sheet(item: $opened) { document in
                NavigationStack {
                    DocumentDetailView(document: document)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Done") { opened = nil } }
                        }
                }
            }
    }

    /// Opens it once Dossier is unlocked: a document asks for Face ID too, and two checks at once would clash.
    private func openTapped() {
        guard !lock.isLocked, let hash = ReminderTaps.shared.document else { return }
        ReminderTaps.shared.document = nil
        opened = try? modelContext.fetch(FetchDescriptor<SourceDocument>(predicate: #Predicate { $0.contentHash == hash })).first
    }
}

extension View {
    /// Reminders before documents expire. Goes on the tabs, once.
    func reminders() -> some View { modifier(ReminderHost()) }
}
