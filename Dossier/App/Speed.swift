import Foundation
import os

/// Marks how long the steps take that you wait for. Instruments shows the marks under os_signpost, `SpeedTests`
/// measures them, and `log show --signpost` lists them. When nobody records, a mark costs next to nothing.
nonisolated enum Speed {
    enum Step: Hashable, Sendable {
        /// From the start of Dossier to its first frame.
        case firstFrame
        /// From the start of Dossier to the Vault's first contents.
        case vault
        /// Opening the database, before the first frame.
        case store
        /// Reading the facts of every document, with the pauses for the screen.
        case facts
        /// Making what the Vault shows.
        case library
        /// From the tap on a folder until it's open.
        case folder
        /// From the tap on a document until its page is open.
        case document
        /// From the letter you type to the documents found.
        case search
        /// A page picture from its sealed copy.
        case storedPicture
        /// A page picture made from the document's file.
        case newPicture

        var name: StaticString {
            switch self {
            case .firstFrame: "Launch to first frame"
            case .vault: "Launch to Vault"
            case .store: "Open the database"
            case .facts: "Read the facts"
            case .library: "Make the library"
            case .folder: "Open a folder"
            case .document: "Open a document"
            case .search: "Search"
            case .storedPicture: "Picture from the disk"
            case .newPicture: "Picture from the file"
            }
        }
    }

    /// A step that is going on.
    struct Mark {
        fileprivate let step: Step
        fileprivate let state: OSSignpostIntervalState?

        func end() {
            if let state { Speed.signposter.endInterval(step.name, state) }
        }
    }

    private static let signposter = OSSignposter(subsystem: "liziyue.Dossier", category: "Speed")
    private static let open = OSAllocatedUnfairLock(uncheckedState: [Step: Mark]())

    /// For a step that starts and ends in one place: `let mark = Speed.start(.search)`, `defer { mark.end() }`.
    static func start(_ step: Step) -> Mark {
        guard signposter.isEnabled else { return Mark(step: step, state: nil) }
        return Mark(step: step, state: signposter.beginInterval(step.name, id: signposter.makeSignpostID()))
    }

    /// For a step that ends in another place, such as a tap and the screen it opens.
    static func begin(_ step: Step) {
        guard signposter.isEnabled else { return }
        // Something moves meanwhile, so this kind of mark also counts the frames that came late.
        let mark = Mark(step: step, state: signposter.beginAnimationInterval(step.name, id: signposter.makeSignpostID()))
        open.withLockUnchecked { $0[step] = mark }
    }

    /// The end of a step from `begin`. Does nothing when it didn't begin, so a screen can always call it.
    static func end(_ step: Step) {
        guard signposter.isEnabled else { return }
        open.withLockUnchecked { $0.removeValue(forKey: step) }?.end()
    }
}
