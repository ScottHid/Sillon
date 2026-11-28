import SwiftUI

struct HomeView: View {
    @Environment(Library.self) private var library
    @Environment(UIState.self) private var ui

    @State private var shelves: [Shelf] = []
    @State private var state: LoadState = .idle
    @State private var loadedVersion = -1

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 30) {
                    if !library.recents.isEmpty {
                        ShelfView(
                            shelf: Shelf(title: "Écoutés récemment",
                                         entries: library.recents.map { Entry.track($0) }),
                            forceCards: true
                        )
                    }
                    ForEach(shelves) { shelf in
                        ShelfView(shelf: shelf)
                    }
                }
                .padding(.vertical, 8)
            }
            .overlay {
                if shelves.isEmpty {
                    switch state {
                    case .loading, .idle:
                        ProgressView()
                    case .failed(let message):
                        ErrorState(message: message) { Task { await load(force: true) } }
                    case .loaded:
                        EmptyView()
                    }
                }
            }
            .navigationTitle("Accueil")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        ui.showSettings = true
                    } label: {
                        Image(systemName: "person.crop.circle")
                    }
                    .accessibilityLabel("Réglages")
                }
            }
            .refreshable { await load(force: true) }
            .task(id: ui.accountVersion) { await load(force: false) }
            .sillonDestinations()
        }
        .miniPlayerInset()
    }

    private func load(force: Bool) async {
        if !force, !shelves.isEmpty, loadedVersion == ui.accountVersion { return }
        if shelves.isEmpty { state = .loading }
        do {
            let fresh = try await YouTubeService.shared.home()
            if Task.isCancelled { return }
            shelves = fresh
            loadedVersion = ui.accountVersion
            state = .loaded
        } catch {
            if Task.isCancelled { return }
            state = shelves.isEmpty ? .failed(error.localizedDescription) : .loaded
        }
    }
}
