import Foundation
import SwiftUI

// The guide's drawings: Settings, a web form and a field in another app, drawn in shapes and text. Each shows
// one step of its loop, and only moves, scales and fades between steps. Every name and number in them is made up.

// MARK: A web form that fills

/// A form in Safari. A tap on Dossier's Fill button and a look at Face ID fill one field after another.
struct FormDrawing: View {
    static let size = CGSize(width: 340, height: 288)
    static let label = "Animation: on a web form, a tap on Dossier’s Fill button and then Face ID fill every field."

    let step: FormStep

    private struct Field {
        let label: String
        let value: String
        let x: CGFloat
        let y: CGFloat
        var width: CGFloat = 144
    }

    private static let fields = [
        Field(label: "Family name", value: "SAMPLE", x: 20, y: 84),
        Field(label: "Given names", value: "ALEX", x: 176, y: 84),
        Field(label: "Date of birth", value: "12 Aug 1990", x: 20, y: 136),
        Field(label: "Nationality", value: "Utopia", x: 176, y: 136),
        Field(label: "Passport number", value: "X0000000", x: 20, y: 188, width: 300),
    ]

    private var isFilled: Bool { step == .filled }

    var body: some View {
        ZStack(alignment: .topLeading) {
            page
            ForEach(Self.fields.indices, id: \.self) { fieldView(Self.fields[$0], order: $0) }
            fillBar.placed(38, 240, 264, 42)
            faceID.placed(134, 100, 72, 72)
            GuideFinger(
                point: step == .empty ? CGPoint(x: 264, y: 200) : CGPoint(x: 178, y: 262),
                isPressing: step == .pressFill,
                isShown: step == .reachFill || step == .pressFill
            )
        }
        .animation(.snappy(duration: 0.3), value: step)
    }

    private var page: some View {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
            .fill(Color(uiColor: .systemBackground))
            .overlay(alignment: .top) {
                Text("apply.example")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 180, height: 26)
                    .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                    .padding(.top, 12)
            }
            .overlay(alignment: .topLeading) {
                Text("Application")
                    .font(.system(size: 17, weight: .bold))
                    .offset(x: 20, y: 52)
            }
    }

    private func fieldView(_ field: Field, order: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(field.label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(uiColor: .tertiarySystemFill))
                .overlay { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.dsTintSoft).opacity(isFilled ? 1 : 0) }
                .overlay(alignment: .leading) {
                    Text(field.value)
                        .font(.system(size: 13, weight: .medium))
                        .padding(.leading, 10)
                        .opacity(isFilled ? 1 : 0)
                        .offset(y: isFilled ? 0 : 6)
                }
        }
        .placed(field.x, field.y, field.width, 46)
        .animation(.snappy(duration: 0.35).delay(Double(order) * 0.18), value: isFilled)
    }

    /// The bar that Dossier shows on a page, word for word as DossierSafari/content.js writes it: what one tap
    /// fills, then what it did, with Undo.
    private var fillBar: some View {
        ZStack {
            HStack(spacing: 9) {
                DossierMark().fill(.white).frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(FillBarText.offer(5)).font(.system(size: 14, weight: .semibold))
                    Text(FillBarText.includes("passport number")).font(.system(size: 10.5, weight: .medium)).opacity(0.86)
                }
                Spacer(minLength: 0)
                cross
            }
            .foregroundStyle(.white)
            .drawnBar(Color.dsTintFill)
            .opacity(isFilled ? 0 : 1)
            HStack(spacing: 9) {
                Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.green).frame(width: 20, height: 20)
                Text(FillBarText.done(5)).font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 0)
                Text(FillBarText.undo)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.dsTint)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Color.dsTintSoft, in: Capsule())
                cross.foregroundStyle(.secondary)
            }
            .drawnBar(Color(light: 0xFFFFFF, dark: 0x3A3A3C))
            .opacity(isFilled ? 1 : 0)
        }
        .lineLimit(1)
        .scaleEffect(step == .pressFill ? 0.94 : 1)
    }

    private var cross: some View {
        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).opacity(0.75).frame(width: 24, height: 42)
    }

    private var faceID: some View {
        Image(systemName: "faceid")
            .font(.system(size: 36))
            .foregroundStyle(Color.dsTint)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(light: 0xFFFFFF, dark: 0x3A3A3C), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
            .scaleEffect(step == .faceID ? 1 : 0.8)
            .opacity(step == .faceID ? 1 : 0)
    }
}

/// What Dossier's bar on a web page says. The page script writes the same words, which a test compares.
nonisolated enum FillBarText {
    static let undo = "Undo"
    static func offer(_ count: Int) -> String { "Fill \(count) fields" }
    static func includes(_ number: String) -> String { "Includes your \(number)" }
    static func done(_ count: Int) -> String { "Filled \(count) fields" }
}

private extension View {
    func drawnBar(_ color: Color) -> some View {
        padding(.leading, 15)
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(color, in: Capsule())
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
    }
}

// MARK: The Safari extension in Settings

/// Dossier's page in Settings › Apps › Safari › Extensions. A finger turns on Allow Extension, then taps All
/// Websites and picks Allow.
struct SafariSettingsDrawing: View {
    static let size = CGSize(width: 340, height: 318)
    static let label = "Animation of Dossier’s page in Settings: a finger turns on Allow Extension, then taps All Websites and picks Allow."

    let step: SafariStep

    private var showsChoices: Bool { [.choices, .reachAllow, .pressAllow].contains(step) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            DrawnPage(title: "Dossier")
            about.placed(14, 54, 312, 58)
            allowExtension.placed(14, 122, 312, 44)
            websites.placed(14, 176, 312, 66)
            choices.placed(198, 204, 128, 104)
            finger
        }
        .animation(.snappy(duration: 0.3), value: step)
    }

    private var about: some View {
        HStack(spacing: 10) {
            DossierIcon(size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text("Dossier")
                    .font(.system(size: 14, weight: .semibold))
                Text("Fill web forms with facts from your Dossier documents, after Face ID.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .drawnGroup()
    }

    private var allowExtension: some View {
        DrawnRow { Text("Allow Extension") } trailing: { DrawnSwitch(isOn: step.isExtensionOn) }
            .drawnGroup()
    }

    /// iOS shows where the extension may run only once it's on.
    private var websites: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Permissions")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 14)
                .frame(height: 17)
            DrawnRow {
                Text("All Websites")
            } trailing: {
                ZStack(alignment: .trailing) {
                    Text("Ask").opacity(step == .allowed ? 0 : 1)
                    Text("Allow").opacity(step == .allowed ? 1 : 0)
                }
                .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(height: 44)
            .drawnGroup()
        }
        .opacity(step.isExtensionOn ? 1 : 0)
        .offset(y: step.isExtensionOn ? 0 : -8)
    }

    private var choices: some View {
        VStack(spacing: 0) {
            ForEach(["Ask", "Deny", "Allow"], id: \.self) { choice in
                HStack(spacing: 8) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .opacity(choice == (step == .pressAllow ? "Allow" : "Ask") ? 1 : 0)
                    Text(choice)
                        .font(.system(size: 14))
                }
                .padding(.leading, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(Color(uiColor: .tertiarySystemFill).opacity(choice == "Allow" && step == .pressAllow ? 1 : 0))
            }
        }
        .padding(.vertical, 4)
        .background(Color(light: 0xFFFFFF, dark: 0x3A3A3C))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 14, y: 6)
        .scaleEffect(showsChoices ? 1 : 0.85, anchor: .topTrailing)
        .opacity(showsChoices ? 1 : 0)
    }

    private var finger: some View {
        let point = switch step {
        case .page: CGPoint(x: 214, y: 268)
        case .reachExtension, .pressExtension, .extensionOn: CGPoint(x: 284, y: 144)
        case .reachWebsites, .pressWebsites, .choices: CGPoint(x: 304, y: 220)
        case .reachAllow, .pressAllow, .allowed: CGPoint(x: 286, y: 288)
        }
        return GuideFinger(
            point: point,
            isPressing: [.pressExtension, .pressWebsites, .pressAllow].contains(step),
            isShown: ![.page, .extensionOn, .allowed].contains(step)
        )
    }
}

// MARK: AutoFill in Settings

/// Settings › General › AutoFill & Passwords. A finger turns on Dossier.
struct AutoFillSettingsDrawing: View {
    static let size = CGSize(width: 340, height: 230)
    static let label = "Animation of AutoFill & Passwords in Settings: a finger turns on Dossier under AutoFill from."

    let step: AutoFillStep

    var body: some View {
        ZStack(alignment: .topLeading) {
            DrawnPage(title: "AutoFill & Passwords")
            DrawnRow { Text("AutoFill Passwords and Passkeys").font(.system(size: 13)) } trailing: { DrawnSwitch(isOn: true) }
                .drawnGroup()
                .placed(14, 54, 312, 44)
            Text("AutoFill from:")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .offset(x: 28, y: 108)
            sources.placed(14, 128, 312, 88)
            GuideFinger(
                point: step == .page ? CGPoint(x: 214, y: 214) : CGPoint(x: 284, y: 194),
                isPressing: step == .pressDossier,
                isShown: step == .reachDossier || step == .pressDossier
            )
        }
        .animation(.snappy(duration: 0.3), value: step)
    }

    private var sources: some View {
        VStack(spacing: 0) {
            DrawnRow {
                Image(systemName: "key.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Color(uiColor: .systemGray), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text("Passwords")
            } trailing: {
                DrawnSwitch(isOn: true)
            }
            DrawnRow {
                DossierIcon(size: 26)
                Text("Dossier")
            } trailing: {
                DrawnSwitch(isOn: step == .on)
            }
        }
        .drawnGroup()
    }
}

// MARK: One field in any app

/// A field in another app. A finger touches and holds it, taps AutoFill and then Dossier, and picks the value.
struct InsertDrawing: View {
    static let size = CGSize(width: 340, height: 236)
    static let label = "Animation: a finger touches and holds a field, taps AutoFill, then Dossier, and picks a value. The value goes into the field."

    let step: InsertStep

    private var showsMenu: Bool { [.menu, .reachAutoFill, .pressAutoFill].contains(step) }
    private var showsApps: Bool { [.apps, .reachDossier, .pressDossier].contains(step) }
    private var showsValues: Bool { [.values, .pressValue].contains(step) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            DrawnPage(title: "Check in", background: Color(uiColor: .systemBackground))
            field.placed(20, 104, 300, 64)
            nextButton.placed(20, 184, 300, 34)
            menu(["Paste", "AutoFill"], pressed: step == .pressAutoFill ? "AutoFill" : nil)
                .modifier(PopUp(isShown: showsMenu))
                .placed(62, 60, 176, 40)
            menu(["Passwords", "Dossier"], pressed: step == .pressDossier ? "Dossier" : nil)
                .modifier(PopUp(isShown: showsApps))
                .placed(48, 60, 204, 40)
            values.placed(0, 76, 340, 160)
            finger
        }
        // Dossier's list slides up from below the page.
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .animation(.snappy(duration: 0.3), value: step)
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Passport number")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(uiColor: .tertiarySystemFill))
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.dsTint, lineWidth: 1.5)
                        .opacity(step == .field || step == .reachField ? 0 : 1)
                }
                .overlay(alignment: .leading) {
                    Text("X0000000")
                        .font(.system(size: 15, weight: .medium, design: .monospaced))
                        .padding(.leading, 12)
                        .opacity(step == .inserted ? 1 : 0)
                        .offset(y: step == .inserted ? 0 : 6)
                }
        }
    }

    /// The app's own button. Dossier never taps it.
    private var nextButton: some View {
        Text("Check in")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: .quaternarySystemFill), in: Capsule())
    }

    private func menu(_ items: [String], pressed: String?) -> some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
                Text(item)
                    .font(.system(size: 14))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(uiColor: .tertiarySystemFill).opacity(item == pressed ? 1 : 0))
            }
        }
        .background(Color(light: 0xFFFFFF, dark: 0x3A3A3C))
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.2), radius: 12, y: 5)
    }

    private var values: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                DossierIcon(size: 18)
                Text("Dossier").font(.system(size: 13, weight: .semibold))
            }
            .frame(height: 40)
            VStack(spacing: 0) {
                value("Passport number", "•••• 0000", isPressed: step == .pressValue)
                value("Given names", "ALEX", isPressed: false)
            }
            .background(Color(uiColor: .tertiarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 14)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 14)
        .offset(y: showsValues ? 0 : 190)
    }

    private func value(_ label: String, _ text: String, isPressed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(text).font(.system(size: 14, weight: .medium))
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 50)
        .background(Color(uiColor: .tertiarySystemFill).opacity(isPressed ? 1 : 0))
    }

    private var finger: some View {
        let point = switch step {
        case .field: CGPoint(x: 210, y: 210)
        case .reachField, .holdField, .menu: CGPoint(x: 130, y: 146)
        case .reachAutoFill, .pressAutoFill, .apps: CGPoint(x: 194, y: 90)
        case .reachDossier, .pressDossier: CGPoint(x: 201, y: 90)
        case .values, .pressValue, .inserted: CGPoint(x: 170, y: 141)
        }
        return GuideFinger(
            point: point,
            isPressing: [.holdField, .pressAutoFill, .pressDossier, .pressValue].contains(step),
            isShown: ![.field, .menu, .inserted].contains(step)
        )
    }
}

/// A menu that opens from its lower edge.
private struct PopUp: ViewModifier {
    let isShown: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(isShown ? 1 : 0.85, anchor: .bottom)
            .opacity(isShown ? 1 : 0)
    }
}
