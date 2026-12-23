import StoreKit
import SwiftData
import SwiftUI

/// The unlock screen: what you get, the price, and one button. It comes up only when you add a document past the free
/// ones, or when you open it in Settings.
struct UnlimitedView: View {
    /// Files you picked that are waiting for room.
    var waiting = 0

    @Environment(Unlimited.self) private var unlimited
    @Environment(\.purchase) private var purchase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @Query(filter: Unlimited.counted) private var documents: [SourceDocument]

    private var isBuying: Bool { unlimited.step == .buying }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                StackDrawing().padding(.top, 36)
                VStack(spacing: 8) {
                    Text(unlimited.isBought ? "You have Dossier Unlimited" : "Keep all your documents in Dossier")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(reason).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 20)
                .padding(.bottom, 26)
                VStack(alignment: .leading, spacing: 18) {
                    TileRow(symbol: "square.stack.3d.up", badge: nil, title: "As many documents as you like", subtitle: "Passports, leases, cards and records for everyone at home")
                    TileRow(symbol: "checkmark.seal", badge: nil, title: "Pay once", subtitle: "No subscription, and nothing to cancel")
                    TileRow(symbol: "person.2", badge: nil, title: "Share it with your family", subtitle: "Works with Apple’s Family Sharing")
                    if !unlimited.isBought {
                        TileRow(symbol: "lock.open", badge: nil, title: "What you added stays yours", subtitle: "Your free documents keep working if you don’t buy")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // With very large text the bar at the bottom has room for the price only.
                if textSize.isAccessibilitySize { restore.padding(.top, 24) }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) { bottom }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: { Label("Close", systemImage: "xmark") }
                .glassCircle()
                .padding(16)
                .accessibilityIdentifier("close unlimited")
        }
        .interactiveDismissDisabled(isBuying)
        .sensoryFeedback(.success, trigger: unlimited.isBought) { _, isBought in isBought }
        .task { await unlimited.loadProduct() }
        .presentationDetents([.large])
    }

    private var reason: String {
        if unlimited.isBought { return "Add as many documents as you like. Thank you." }
        let free = Unlimited.freeDocuments
        if waiting > 0 {
            return "The first \(free) are free, and they’re used. " + (waiting == 1 ? "1 more file is ready to add." : "\(waiting) more files are ready to add.")
        }
        return documents.count < free ? "The first \(free) are free. You’ve used \(documents.count)." : "The first \(free) are free, and they’re used."
    }

    private var bottom: some View {
        VStack(spacing: 10) {
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .transition(.opacity)
            }
            Button(action: act) {
                ZStack {
                    // The price always shows whole.
                    Text(label)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(isBuying ? 0 : 1)
                    if isBuying { ProgressView().tint(.white) }
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(Color.dsTintFill)
            .disabled(isBuying || unlimited.step == .waiting || (unlimited.product == nil && !unlimited.isBought && !hasFailed))
            .accessibilityIdentifier("unlock")
            if !textSize.isAccessibilitySize { restore }
        }
        .padding(.horizontal, 28)
        .padding(.top, 12)
        .padding(.bottom, unlimited.isBought || textSize.isAccessibilitySize ? 16 : 0)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .animation(.snappy(duration: 0.25), value: unlimited.step)
    }

    @ViewBuilder private var restore: some View {
        if !unlimited.isBought {
            Button("Restore Purchase") { Task { await unlimited.restore() } }
                .font(.subheadline)
                .frame(minHeight: 44)
                .disabled(isBuying)
                .accessibilityIdentifier("restore purchase")
        }
    }

    private var hasFailed: Bool { if case .failed = unlimited.step { true } else { false } }

    private var message: String? {
        switch unlimited.step {
        case .failed(let message): message
        case .waiting: "Waiting for approval. Dossier unlocks by itself after that."
        case .ready, .buying: nil
        }
    }

    private var label: String {
        if unlimited.isBought { return waiting > 0 ? (waiting == 1 ? "Add 1 File" : "Add \(waiting) Files") : "Done" }
        if let product = unlimited.product { return "Unlock for \(product.displayPrice)" }
        return hasFailed ? "Try Again" : "Unlock"
    }

    private func act() {
        if unlimited.isBought { return dismiss() }
        Task {
            if unlimited.product == nil { await unlimited.loadProduct() } else { await unlimited.buy { try await purchase($0) } }
        }
    }
}

/// Shows the unlock screen over the whole app, and then adds the files that waited for it.
struct UnlimitedHost: ViewModifier {
    let incoming: IncomingFiles

    @State private var unlimited = Unlimited.shared
    @Environment(ImportCoordinator.self) private var importer
    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $unlimited.isOffered, onDismiss: finish) { UnlimitedView(waiting: importer.held.count) }
            .environment(unlimited)
            .task { unlimited.start() }
            .task(id: importer.held.count) {
                guard !importer.held.isEmpty else { return }
                // The sheet that you picked the files in has to close first.
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { unlimited.isOffered = true }
            }
    }

    private func finish() {
        let waiting = importer.held.count
        guard waiting > 0 else { return }
        let isAdded = unlimited.isUnlocked
        if isAdded {
            importer.addHeld(context: modelContext, preferPrivateCloud: Settings.usesPrivateCloud)
        } else {
            importer.dropHeld()
        }
        let files = waiting == 1 ? "1 file" : "\(waiting) files"
        withAnimation { incoming.notice = isAdded ? "Added \(files). Reading \(waiting == 1 ? "it" : "them") now." : "\(files) not added" }
    }
}

/// "4 of 5 free documents", under the folders. Only when you're close to the limit.
struct FreeDocumentsNote: View {
    @Environment(Unlimited.self) private var unlimited

    var body: some View {
        if !unlimited.isUnlocked { FreeDocumentsCount() }
    }
}

/// Counts the documents only while there is a limit.
private struct FreeDocumentsCount: View {
    @Environment(Unlimited.self) private var unlimited
    @Environment(\.dynamicTypeSize) private var textSize
    @Query(filter: Unlimited.counted) private var documents: [SourceDocument]

    var body: some View {
        if documents.count >= Unlimited.freeDocuments - 2 {
            let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
            Button { unlimited.isOffered = true } label: {
                layout {
                    Text("\(min(documents.count, Unlimited.freeDocuments)) of \(Unlimited.freeDocuments) free documents used")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Unlock more").fontWeight(.semibold).foregroundStyle(Color.dsTint)
                }
                .multilineTextAlignment(.leading)
                .font(.subheadline)
                .padding(.horizontal, 24)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("free documents")
        }
    }
}

/// Settings: what you have, and the way to the unlock screen.
struct UnlimitedSection: View {
    @Environment(Unlimited.self) private var unlimited
    @Query(filter: Unlimited.counted) private var documents: [SourceDocument]

    var body: some View {
        @Bindable var unlimited = unlimited
        Section {
            Button { unlimited.isOffered = true } label: {
                HStack {
                    TileRow(symbol: "square.stack.3d.up", badge: nil, title: "Dossier Unlimited", subtitle: subtitle)
                    Spacer(minLength: 8)
                    if !unlimited.isBought {
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .disabled(unlimited.isBought)
            .accessibilityIdentifier("settings unlimited")
            #if DEBUG
            Toggle("Use the free limit in this test build", isOn: $unlimited.hasLimit)
                .accessibilityIdentifier("use free limit")
            #endif
        }
    }

    private var subtitle: String {
        if unlimited.isBought { return "Unlocked for good. Thank you." }
        if !unlimited.hasLimit { return "Off in this test build" }
        return "\(min(documents.count, Unlimited.freeDocuments)) of \(Unlimited.freeDocuments) free documents used"
    }
}
