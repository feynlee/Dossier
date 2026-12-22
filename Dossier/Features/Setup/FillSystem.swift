import AuthenticationServices
import Foundation
import SafariServices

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

    private static func askAutoFill() async -> Bool {
        await withCheckedContinuation { continuation in
            ASCredentialIdentityStore.shared.getState { state in
                continuation.resume(returning: state.isEnabled)
            }
        }
    }
}
