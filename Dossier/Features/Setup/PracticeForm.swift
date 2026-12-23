import Foundation
import Network
import UIKit

/// A made-up form to try the Fill button on. Dossier serves it to Safari on this iPhone's own loopback
/// address, so no website sees what you fill in: the page has no scripts and no Submit button, and once it has
/// loaded nothing answers at its address.
final class PracticeForm {
    private var listener: NWListener?
    private var closing: Task<Void, Never>?
    private var background = UIBackgroundTaskIdentifier.invalid

    /// Opens the form in Safari. False when it couldn't.
    func open() async -> Bool {
        close()
        // Dossier goes to the background as Safari opens, and iOS would pause it before Safari asks for the page.
        background = UIApplication.shared.beginBackgroundTask(withName: "Practice form") { [weak self] in self?.close() }
        guard let port = await listen(), let url = URL(string: "http://127.0.0.1:\(port)/"), await UIApplication.shared.open(url) else {
            close()
            return false
        }
        closing = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(20))) != nil else { return }
            self?.close()
        }
        return true
    }

    private func close() {
        closing?.cancel()
        closing = nil
        listener?.cancel()
        listener = nil
        if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        background = .invalid
    }

    /// Starts to listen, and returns the port once Safari can connect.
    private func listen() async -> UInt16? {
        let parameters = NWParameters.tcp
        // Loopback: only this iPhone can connect, never another device on the network.
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        guard let listener = try? NWListener(using: parameters) else { return nil }
        self.listener = listener
        listener.newConnectionHandler = { connection in Self.answer(connection) }
        return await withCheckedContinuation { continuation in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    // Once: `cancel` reports a state too.
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: listener.port?.rawValue)
                case .failed, .cancelled:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: nil)
                default:
                    break
                }
            }
            listener.start(queue: .main)
        }
    }

    /// Sends the form when Safari asks for the page, and nothing when it asks for an icon.
    nonisolated private static func answer(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { request, _, _, _ in
            guard let request, request.starts(with: Data("GET / ".utf8)) else {
                connection.cancel()
                return
            }
            connection.send(content: response, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
        connection.start(queue: .main)
    }

    nonisolated static var response: Data {
        let body = Data(page.utf8)
        let head = [
            "HTTP/1.1 200 OK",
            "Content-Type: text/html; charset=utf-8",
            "Content-Length: \(body.count)",
            "Cache-Control: no-store",
            // Nothing can send this form anywhere, whatever a script adds to it.
            "Content-Security-Policy: form-action 'none'",
            "Connection: close",
        ]
        return Data((head.joined(separator: "\r\n") + "\r\n\r\n").utf8) + body
    }

    nonisolated private static let page = """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="color-scheme" content="light dark">
        <title>Practice form</title>
        <style>
          body { font: 17px -apple-system, sans-serif; max-width: 34em; margin: 0 auto; padding: 20px 20px 120px; }
          h1 { font-size: 28px; margin: 8px 0; }
          p { line-height: 1.4; }
          .note { color: GrayText; font-size: 15px; }
          label { display: block; margin: 16px 0 4px; font-size: 15px; }
          input { font: inherit; width: 100%; box-sizing: border-box; padding: 10px 12px; border: 1px solid GrayText; border-radius: 10px; }
        </style>
        </head>
        <body>
        <h1>Practice form</h1>
        <p>Tap Dossier’s Fill button to fill this in.</p>
        <p class="note">No Fill button? Go back to Dossier: All Websites isn’t set to Allow yet.</p>
        <form>
          <label for="surname">Family name</label><input id="surname" name="surname" autocomplete="family-name">
          <label for="given">Given names</label><input id="given" name="given" autocomplete="given-name">
          <label for="dob">Date of birth (mm/dd/yyyy)</label><input id="dob" name="dob" autocomplete="bday">
          <label for="nationality">Nationality</label><input id="nationality" name="nationality">
          <label for="passport">Passport number</label><input id="passport" name="passport">
          <label for="expiry">Passport expiration date (mm/dd/yyyy)</label><input id="expiry" name="expiry">
          <label for="street">Street address</label><input id="street" name="street" autocomplete="address-line1">
          <label for="city">City</label><input id="city" name="city" autocomplete="address-level2">
          <label for="zip">ZIP code</label><input id="zip" name="zip" autocomplete="postal-code">
        </form>
        <p class="note">Dossier made this page, and it’s only on this iPhone. There’s nothing to submit.</p>
        </body>
        </html>
        """
}
