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

/// What you can see of the inside of a folder: everything in its outline, and while it's closed also the edges of the
/// papers that stick out on top.
nonisolated struct FolderOpening: Shape {
    var height: CGFloat
    /// How far you see above the lower part of the outline.
    var lift: CGFloat

    static let closedLift: CGFloat = 40

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(height, lift) }
        set { (height, lift) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        var path = FolderShape(height: height).path(in: rect)
        let top = CGRect(x: 0, y: FolderShape.step - lift, width: rect.width, height: lift + 60)
        path.addPath(Path(roundedRect: top, cornerRadius: 20))
        return path
    }
}

/// The edges of up to three papers that stick out of a closed folder.
struct PaperEdges: View {
    let count: Int
    let metrics: VaultMetrics

    /// In dark mode the edges of white paper are dimmer, so that they don't draw the eye.
    private static let paper = Color(light: 0xFFFFFF, dark: 0xB9BAC4)

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array((0..<min(count, 3)).reversed()), id: \.self) { index in
                let edge = PaperGrid.edge(index)
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Self.paper)
                    .strokeBorder(.black.opacity(0.16), lineWidth: 0.6)
                    .frame(width: PaperGrid.edgeWidth(metrics), height: 60)
                    .rotationEffect(.degrees(edge.angle), anchor: .topLeading)
                    .offset(x: edge.x, y: edge.y)
            }
        }
        .accessibilityHidden(true)
    }
}
