import SwiftUI

@main
struct LinedApp: App {
    @State private var environment = Result { try AppEnvironment() }
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            switch environment {
            case .success(let environment):
                LibraryRootView()
                    .environment(environment)
                    .environment(environment.library)
                    .environment(environment.assistant)
                    .environment(environment.backgroundReader)
                    .onChange(of: scenePhase == .background ? nil : environment.assistant.backgroundConnection, initial: true) { _, connection in
                        environment.backgroundReader.use(connection)
                    }
            case .failure(let error):
                ContentUnavailableView(
                    "Lined can't open your library",
                    systemImage: "exclamationmark.triangle",
                    description: Text(ErrorMessage.text(for: error))
                )
            }
        }
    }
}
