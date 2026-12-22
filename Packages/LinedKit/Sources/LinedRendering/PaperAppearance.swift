import CoreGraphics
import LinedModel

/// How paper looks on the screen. Only the view of a page changes with it: what is stored and
/// exported is always the page on light paper.
public enum PaperAppearance: Hashable, Sendable {
    case light
    case dark

    /// The colour of the sheet itself.
    public var paperColor: CGColor {
        switch self {
        case .light: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        case .dark: CGColor(srgbRed: 0.106, green: 0.114, blue: 0.133, alpha: 1)
        }
    }

    /// The colour of lines, squares and dots, quieter than any ink.
    var rulingColor: CGColor {
        switch self {
        case .light: CGColor(srgbRed: 0.70, green: 0.76, blue: 0.84, alpha: 1)
        case .dark: CGColor(srgbRed: 0.24, green: 0.285, blue: 0.355, alpha: 1)
        }
    }
}

extension Page {
    /// How the page looks where paper has the given appearance. A PDF page keeps its own colours and
    /// is always light.
    public func paperAppearance(in appearance: PaperAppearance) -> PaperAppearance {
        switch background {
        case .paper: appearance
        case .pdf: .light
        }
    }
}
