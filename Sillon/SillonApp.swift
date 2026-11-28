import SwiftUI

@main
struct SillonApp: App {
    @State private var library: Library
    @State private var player: PlayerEngine
    @State private var downloads: DownloadManager
    @State private var ui = UIState()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let library = Library()
        _library = State(initialValue: library)
        _player = State(initialValue: PlayerEngine(library: library))
        _downloads = State(initialValue: DownloadManager(library: library))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
                .environment(player)
                .environment(downloads)
                .environment(ui)
                .tint(Theme.accent)
                .task { await RenewalReminder.refresh() }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { Task { await RenewalReminder.refresh() } }
                }
        }
    }
}
