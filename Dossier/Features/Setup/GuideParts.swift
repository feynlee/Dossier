import Foundation
import SwiftUI

// MARK: Playing a drawing

/// Plays a drawing on its stage, with the captions for the step that shows. It starts from the beginning each
/// time it comes on screen and stops while it's off screen. With Reduce Motion it shows the still pictures one
/// after another instead.
struct GuidePlayer<Step: GuideStep, Drawing: View, Captions: View>: View {
    let loop: GuideLoop<Step>
    let size: CGSize
    /// What happens in the drawing, for VoiceOver.
    let label: String
    @ViewBuilder let drawing: (Step) -> Drawing
    @ViewBuilder let captions: (Step) -> Captions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var start = Date.now
    @State private var isOnScreen = true
    @State private var isScrolledIn = true

    private var isPlaying: Bool { isOnScreen && isScrolledIn && scenePhase == .active }

    var body: some View {
        let playing = reduceMotion ? loop.stills : loop
        // Dossier has a TimelineView of its own.
        SwiftUI.TimelineView(GuideSchedule(loop: playing, start: start, isPaused: !isPlaying)) { timeline in
            let moment = playing.moment(after: timeline.date.timeIntervalSince(start))
            VStack(spacing: 20) {
                stage(moment)
                captions(moment.step)
            }
        }
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        .onChange(of: isPlaying) { if isPlaying { start = .now } }
        .onChange(of: loop) { start = .now }
    }

    private func stage(_ moment: GuideLoop<Step>.Moment) -> some View {
        // Each round is a new picture, so a switch never looks as if it turns itself off again.
        let picture = GuidePicture(start: start, number: reduceMotion ? moment.count : moment.round)
        return GuideStage(size: size, label: label) {
            ZStack {
                ForEach([picture], id: \.self) { picture in
                    drawing(moment.step)
                        .transition(FadeOver())
                        .zIndex(picture.order)
                }
            }
            .animation(.easeInOut(duration: 0.35), value: picture)
        }
        .onScrollVisibilityChange(threshold: 0.2) { isScrolledIn = $0 }
    }
}

/// Updates a drawing only when its step changes, so nothing runs in between.
nonisolated private struct GuideSchedule<Step: GuideStep>: TimelineSchedule {
    let loop: GuideLoop<Step>
    let start: Date
    let isPaused: Bool

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> GuideLoop<Step>.Changes {
        // Low frequency is the dimmed Always On display.
        loop.changes(startedAt: start, from: startDate, isPaused: isPaused || mode == .lowFrequency)
    }
}

/// One round of a loop, or one still.
nonisolated private struct GuidePicture: Hashable {
    let start: Date
    let number: Int

    /// Later pictures lie on top.
    var order: Double { start.timeIntervalSinceReferenceDate + Double(number) }
}

/// The next picture fades in over the last one, which stays solid until it's covered. In a plain crossfade the
/// stage would show through both of them halfway.
private struct FadeOver: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase == .willAppear ? 0 : 1)
            // Something has to change, or the last picture would go at once.
            .offset(y: phase == .didDisappear ? 0.01 : 0)
    }
}

/// The tinted stage behind a drawing. A drawing has one size and is scaled to the width there is, so its parts
/// stay where the finger goes.
private struct GuideStage<Drawing: View>: View {
    let size: CGSize
    let label: String
    @ViewBuilder let drawing: Drawing

    var body: some View {
        Color.clear
            .aspectRatio(size.width / size.height, contentMode: .fit)
            .frame(maxWidth: size.width)
            .overlay {
                GeometryReader { proxy in
                    drawing
                        .frame(width: size.width, height: size.height)
                        .scaleEffect(proxy.size.width / size.width, anchor: .topLeading)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(Color.dsTintSoft, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isImage)
    }
}

// MARK: Captions

/// A numbered step below a drawing. The one that shows in the drawing is lit, and the ones before it have a
/// check.
struct GuideCaption: View {
    let number: Int
    let text: String
    let progress: CaptionProgress

    var body: some View {
        Label {
            Text(text)
                .foregroundStyle(progress == .waiting ? .secondary : .primary)
        } icon: {
            Image(systemName: progress == .done ? "checkmark.circle.fill" : "\(number).circle.fill")
                .foregroundStyle(progress == .waiting ? Color(uiColor: .tertiaryLabel) : .dsTint)
                .contentTransition(.opacity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeInOut(duration: 0.25), value: progress)
        // The same words whatever the drawing shows, so VoiceOver doesn't change them as you listen.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(number): \(text)")
    }
}

/// The check at the end of a step. It pops up over the drawing once.
struct GuideCheck: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 34, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 80, height: 80)
            .background(Color.dsTintFill, in: Circle())
            .background {
                Circle()
                    .stroke(Color.dsTint, lineWidth: 3)
                    .scaleEffect(isShown ? 1.7 : 1)
                    .opacity(isShown || reduceMotion ? 0 : 1)
            }
            .scaleEffect(isShown || reduceMotion ? 1 : 0.4)
            .opacity(isShown ? 1 : 0)
            .onAppear {
                withAnimation(.spring(duration: 0.55, bounce: 0.4).delay(0.25)) { isShown = true }
            }
            .accessibilityHidden(true)
    }
}

// MARK: Parts of a drawing

extension View {
    /// Puts a part at a fixed place in a drawing, which is a ZStack aligned to its top left corner.
    func placed(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> some View {
        frame(width: width, height: height).offset(x: x, y: y)
    }
}

/// The finger: a soft dot that moves to a point and gets smaller while it presses.
struct GuideFinger: View {
    let point: CGPoint
    let isPressing: Bool
    let isShown: Bool

    private let size: CGFloat = 36

    var body: some View {
        Circle()
            .fill(Color.dsTint.opacity(0.28))
            .overlay { Circle().strokeBorder(Color.dsTint.opacity(0.65), lineWidth: 1.5) }
            // The white ring is what shows on a button in Dossier's own color.
            .overlay { Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1.5).padding(-1.5) }
            .frame(width: size, height: size)
            .scaleEffect(isPressing ? 0.72 : 1)
            .animation(.easeOut(duration: 0.15), value: isPressing)
            .offset(x: point.x - size / 2, y: point.y - size / 2)
            .animation(.smooth(duration: 0.5), value: point)
            .opacity(isShown ? 1 : 0)
            .animation(.easeOut(duration: 0.25), value: isShown)
    }
}

/// A page of Settings, or of another app: its background, its back button and its title.
struct DrawnPage: View {
    let title: String
    var background = Color(uiColor: .systemGroupedBackground)

    var body: some View {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
            .fill(background)
            .overlay(alignment: .topLeading) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                    .padding(10)
            }
            .overlay(alignment: .top) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(height: 30)
                    .padding(.top, 10)
            }
    }
}

/// A rounded group in Settings, with one row: what it says, and what is at its end.
struct DrawnRow<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            leading
            Spacer(minLength: 0)
            trailing
        }
        .font(.system(size: 14))
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    /// The background of a group of rows in Settings.
    func drawnGroup() -> some View {
        background(Color.dsSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// A switch, on or off.
struct DrawnSwitch: View {
    let isOn: Bool

    var body: some View {
        Capsule()
            .fill(Color(uiColor: .systemFill))
            .overlay { Capsule().fill(Color(uiColor: .systemGreen)).opacity(isOn ? 1 : 0) }
            .overlay {
                Capsule()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.15), radius: 1.5, y: 0.5)
                    .frame(width: 32, height: 22)
                    .offset(x: isOn ? 10 : -10)
            }
            .frame(width: 56, height: 26)
    }
}

/// Dossier's icon: a letter D with a keyhole. Drawn, so it's sharp at any size.
struct DossierIcon: View {
    let size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(Color(light: 0x4B45C6, dark: 0x4B45C6))
            .overlay { DossierMark().fill(.white) }
            .frame(width: size, height: size)
    }
}

/// The letter in Dossier's icon, in parts of the icon's side.
struct DossierMark: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        let radius = 0.31 * rect.width

        var letter = Path()
        letter.move(to: point(0.246, 0.188))
        letter.addLine(to: point(0.483, 0.188))
        letter.addArc(center: point(0.483, 0.498), radius: radius, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
        letter.addLine(to: point(0.246, 0.808))
        letter.closeSubpath()

        let hole = 0.09 * rect.width
        let center = point(0.5, 0.406)
        let top = Path(ellipseIn: CGRect(x: center.x - hole, y: center.y - hole, width: hole * 2, height: hole * 2))
        var foot = Path()
        foot.addLines([point(0.457, 0.44), point(0.543, 0.44), point(0.578, 0.68), point(0.426, 0.68)])
        foot.closeSubpath()

        return letter.subtracting(top.union(foot))
    }
}
