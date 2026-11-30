import LinedLayout
import LinedModel
import SwiftUI

/// The tools, floating over the pages. The bar can be dragged to any edge of the canvas and lays
/// itself out along that edge, already while it is dragged close to one. A tap on the selected tool
/// unfolds its options inside the bar.
struct FloatingToolBar: View {
    @Bindable var model: ToolBarModel

    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.colorScheme) private var colorScheme
    @State private var drag: Drag?
    @State private var barSize = CGSize.zero

    /// A drag of the bar: where the finger is in the container, and where the bar's middle is from there.
    private struct Drag {
        var finger: CGPoint
        var toMiddle: CGSize
    }

    private static let margin: CGFloat = 12
    private static let cornerRadius: CGFloat = 28
    private static let coordinateSpace = "FloatingToolBar"
    /// Below this width a bar at the top or bottom puts the options in rows above the tools.
    private static let compactWidth: CGFloat = 760
    /// A bar dragged this close to an edge lays itself out along it.
    private static let turningReach: CGFloat = 110

    var body: some View {
        GeometryReader { container in
            bar(isCompact: container.size.width < Self.compactWidth)
                .onGeometryChange(for: CGSize.self, of: \.size) { barSize = $0 }
                .offset(dragOffset(in: container.size))
                .highPriorityGesture(dragGesture(in: container.size))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: model.edge.alignment)
                .padding(Self.margin)
        }
        .coordinateSpace(.named(Self.coordinateSpace))
    }

    private func bar(isCompact: Bool) -> some View {
        let showsOptions = model.isShowingOptions && model.settings.tool.hasOptions
        let isRow = model.edge.isHorizontal && !isCompact
        let stack = isRow ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 10))
        let optionsComeFirst = model.edge == .bottom && !isRow

        return stack {
            if showsOptions, optionsComeFirst {
                options
                ToolBarSeparator(isAcross: true)
            }
            ToolButtons(model: model)
            if showsOptions, !optionsComeFirst {
                ToolBarSeparator(isAcross: !isRow)
                options
            }
        }
        .padding(8)
        .fixedSize()
        .glassEffect(.regular.tint(glassTint), in: .rect(cornerRadius: Self.cornerRadius))
        // Glass alone has no edge on white paper.
        .overlay {
            RoundedRectangle(cornerRadius: Self.cornerRadius)
                .strokeBorder(.primary.opacity(0.1), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: showsOptions)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: model.settings.tool)
    }

    /// The bar floats over paper, which stays light. Dark glass on its own turns grey there, so in
    /// dark mode it is darkened until light icons stand out on it.
    private var glassTint: Color? {
        colorScheme == .dark ? Color.black.opacity(0.6) : nil
    }

    private var options: some View {
        ToolOptions(settings: $model.settings, isColumn: !model.edge.isHorizontal)
            .transition(.opacity.combined(with: .scale(scale: 0.92)))
    }

    /// Where the bar's middle is when it rests at an edge, in the container.
    private func restingMiddle(at edge: DockEdge, in size: CGSize) -> CGPoint {
        let inset = CGSize(width: Self.margin + barSize.width / 2, height: Self.margin + barSize.height / 2)
        let isLeft = (edge == .leading) == (layoutDirection == .leftToRight)
        switch edge {
        case .top: return CGPoint(x: size.width / 2, y: inset.height)
        case .bottom: return CGPoint(x: size.width / 2, y: size.height - inset.height)
        case .leading, .trailing: return CGPoint(x: isLeft ? inset.width : size.width - inset.width, y: size.height / 2)
        }
    }

    private func dragOffset(in size: CGSize) -> CGSize {
        guard let drag else { return .zero }
        let resting = restingMiddle(at: model.edge, in: size)
        return CGSize(
            width: drag.finger.x + drag.toMiddle.width - resting.x,
            height: drag.finger.y + drag.toMiddle.height - resting.y
        )
    }

    /// A point of the container with `x` measured from the leading edge.
    private func fromLeading(_ point: CGPoint, in size: CGSize) -> CGPoint {
        layoutDirection == .rightToLeft ? CGPoint(x: size.width - point.x, y: point.y) : point
    }

    private func dragGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named(Self.coordinateSpace))
            .onChanged { value in
                guard var dragged = drag else {
                    let resting = restingMiddle(at: model.edge, in: size)
                    drag = Drag(
                        finger: value.location,
                        toMiddle: CGSize(width: resting.x - value.startLocation.x, height: resting.y - value.startLocation.y)
                    )
                    return
                }
                dragged.finger = value.location
                let near = DockEdge.nearest(to: fromLeading(value.location, in: size), in: size, within: Self.turningReach)
                guard let near, near != model.edge else {
                    drag = dragged
                    return
                }
                // A bar that turns keeps the finger at the same place along its length.
                if near.isHorizontal != model.edge.isHorizontal {
                    dragged.toMiddle = CGSize(width: dragged.toMiddle.height, height: dragged.toMiddle.width)
                }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                    model.edge = near
                    drag = dragged
                }
            }
            .onEnded { value in
                withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                    model.edge = DockEdge.nearest(to: fromLeading(value.predictedEndLocation, in: size), in: size)
                    drag = nil
                }
            }
    }
}

private struct ToolButtons: View {
    let model: ToolBarModel

    var body: some View {
        let stack = model.edge.isHorizontal ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 6))
        stack {
            ForEach(DrawingTool.allCases, id: \.self) { tool in
                Button {
                    model.tap(tool)
                } label: {
                    ToolBarIcon(systemName: tool.symbolName, isSelected: tool == model.settings.tool)
                        .overlay(alignment: .bottom) {
                            if tool == .pen, model.settings.tool == .pen {
                                Capsule()
                                    .fill(Color(model.settings.penColor))
                                    .strokeBorder(.white.opacity(0.9), lineWidth: 1)
                                    .frame(width: 16, height: 5)
                                    .offset(y: -4)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tool.displayName)
                .accessibilityAddTraits(tool == model.settings.tool ? .isSelected : [])
                .accessibilityHint(tool == model.settings.tool && tool.hasOptions ? "Shows or hides the options" : "")
            }
        }
    }
}

/// A round button face of the tool bar, filled while its choice is the selected one.
struct ToolBarIcon: View {
    let systemName: String
    let isSelected: Bool

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 18.5, weight: .medium))
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .frame(width: 44, height: 44)
            .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: .circle)
            .contentShape(.circle)
    }
}

/// A hairline between two groups of the tool bar.
struct ToolBarSeparator: View {
    /// Whether the line runs across the bar's width, between groups stacked on top of each other.
    let isAcross: Bool

    var body: some View {
        Rectangle()
            .fill(.separator)
            .frame(width: isAcross ? 28 : 1, height: isAcross ? 1 : 28)
    }
}

extension Color {
    init(_ color: InkColor) {
        let (red, green, blue) = color.components
        self.init(.sRGB, red: red, green: green, blue: blue)
    }
}

extension DockEdge {
    var alignment: Alignment {
        switch self {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        }
    }
}

extension DrawingTool {
    var displayName: LocalizedStringKey {
        switch self {
        case .pen: "Pen"
        case .eraser: "Eraser"
        case .lasso: "Lasso"
        }
    }

    var symbolName: String {
        switch self {
        case .pen: "scribble.variable"
        case .eraser: "eraser"
        case .lasso: "lasso"
        }
    }
}
