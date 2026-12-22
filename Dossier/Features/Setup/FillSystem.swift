import AuthenticationServices
import Foundation
import SafariServices
import Synchronization

extension FillSystem {
    /// Dossier's Safari extension, by its bundle identifier.
    nonisolated static let extensionID = "liziyue.Dossier.Safari"

    /// Asks iOS itself.
    static func live() -> FillSystem {
        let practice = PracticeForm()
        return FillSystem(
            isExtensionOn: { await askSafari() },
            extensionReport: { (SafariSharing.lastSeen, SafariSharing.hasAllSites) },
            // One identifier opens that extension's own page, not the list of extensions.
            openExtensionPage: { try await SFSafariSettings.openExtensionsSettings(forIdentifiers: [extensionID]) },
            isAutoFillOn: { await askAutoFill() },
            requestAutoFill: { await ASSettingsHelper.requestToTurnOnCredentialProviderExtension() },
            openAutoFillPage: { try await ASSettingsHelper.openCredentialProviderAppSettings() },
            openPracticeForm: { await practice.open() }
        )
    }

    // The two below call the completion handler forms, so that only a Bool comes back to the main actor.
    // Safari's also has no error for an extension iOS can't find: it hands over nil.

    private static func askSafari() async -> Bool? {
        await withCheckedContinuation { continuation in
            SFSafariExtensionManager.getStateOfExtension(withIdentifier: extensionID) { state, _ in
                continuation.resume(returning: state?.isEnabled)
            }
        }
    }

    /// Nil when iOS doesn't answer in time. Without its helper for AutoFill, which the simulator doesn't have,
    /// it never calls the handler, and the guide would wait for ever.
    private static func askAutoFill() async -> Bool? {
        await withCheckedContinuation { continuation in
            let answer = FirstAnswer(continuation)
            ASCredentialIdentityStore.shared.getState { answer.give($0.isEnabled) }
            Task {
                try? await Task.sleep(for: .seconds(2))
                answer.give(nil)
            }
        }
    }
}

/// Hands on the first answer only: a continuation can't take a second one.
nonisolated private final class FirstAnswer: Sendable {
    private let waiting: Mutex<CheckedContinuation<Bool?, Never>?>

    init(_ continuation: CheckedContinuation<Bool?, Never>) {
        waiting = Mutex(continuation)
    }

    func give(_ answer: Bool?) {
        waiting.withLock {
            $0?.resume(returning: answer)
            $0 = nil
        }
    }
}
