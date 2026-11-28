import SwiftUI

struct RootView: View {
    @Environment(UIState.self) private var ui

    var body: some View {
        @Bindable var ui = ui
        TabView {
            HomeView()
                .tabItem { Label("Accueil", systemImage: "house") }
            SearchView()
                .tabItem { Label("Rechercher", systemImage: "magnifyingglass") }
            LibraryView()
                .tabItem { Label("Bibliothèque", systemImage: "square.stack") }
        }
        .sheet(isPresented: $ui.showPlayer) {
            NowPlayingView()
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $ui.showSettings) {
            SettingsView()
        }
    }
}
