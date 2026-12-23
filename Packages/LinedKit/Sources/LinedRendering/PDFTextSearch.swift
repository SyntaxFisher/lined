import Foundation
import PDFKit

/// A page whose printed text holds what was searched for.
public struct PDFTextMatch: Equatable, Sendable {
    /// Zero-based.
    public let pageIndex: Int
    /// The text around the first place it was found, on one line.
    public let excerpt: String
}

extension PDFDocumentSource {
    /// Finds pages by their printed text. Case, accents and line breaks make no difference.
    ///
    /// Pages that hold the whole query come first, then those that hold all of its words.
    @concurrent
    public func pages(containing query: String) async -> [PDFTextMatch] {
        let query = Self.onOneLine(query)
        // PDFKit works on one thread at a time, so each search reads the file on its own.
        guard !query.isEmpty, let document = PDFDocument(url: url), !document.isLocked || document.unlock(withPassword: "") else { return [] }
        let words = query.split(separator: " ")
        var whole: [PDFTextMatch] = []
        var scattered: [PDFTextMatch] = []
        for index in 0..<document.pageCount {
            if Task.isCancelled { return [] }
            autoreleasepool {
                let text = Self.onOneLine(document.page(at: index)?.string ?? "")
                if let range = Self.range(of: query, in: text) {
                    whole.append(PDFTextMatch(pageIndex: index, excerpt: Self.excerpt(of: text, around: range)))
                } else if words.count > 1, let range = Self.range(of: words[0], in: text),
                          words.dropFirst().allSatisfy({ Self.range(of: $0, in: text) != nil }) {
                    scattered.append(PDFTextMatch(pageIndex: index, excerpt: Self.excerpt(of: text, around: range)))
                }
            }
        }
        return whole + scattered
    }

    private static func onOneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func range(of part: some StringProtocol, in text: String) -> Range<String.Index>? {
        text.range(of: part, options: [.caseInsensitive, .diacriticInsensitive])
    }

    private static func excerpt(of text: String, around range: Range<String.Index>) -> String {
        let reach = 120
        let start = text.index(range.lowerBound, offsetBy: -reach, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: reach, limitedBy: text.endIndex) ?? text.endIndex
        return (start > text.startIndex ? "…" : "") + text[start..<end] + (end < text.endIndex ? "…" : "")
    }
}
