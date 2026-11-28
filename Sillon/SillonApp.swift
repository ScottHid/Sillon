import SwiftUI

@main
struct SillonApp: App {
    @State private var library: Library
    @State private var player: PlayerEngine
    @State private var downloads: DownloadManager
    @State private var ui = UIState()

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
        }
    }
}
