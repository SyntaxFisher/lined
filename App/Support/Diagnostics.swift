import CoreGraphics
import Foundation
import StoreKit

/// What happened in the last minute, kept in memory for a report that the tester of a build can
/// share. Builds from the App Store keep nothing and offer no report.
@MainActor
final class DiagnosticsLog {
    /// How far back the log reaches.
    static let window: TimeInterval = 60

    /// The log of this run of the app, or `nil` where diagnostics are off.
    private(set) static var shared: DiagnosticsLog?

    /// Turns diagnostics on in builds from Xcode and TestFlight.
    static func start() async {
        guard shared == nil, await isTestBuild() else { return }
        shared = DiagnosticsLog()
    }

    private static func isTestBuild() async -> Bool {
        #if DEBUG
        return true
        #else
        guard let transaction = try? await AppTransaction.shared else { return false }
        return transaction.unsafePayloadValue.environment != .production
        #endif
    }

    private struct Entry {
        let time: Date
        let line: Data
    }

    private struct Event<Details: Encodable>: Encodable {
        let time: Date
        let kind: String
        let details: Details
    }

    private var entries: [Entry] = []
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    private init() {}

    func record(_ kind: String, _ details: some Encodable) {
        let now = Date()
        forget(before: now)
        guard let line = try? encoder.encode(Event(time: now, kind: kind, details: details)) else { return }
        entries.append(Entry(time: now, line: line))
    }

    /// The events of the last minute, one JSON object per line.
    func lines() -> Data {
        forget(before: .now)
        return entries.reduce(into: Data()) { lines, entry in
            lines += entry.line
            lines += Data("\n".utf8)
        }
    }

    private func forget(before now: Date) {
        let start = now.addingTimeInterval(-Self.window)
        if let kept = entries.firstIndex(where: { $0.time >= start }) {
            entries.removeFirst(kept)
        } else {
            entries.removeAll()
        }
    }
}

/// A number kept to a few places, which is all a report needs and keeps it short.
struct Rounded: Encodable {
    let value: Double

    init(_ value: CGFloat, places: Int = 2) {
        let scale = pow(10, Double(places))
        self.value = (Double(value) * scale).rounded() / scale
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

extension CGPoint {
    var diagnostics: [Rounded] { [Rounded(x), Rounded(y)] }
}

extension CGRect {
    var diagnostics: [Rounded] { [Rounded(minX), Rounded(minY), Rounded(width), Rounded(height)] }
}
