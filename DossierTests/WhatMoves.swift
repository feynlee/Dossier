import SwiftUI
import Testing
import UIKit

/// Shows a view that moves with what a test changes. SwiftUI ends an animation at once when no view shows it, so without
/// this a test never sees something on its way. Hide the window at the end of the test.
@MainActor
func showWhatMoves(_ offset: @escaping () -> CGSize) throws -> UIWindow {
    let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
    window.rootViewController = UIHostingController(rootView: Mover(offset: offset))
    window.isHidden = false
    window.layoutIfNeeded()
    return window
}

private struct Mover: View {
    let offset: () -> CGSize

    var body: some View {
        Color.clear.offset(offset())
    }
}
