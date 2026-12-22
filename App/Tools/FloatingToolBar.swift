import LinedLayout
import LinedModel
import LinedRendering
import SwiftUI

/// The tools, floating over the pages. The bar can be dragged to any edge of the canvas and lays
/// itself out along that edge. A tap on the selected tool unfolds its options inside the bar.
struct FloatingToolBar: View {
    @Bindable var model: ToolBarModel
    /// The paper of the page in view, on which the pen's colours show.
    let paper: PaperAppearance

    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.colorScheme) private var colorScheme
    @State private var dragOffset = CGSize.zero

    private static let margin: CGFloat = 12
    private static let cornerRadius: CGFloat = 28
    private static let coordinateSpace = "FloatingToolBar"
    /// Below this width a bar at the top or bottom puts the options in rows above the tools.
    private static let compactWidth: CGFloat = 760

    var body: some View {
        GeometryReader { container in
            bar(isCompact: container.size.width < Self.compactWidth)
                .offset(dragOffset)
                .highPriorityGesture(drag(in: container.size))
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
            ToolButtons(model: model, paper: paper)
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

    /// The bar can float over light pages of a PDF in dark mode as well. Dark glass on its own turns
    /// grey there, so it is darkened until light icons stand out on it.
    private var glassTint: Color? {
        colorScheme == .dark ? Color.black.opacity(0.6) : nil
    }

    private var options: some View {
        ToolOptions(settings: $model.settings, paper: paper, isColumn: !model.edge.isHorizontal)
            .transition(.opacity.combined(with: .scale(scale: 0.92)))
    }

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named(Self.coordinateSpace))
            .onChanged { dragOffset = $0.translation }
            .onEnded { value in
                var drop = value.predictedEndLocation
                if layoutDirection == .rightToLeft {
                    drop.x = size.width - drop.x
                }
                withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                    model.edge = DockEdge.nearest(to: drop, in: size)
                    dragOffset = .zero
                }
            }
    }
}

private struct ToolButtons: View {
    let model: ToolBarModel
    let paper: PaperAppearance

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
                                    .fill(Color(uiColor: model.settings.penColor.uiColor(on: paper)))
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
        case .explain: "Circle to Explain"
        }
    }

    var symbolName: String {
        switch self {
        case .pen: "scribble.variable"
        case .eraser: "eraser"
        case .lasso: "lasso"
        case .explain: "sparkles"
        }
    }
}
