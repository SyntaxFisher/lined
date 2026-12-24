import Foundation

/// What a page is about, written by the AI when it read the page in the background.
public struct PageSummary: Codable, Equatable, Sendable {
    /// Empty when there was nothing to say about the page.
    public let text: String
    /// When the page was as the AI saw it.
    public let readAt: Date
    /// Whether the page had ink then.
    public let includesInk: Bool

    public init(text: String, readAt: Date, includesInk: Bool) {
        self.text = text
        self.readAt = readAt
        self.includesInk = includesInk
    }

    /// Whether the page is still as it was read. Beneath the ink a page never changes.
    ///
    /// - Parameter inkChangedAt: When the page's ink was last saved, or `nil` for a page without ink.
    public func isCurrent(inkChangedAt: Date?) -> Bool {
        guard let inkChangedAt else { return !includesInk }
        // Dates are saved to the millisecond.
        return includesInk && inkChangedAt.timeIntervalSince(readAt) < 0.001
    }
}
