import Foundation
import LinedAssistant
import Observation

/// The explanation of one circled passage, as it is being written.
@Observable
final class Explanation {
    enum Phase: Equatable {
        case waiting
        case writing
        case finished(isTruncated: Bool)
        case failed(AssistantError)
    }

    private(set) var phase = Phase.waiting
    private(set) var text = ""

    /// Asks for the explanation and follows it to its end. Cancelling the task ends it.
    func run(with assistant: AssistantModel, pictures: () async -> PassagePictures?) async {
        guard let client = assistant.client else { return }
        phase = .waiting
        text = ""
        guard let pictures = await pictures() else {
            phase = .failed(.unavailable)
            return
        }
        do {
            for try await event in client.explain(region: pictures.region, page: pictures.page) {
                switch event {
                case .text(let piece):
                    text += piece
                    phase = .writing
                case .finished(let quota, let isTruncated):
                    assistant.quota = quota
                    phase = .finished(isTruncated: isTruncated)
                }
            }
        } catch let error as AssistantError {
            phase = .failed(error)
        } catch {
            // The card was closed.
        }
    }
}
