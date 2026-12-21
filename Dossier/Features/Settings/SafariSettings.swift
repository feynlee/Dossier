import SwiftUI

/// Settings › AutoFill › Safari: what Dossier's Safari extension may fill, and how to turn it on. The choice
/// is kept in the app group, where the extension reads it. Dossier refreshes the values it shares whenever
/// your documents change; the extension still asks for Face ID before it shows or fills any of them.
struct SafariSettingsView: View {
    @State private var shared = SafariSharing.shared
    @State private var showsSuggestions = SafariSharing.showsSuggestions

    var body: some View {
        List {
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
                    .accessibilityIdentifier("safari share \(kind.rawValue)")
                }
            } header: {
                Text("What Safari can fill")
            } footer: {
                Text("Face ID before Dossier shows or fills anything. Dossier types values into the page only; it never presses Submit.")
            }

            Section {
                Toggle(isOn: Binding(get: { showsSuggestions }, set: { showsSuggestions = $0; SafariSharing.showsSuggestions = $0 })) {
                    TileRow(symbol: "list.bullet.below.rectangle", badge: nil, title: "Suggestions under fields", subtitle: "Tap a field to see what Dossier can put in it")
                }
            } footer: {
                Text("The list names the value and its document, such as “First name · Passport”. Values themselves appear only after you pick one and pass Face ID, so websites can’t read them.")
            }

            Section {
                Label("Open Settings › Apps › Safari › Extensions.", systemImage: "1.circle")
                Label("Tap Dossier and turn on Allow Extension.", systemImage: "2.circle")
                Label("On a web page, tap the extensions button in the address bar, then Dossier. Allow it for that website.", systemImage: "3.circle")
            } header: {
                Text("Turn on in Safari")
            } footer: {
                Text("You do this once. The extension comes with Dossier; there’s nothing else to install.")
            }
        }
        .navigationTitle("Safari")
        .navigationBarTitleDisplayMode(.inline)
    }
}
