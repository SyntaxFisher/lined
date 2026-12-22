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
        case .dark: CGColor(srgbRed: 0.067, green: 0.067, blue: 0.067, alpha: 1)
        }
    }

    /// The colour that black has on this paper, the same as black ink.
    var blackColor: CGColor {
        switch self {
        case .light: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        case .dark: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        }
    }

    /// The colour of lines, squares and dots, quieter than any ink.
    var rulingColor: CGColor {
        switch self {
        case .light: CGColor(srgbRed: 0.70, green: 0.76, blue: 0.84, alpha: 1)
        case .dark: CGColor(srgbRed: 0.18, green: 0.18, blue: 0.18, alpha: 1)
        }
    }
}

extension Page {
    /// How the page looks where paper has the given appearance. A page of a black-and-white PDF looks
    /// like paper; any other PDF page keeps its own colours and is always light.
    public func paperAppearance(in appearance: PaperAppearance, pdfSource: (PDFSource.ID) -> PDFDocumentSource?) -> PaperAppearance {
        switch background {
        case .paper: appearance
        case .pdf(let source, _): pdfSource(source)?.isBlackAndWhite == true ? appearance : .light
        }
    }
}
