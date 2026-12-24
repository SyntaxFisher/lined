import Foundation
import LinedAssistant
import Observation

/// The app's access to the AI: whether the reader wants it, the backend it is connected to and what is
/// left of the month there.
@Observable
final class AssistantModel {
    /// Whether the reader wants the AI, or `nil` until they have chosen. Without a yes, nothing in the
    /// app offers it and nothing is sent.
    var isWanted: Bool? {
        didSet { defaults.set(isWanted, forKey: Preference.usesAI) }
    }

    /// Whether the AI may also work when nobody has asked it anything, which sends it all notebooks.
    var worksInBackground: Bool {
        didSet { defaults.set(worksInBackground, forKey: Preference.usesAIInBackground) }
    }

    private(set) var connection: BackendConnection?
    private(set) var quota: Quota?

    @ObservationIgnored private let keychain: Keychain
    @ObservationIgnored private let defaults: UserDefaults

    init(keychain: Keychain = Keychain(account: "backend"), defaults: UserDefaults = .standard) {
        self.keychain = keychain
        self.defaults = defaults
        isWanted = defaults.object(forKey: Preference.usesAI) as? Bool
        worksInBackground = defaults.bool(forKey: Preference.usesAIInBackground)
        connection = keychain.read().flatMap(BackendConnection.init)
    }

    var client: AssistantClient? {
        isWanted == true ? connection.map { AssistantClient(connection: $0) } : nil
    }

    /// The connection for work in the background, if the reader allows any.
    var backgroundConnection: BackendConnection? {
        isWanted == true && worksInBackground ? connection : nil
    }

    /// Connects to the backend of an access link once it has answered.
    func connect(with accessLink: String) async throws {
        guard let connection = BackendConnection(accessLink: accessLink) else { throw AssistantError.unauthorized }
        quota = try await AssistantClient(connection: connection).quota()
        keychain.write(connection.accessLink)
        self.connection = connection
    }

    func refreshQuota() async {
        if let quota = try? await client?.quota() {
            self.quota = quota
        }
    }

    func disconnect() {
        keychain.write(nil)
        connection = nil
        quota = nil
    }
}
