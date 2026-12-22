import Foundation
import LinedAssistant
import Observation

/// The app's access to the AI: the backend it is connected to and what is left of the month there.
@Observable
final class AssistantModel {
    private(set) var connection: BackendConnection?
    var quota: Quota?

    @ObservationIgnored private let keychain: Keychain

    init(keychain: Keychain = Keychain(account: "backend")) {
        self.keychain = keychain
        connection = keychain.read().flatMap(BackendConnection.init)
    }

    var client: AssistantClient? { connection.map { AssistantClient(connection: $0) } }

    /// Connects to the backend of an access link once it has answered.
    func connect(with accessLink: String) async throws {
        guard let connection = BackendConnection(accessLink: accessLink) else { throw AssistantError.unauthorized }
        quota = try await AssistantClient(connection: connection).quota()
        keychain.write(connection.accessLink)
        self.connection = connection
    }

    func disconnect() {
        keychain.write(nil)
        connection = nil
        quota = nil
    }
}
