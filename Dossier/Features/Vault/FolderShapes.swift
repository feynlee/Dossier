import SwiftUI

/// The outline of a folder: a tab on the left, and the rest a little lower. The height is its own, so that a folder
/// can grow while it opens.
nonisolated struct FolderShape: Shape {
    var height: CGFloat

    /// Where the tab starts to slope down, and how far down it goes.
    static let tab: CGFloat = 146
    static let step: CGFloat = 14
    /// The round corners at the bottom.
    static let corner: CGFloat = 26

    var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path { path in
            let width = rect.width
            path.move(to: CGPoint(x: 0, y: 18))
            Self.addTop(to: &path, width: width, inset: 0)
            path.addLine(to: CGPoint(x: width, y: height - Self.corner))
            path.addCurve(
                to: CGPoint(x: width - Self.corner, y: height),
                control1: CGPoint(x: width, y: height - 10), control2: CGPoint(x: width - 10, y: height)
            )
            path.addLine(to: CGPoint(x: Self.corner, y: height))
            path.addCurve(to: CGPoint(x: 0, y: height - Self.corner), control1: CGPoint(x: 10, y: height), control2: CGPoint(x: 0, y: height - 10))
            path.closeSubpath()
        }
    }

    /// From the left side over the tab to the right side.
    static func addTop(to path: inout Path, width: CGFloat, inset: CGFloat) {
        let i = inset
        path.addCurve(to: CGPoint(x: 18, y: i), control1: CGPoint(x: i, y: 7 + i), control2: CGPoint(x: 7 + i, y: i))
        path.addLine(to: CGPoint(x: tab, y: i))
        path.addCurve(to: CGPoint(x: tab + 30, y: step + i), control1: CGPoint(x: tab + 14, y: i), control2: CGPoint(x: tab + 14, y: step + i))
        path.addLine(to: CGPoint(x: width - 20, y: step + i))
        path.addCurve(
            to: CGPoint(x: width - i, y: step + 20),
            control1: CGPoint(x: width - 8 - i, y: step + i), control2: CGPoint(x: width - i, y: step + 8 + i)
        )
    }
}

/// The light on a folder's top edge.
nonisolated struct FolderEdge: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 0.5, y: 18))
            FolderShape.addTop(to: &path, width: rect.width, inset: 0.5)
        }
    }
}

/// What you can see of the inside of a folder. While it's closed: everything in its outline, and the edges of the papers
/// that stick out on top. While it's open: everything below its tab, which only has the folder's color.
nonisolated struct FolderOpening: Shape {
    var height: CGFloat
    /// How far you see above the lower part of the outline.
    var lift: CGFloat

    static let closedLift: CGFloat = 40
    /// Below the tab's curve. Each view is cut on its own, so what scrolls away under the folder's name would show there
    /// as a thin line.
    static let openLift: CGFloat = -1

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(height, lift) }
        set { (height, lift) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        var path = FolderShape(height: height).path(in: rect)
        let top = FolderShape.step - lift
        guard lift >= 0 else { return path.intersection(Path(CGRect(x: 0, y: top, width: rect.width, height: height))) }
        path.addPath(Path(roundedRect: CGRect(x: 0, y: top, width: rect.width, height: lift + 60), cornerRadius: 20))
        return path
    }
}

/// The edges of up to three papers that stick out of a closed folder.
struct PaperEdges: View {
    let count: Int
    let metrics: VaultMetrics

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array((0..<min(count, 3)).reversed()), id: \.self) { index in
                let edge = PaperGrid.edge(index)
                BlankEdge(shadow: 5.5)
                    .frame(width: PaperGrid.edgeWidth(metrics), height: 60)
                    .rotationEffect(.degrees(edge.angle), anchor: .topLeading)
                    .offset(x: edge.x, y: edge.y)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Covers a paper that is in its closed folder, so its edge looks like the ones of `PaperEdges`. The page shows as the
/// paper comes out.
struct PaperCover: View {
    let isIn: Bool
    /// How much larger the paper is in the closed folder.
    let scale: CGFloat

    var body: some View {
        BlankEdge(scale: scale, shadow: 0)
            .opacity(isIn ? 1 : 0)
            .moves(with: isIn) { _ in isIn ? .easeIn(duration: 0.2).delay(0.1) : .easeOut(duration: 0.2) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// White paper with nothing on it.
private struct BlankEdge: View {
    /// It's drawn this much larger than its own size.
    var scale: CGFloat = 1
    /// As large as the one of a paper in an open folder that goes in. A cover has none: the paper has it already.
    let shadow: CGFloat

    /// In dark mode the edges of white paper are dimmer, so that they don't draw the eye.
    private static let paper = Color(light: 0xFFFFFF, dark: 0xB9BAC4)

    var body: some View {
        RoundedRectangle(cornerRadius: 7 / scale, style: .continuous)
            .fill(Self.paper.shadow(.drop(color: .black.opacity(shadow == 0 ? 0 : 0.18), radius: shadow, y: shadow / 3)))
            .strokeBorder(.black.opacity(0.16), lineWidth: 0.6 / scale)
    }
}

/// The top of an open folder, with its name on it. The papers come out from under it, and scroll away under it.
///
/// It's there from the first frame, in the color of the folder's front, and gets lighter as the front falls. So nothing
/// shows through while a folder opens or closes, and no paper lies behind the name.
struct FolderStrip: View {
    let style: CategoryStyle
    let isOpen: Bool
    let metrics: VaultMetrics

    /// How it changes color.
    private static func turn(_ isOpen: Bool) -> Animation { isOpen ? .easeOut(duration: 0.18) : .easeInOut(duration: 0.28) }
    /// The name on it changes color half way, and quickly: else both have the same color for a moment.
    static func nameTurn(_ isOpen: Bool) -> Animation { .linear(duration: 0.04).delay(isOpen ? 0.035 : 0.12) }

    var body: some View {
        let height = metrics.folderBar
        FolderShape(height: height + FolderShape.corner)
            .fill(isOpen ? style.soft : style.flap)
            .moves(with: isOpen) { _ in Self.turn(isOpen) }
            .frame(width: metrics.folderWidth, height: height)
            .mask {
                // It ends softly, right where the papers start.
                LinearGradient(stops: [.init(color: .black, location: 1 - 12 / height), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
