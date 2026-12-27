import SwiftUI
import TonariCore

/// A description with its pictures framed beside the text rather than in it.
/// A line runs from the frame to the gap in the text where the picture
/// belongs, and lights up with it under the pointer. Too narrow for two
/// columns, the pictures go back into the text.
struct IllustratedText<Picture: View>: View {
    let items: [WorkDescription.Item]
    /// By the picture's position among the description's.
    @ViewBuilder let picture: (Int) -> Picture

    @State private var isWide = true
    @State private var hovered: Int?

    private enum Part {
        case text([WorkDescription.Block])
        case picture(Int)
    }

    var body: some View {
        let layout = isWide ? AnyLayout(FigureLayout()) : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        layout {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                switch part {
                case .text(let blocks):
                    DescriptionText(blocks: blocks)
                case .picture(let index):
                    if isWide {
                        LeaderLine().stroke(lineStyle(index)).layoutValue(key: FigureRole.self, value: .leader)
                    }
                    picture(index)
                        .padding(isWide ? 7 : 0)
                        .overlay {
                            if isWide {
                                UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 10, bottomTrailingRadius: 10, topTrailingRadius: 10)
                                    .stroke(lineStyle(index))
                            }
                        }
                        .frame(maxWidth: FigureLayout.maxFigureWidth, alignment: .leading)
                        .onHover { hovered = $0 ? index : nil }
                        .layoutValue(key: FigureRole.self, value: .figure)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Bool.self) { $0.size.width >= 700 } action: { isWide = $0 }
    }

    private func lineStyle(_ index: Int) -> AnyShapeStyle {
        hovered == index ? AnyShapeStyle(Color.seal) : AnyShapeStyle(.tertiary)
    }

    private var parts: [Part] {
        var pictures = 0
        return items.map { item in
            switch item {
            case .text(let blocks): return .text(blocks)
            case .image:
                defer { pictures += 1 }
                return .picture(pictures)
            }
        }
    }
}

/// From the top left of its frame to the bottom right, going down halfway.
/// The frame is a point taller at either end, as one without any height
/// wouldn't be drawn.
nonisolated private struct LeaderLine: Shape {
    static let margin: CGFloat = 1
    static let radius: CGFloat = 8

    func path(in frame: CGRect) -> Path {
        let rect = frame.insetBy(dx: 0, dy: Self.margin)
        var path = Path()
        guard rect.height > 0 else {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            return path
        }
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.midX, y: rect.minY), tangent2End: CGPoint(x: rect.midX, y: rect.maxY), radius: Self.radius)
        path.addArc(tangent1End: CGPoint(x: rect.midX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: Self.radius)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return path
    }
}

nonisolated private enum FigureRole: LayoutValueKey {
    case text, leader, figure

    static let defaultValue = FigureRole.text
}

/// Text down the left. Each figure starts level with its gap in the text, or
/// under the figure above when that one reaches further down, and its leader
/// joins the two.
nonisolated private struct FigureLayout: Layout {
    static let maxFigureWidth: CGFloat = 454
    private static let gutter: CGFloat = 36
    private static let gap: CGFloat = 26

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: frames(subviews, width: width).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        let figureWidth = min(Self.maxFigureWidth, width * 0.42)
        let textWidth = width - figureWidth - Self.gutter
        // Where the text goes on, the gap's middle, and the next figure's top.
        var textTop: CGFloat = 0, anchor: CGFloat = 0, figureTop: CGFloat = 0
        return subviews.map { subview in
            switch subview[FigureRole.self] {
            case .text:
                let height = subview.sizeThatFits(ProposedViewSize(width: textWidth, height: nil)).height
                defer {
                    anchor = textTop + height + Self.gap / 2
                    textTop += height + Self.gap
                }
                return CGRect(x: 0, y: textTop, width: textWidth, height: height)
            case .leader:
                figureTop = max(figureTop, anchor)
                // Too short a way down for both bends goes straight across.
                let start = figureTop - anchor < 2 * LeaderLine.radius ? figureTop : anchor
                return CGRect(x: textWidth + 4, y: start, width: Self.gutter - 4, height: figureTop - start).insetBy(dx: 0, dy: -LeaderLine.margin)
            case .figure:
                let height = subview.sizeThatFits(ProposedViewSize(width: figureWidth, height: nil)).height
                defer { figureTop += height + 16 }
                return CGRect(x: textWidth + Self.gutter, y: figureTop, width: figureWidth, height: height)
            }
        }
    }
}
