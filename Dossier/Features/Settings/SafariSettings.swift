import SwiftData
import SwiftUI

/// Settings › AutoFill › Safari: what Dossier's Safari extension may fill, and how to turn it on. The choice
/// is kept in the app group, where the extension reads it. Dossier refreshes the values it shares whenever
/// your documents change; the extension still asks for Face ID before it shows or fills any of them.
struct SafariSettingsView: View {
    @Environment(FillSetup.self) private var fillSetup
    @State private var shared = SafariSharing.shared
    @State private var showsFillButton = SafariSharing.showsFillButton
    @State private var showsSuggestions = SafariSharing.showsSuggestions
    @AppStorage(SafariSharing.familyKey, store: SafariSharing.defaults) private var sharesFamily = false
    @Query private var documents: [SourceDocument]

    var body: some View {
        List {
            Section {
                Button { fillSetup.open(.safari) } label: { guideRow }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("safari fill guide")
            } footer: {
                Text("You do this once. The extension comes with Dossier; there’s nothing else to install.")
            }

            Section {
                ForEach(SafariSharing.Kind.allCases) { kind in
                    Toggle(isOn: Binding(
                        get: { shared.contains(kind) },
                        set: { on in
                            if on { shared.insert(kind) } else { shared.remove(kind) }
                            SafariSharing.shared = shared
                        }
                    )) {
                        TileRow(symbol: kind.symbol, badge: nil, title: kind.title, subtitle: kind.subtitle)
                    }
                    .accessibilityIdentifier("safari kind \(kind.rawValue)")
                }
            } header: {
                Text("What Safari can fill")
            } footer: {
                Text("Face ID before Dossier shows or fills anything. Dossier types values into the page only; it never presses Submit.")
            }

            // Only when there's someone else to fill for, or to turn it off.
            if sharesFamily || VaultPeople.names(in: documents).count > 1 {
                Section {
                    Toggle(isOn: Binding(get: { sharesFamily }, set: { on in
                        sharesFamily = on
                        // Their copy goes at once.
                        if !on { AutoFillStore.save(nil as AutoFillStore.Family?) }
                    })) {
                        TileRow(symbol: "person.2", badge: nil, title: "Family members’ details", subtitle: "Fill a form for someone else in your vault")
                    }
                    .accessibilityIdentifier("safari share family")
                } footer: {
                    Text("In Safari you then choose who a form is for. The choices above count for them too, and Face ID works as before.")
                }
            }

            Section {
                Toggle(isOn: Binding(get: { showsFillButton }, set: { showsFillButton = $0; SafariSharing.showsFillButton = $0 })) {
                    TileRow(symbol: "hand.tap", badge: nil, title: "Fill button on forms", subtitle: "One tap fills the whole form")
                }
                .accessibilityIdentifier("safari fill button")
            } footer: {
                Text("It shows on pages with a form. Without it, tap the extensions button in the address bar, then Dossier.")
            }

            Section {
                Toggle(isOn: Binding(get: { showsSuggestions }, set: { showsSuggestions = $0; SafariSharing.showsSuggestions = $0 })) {
                    TileRow(symbol: "list.bullet.below.rectangle", badge: nil, title: "Suggestions under fields", subtitle: "Tap a field to see what Dossier can put in it")
                }
            } footer: {
                Text("The list names the value and its document, such as “First name · Passport”. Values themselves appear only after you pick one and pass Face ID, so websites can’t read them.")
            }
        }
        .navigationTitle("Safari")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Opens the guide on its Safari page: what to turn on, or how to try it.
    private var guideRow: some View {
        let state = fillSetup.safari.state
        let isReady = fillSetup.safari.missingSwitch == nil
        return FillStateRow(
            symbol: "play.circle",
            title: state.isOn ? "Dossier in Safari" : "Turn On in Safari",
            subtitle: isReady ? "See how it works, or try it" : state.isOn ? "One switch left. See where it is" : "Two switches. See where they are",
            isOn: state.onOrOff
        )
    }
}
