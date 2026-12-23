import Foundation
import LinedLayout
import LinedModel
import Observation

/// What a double tap or a squeeze of Apple Pencil asks the tools to do.
enum PencilShortcut {
    case toggleEraser
    case toggleExplain
    case selectPreviousTool
    case toggleOptions
}

/// The tools of the notebook editor and the place of their bar, kept across launches.
@Observable
final class ToolBarModel {
    var settings: ToolSettings {
        didSet {
            if settings != oldValue {
                defaults.set(try? JSONEncoder().encode(settings), forKey: Preference.toolSettings)
            }
        }
    }

    var edge: DockEdge {
        didSet { defaults.set(edge.rawValue, forKey: Preference.toolBarEdge) }
    }

    /// Whether the reader wants the AI. Without it, its tool is missing.
    var offersAI = true {
        didSet {
            if !offersAI, settings.tool == .explain { settings.selectPreviousTool() }
        }
    }

    var tools: [DrawingTool] { DrawingTool.allCases.filter { $0 != .explain || offersAI } }

    /// Whether the bar shows the options of the selected tool.
    var isShowingOptions = false

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.data(forKey: Preference.toolSettings)
        settings = stored.flatMap { try? JSONDecoder().decode(ToolSettings.self, from: $0) } ?? ToolSettings()
        edge = defaults.string(forKey: Preference.toolBarEdge).flatMap(DockEdge.init) ?? .bottom
    }

    /// Selects a tool and shows its options. A tap on the tool that is already selected shows or hides them.
    func tap(_ tool: DrawingTool) {
        if tool == settings.tool {
            isShowingOptions = tool.hasOptions && !isShowingOptions
        } else {
            settings.select(tool)
            isShowingOptions = tool.hasOptions
        }
    }

    func perform(_ shortcut: PencilShortcut) {
        switch shortcut {
        case .toggleEraser: settings.toggleEraser()
        case .toggleExplain where offersAI: settings.toggleExplain()
        case .selectPreviousTool: settings.selectPreviousTool()
        case .toggleOptions, .toggleExplain: isShowingOptions = settings.tool.hasOptions && !isShowingOptions
        }
        isShowingOptions = isShowingOptions && settings.tool.hasOptions
    }
}

extension DrawingTool {
    var hasOptions: Bool { self == .pen || self == .eraser }
}
