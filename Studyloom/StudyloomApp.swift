import SwiftUI

@main
struct StudyloomApp: App {
    @StateObject private var library = Library()
    @StateObject private var toolchains = ToolchainSettings()

    var body: some Scene {
        WindowGroup {
            StudyloomWindow(library: library)
                .environmentObject(toolchains)
                .frame(minWidth: 920, minHeight: 640)
                .preferredColorScheme(.light)
                .tint(Theme.ink)
                .toolbarBackground(.hidden, for: .windowToolbar)
                .task { await toolchains.refresh() }
        }
        .defaultSize(width: 1220, height: 880)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)

        Settings {
            ToolchainSettingsView(settings: toolchains)
        }
    }
}
