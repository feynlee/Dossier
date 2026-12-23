import SwiftData
import SwiftUI

/// The Personal tab: your details compiled from all your documents, each value in full, ready to copy. The
/// source beside a value opens the document it comes from.
struct PersonalView: View {
    /// One document at most: this is the first screen, and it only needs to know whether there is any.
    @Query(RootView.anyDocument) private var documents: [SourceDocument]
    @State private var path: [PersonalRoute] = []
    @Namespace private var sources

    var body: some View {
        NavigationStack(path: $path) {
            ProfileView(title: "Personal", subtitle: "From your documents. Tap a value to copy it.") { source, item in
                path.append(PersonalRoute(document: source.id, fact: source.fact, item: item.id))
            }
            .environment(\.profileSources, sources)
            .overlay {
                if documents.isEmpty {
                    ContentUnavailableView {
                        Label("No details yet", systemImage: "person.crop.circle")
                    } description: {
                        Text("Add documents in the Vault. Your name, numbers and address appear here.")
                    }
                }
            }
            .screenCheck(reason: "Show your personal details")
            // The document grows out of the source you tapped. Pull it down, as in the Vault, and it goes back there.
            .navigationDestination(for: PersonalRoute.self) { route in
                PersonalDocument(route: route).navigationTransition(.zoom(sourceID: route.item, in: sources))
            }
        }
    }
}

/// The document that a value comes from.
private struct PersonalDocument: View {
    let route: PersonalRoute
    @Query private var found: [SourceDocument]

    init(route: PersonalRoute) {
        self.route = route
        let id = route.document
        _found = Query(filter: #Predicate<SourceDocument> { $0.persistentModelID == id })
    }

    var body: some View {
        if let document = found.first {
            DocumentDetailView(document: document, focus: route.fact)
        } else {
            ContentUnavailableView("Document removed", systemImage: "doc")
        }
    }
}

/// A document opened from the Personal tab, on the field a value comes from when there is one.
struct PersonalRoute: Hashable {
    var document: PersistentIdentifier
    var fact: PersistentIdentifier?
    /// The value whose source you tapped.
    var item: ProfileItem.ID
}
