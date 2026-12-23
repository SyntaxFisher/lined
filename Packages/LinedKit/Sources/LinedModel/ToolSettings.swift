/// A tool for working on a page.
public enum DrawingTool: String, Codable, CaseIterable, Sendable {
    case pen
    case eraser
    case lasso
    /// Circles a passage that the AI explains. It leaves no ink.
    case explain
}

/// A colour of ink. It is stored as it looks on light paper; where paper is dark, only the view of it changes.
public enum InkColor: String, Codable, CaseIterable, Sendable {
    case black, gray, blue, green, orange, red, purple, brown

    /// Red, green and blue in sRGB, each from 0 to 1.
    public var components: (red: Double, green: Double, blue: Double) {
        switch self {
        case .black: (0, 0, 0)
        case .gray: (0.45, 0.45, 0.48)
        case .blue: (0.04, 0.33, 0.80)
        case .green: (0.11, 0.55, 0.26)
        case .orange: (0.94, 0.49, 0.03)
        case .red: (0.83, 0.14, 0.14)
        case .purple: (0.50, 0.26, 0.76)
        case .brown: (0.50, 0.33, 0.20)
        }
    }
}

/// One of the three line widths a writing tool offers.
public enum StrokeWidth: String, Codable, CaseIterable, Sendable {
    case fine
    case medium
    case bold
}

/// The tool in use and how each tool is set up.
public struct ToolSettings: Codable, Equatable, Sendable {
    public private(set) var tool = DrawingTool.pen
    /// The tool used before the one in use. Explaining is a detour that this does not record.
    public private(set) var previousTool = DrawingTool.eraser
    /// The tool to go on with after explaining, while the explain tool is in use.
    private var toolBeforeExplaining: DrawingTool?

    public var penColor = InkColor.black
    public var penWidth = StrokeWidth.medium
    public var eraserWidth = StrokeWidth.fine
    /// Whether the eraser hands over to the tool used before it once it has erased something.
    public var returnsAfterErasing = true

    public init() {}

    public mutating func select(_ newTool: DrawingTool) {
        guard newTool != tool else { return }
        let toolBefore = toolBeforeExplaining ?? tool
        toolBeforeExplaining = newTool == .explain ? tool : nil
        if newTool != .explain, newTool != toolBefore {
            previousTool = toolBefore
        }
        tool = newTool
    }

    public mutating func selectPreviousTool() {
        select(toolBeforeExplaining ?? previousTool)
    }

    /// Switches between the explain tool and the tool used before it.
    public mutating func toggleExplain() {
        select(tool == .explain ? toolBeforeExplaining ?? .pen : .explain)
    }

    /// Switches between the eraser and the tool used before it.
    public mutating func toggleEraser() {
        select(tool == .eraser ? toolBeforeEraser : .eraser)
    }

    /// Hands over to the tool used before the eraser, if the eraser is set up to do so.
    public mutating func finishErasing() {
        if tool == .eraser, returnsAfterErasing {
            select(toolBeforeEraser)
        }
    }

    private var toolBeforeEraser: DrawingTool {
        previousTool == .eraser ? .pen : previousTool
    }

    /// The width of the pen's even line in page points. Each width is about 1.6 times the one below it.
    public var penLineWidth: Double {
        switch penWidth {
        case .fine: 0.31
        case .medium: 0.5
        case .bold: 0.8
        }
    }

    /// The eraser's diameter in screen points. It erases as much of the screen at any zoom.
    public var eraserDiameter: Double {
        switch eraserWidth {
        case .fine: 20
        case .medium: 40
        case .bold: 80
        }
    }
}
