import Foundation

/// Folders for files that the app hands to others or keeps for a while. The user may still be busy
/// with an earlier file when the next one is made, so each gets a folder of its own, and all of them
/// go when the app is launched the next time.
nonisolated enum TemporaryFolder {
    private static let root = FileManager.default.temporaryDirectory.appending(path: "Lined", directoryHint: .isDirectory)

    static func make() throws -> URL {
        let folder = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func removeAll() {
        try? FileManager.default.removeItem(at: root)
    }
}
