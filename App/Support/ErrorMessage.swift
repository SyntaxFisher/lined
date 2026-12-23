import Foundation
import LinedAssistant
import LinedModel
import LinedRendering
import LinedStorage

/// Turns errors into sentences for the person using the app.
nonisolated enum ErrorMessage {
    static func text(for error: any Error) -> String {
        switch error {
        case PDFSourceError.passwordProtected:
            "This PDF is password-protected. Remove the password and import it again."
        case PDFSourceError.unreadable:
            "This file is not a readable PDF."
        case PDFSourceError.noPages:
            "This PDF has no pages."
        case LibraryError.emptyName:
            "A name can't be empty."
        case LibraryError.folderCannotContainItself:
            "A folder can't be moved into itself."
        case LibraryError.folderNotFound, LibraryError.notebookNotFound:
            "This item no longer exists."
        case StorageError.unsupportedFormatVersion:
            "This was saved by a newer version of Lined. Update the app to open it."
        case PDFExportError.cannotWrite:
            "The PDF can't be written. Check that there is free space on your iPad."
        case StorageError.corruptFile:
            "The file is damaged and can't be read."
        case AssistantError.unauthorized:
            "This access link doesn't work. Check that you have copied all of it."
        case AssistantError.quotaExceeded:
            "You have used up this month's AI."
        case AssistantError.busy:
            "Other answers are still being written. Try again in a moment."
        case AssistantError.declined:
            "The AI can't help with this."
        case AssistantError.tooLong:
            "This conversation has become too long. Circle the passage again to start a new one."
        case AssistantError.unavailable:
            "The AI can't be reached right now."
        case AssistantError.offline:
            "You are offline."
        default:
            error.localizedDescription
        }
    }
}
