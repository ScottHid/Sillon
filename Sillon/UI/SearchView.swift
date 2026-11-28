import SwiftUI

private struct SearchKey: Equatable {
    var text: String
    var scope: SearchScope
}

struct SearchView: View {
    @Environment(Library.self) private var library

    @State private var query = ""
    @State private var submitted = ""
    @State private var scope: SearchScope = .songs
    @State private var results: [Entry] = []
    @State private var state: LoadState = .idle
    @State private var suggestions: [String] = []

    private var tracks: [Track] {
        results.compactMap { entry -> Track? in
            if case .track(let track) = entry { return track }
            return nil
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if submitted.isEmpty {
                    idleContent
                } else {
                    resultsContent
                }
            }
            .listStyle(.plain)
            .navigationTitle("Rechercher")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Titres, artistes, lien YouTube")
            .searchScopes($scope) {
                ForEach(SearchScope.allCases) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .searchSuggestions {
                if query.isEmpty {
                    ForEach(library.searches, id: \.self) { text in
                        Button { run(text) } label: {
                            Label(text, systemImage: "clock.arrow.circlepath")
                        }
                    }
                } else {
                    ForEach(suggestions, id: \.self) { text in
                        Button { run(text) } label: {
                            Label(text, systemImage: "magnifyingglass")
                        }
                    }
                }
            }
            .onSubmit(of: .search) { run(query) }
            .onChange(of: query) { _, newValue in
                if newValue.isEmpty {
                    submitted = ""
                    results = []
                    state = .idle
                }
            }
            .task(id: query) {
                let text = query.trimmingCharacters(in: .whitespaces)
                guard text.count >= 2 else {
                    suggestions = []
                    return
                }
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
                suggestions = await YouTubeService.shared.suggestions(text)
            }
            .task(id: SearchKey(text: submitted, scope: scope)) { await search() }
            .sillonDestinations()
        }
        .miniPlayerInset()
    }

    // MARK: Contenu

    @ViewBuilder
    private var idleContent: some View {
        if library.searches.isEmpty {
            ContentUnavailableView {
                Label("Rechercher", systemImage: "magnifyingglass")
            } description: {
                Text("Cherche un titre, un artiste, ou colle un lien YouTube pour le télécharger.")
            }
            .listRowSeparator(.hidden)
        } else {
            Section {
                ForEach(library.searches, id: \.self) { text in
                    Button { run(text) } label: {
                        Label(text, systemImage: "clock.arrow.circlepath")
                            .foregroundStyle(.primary)
                    }
                }
            } header: {
                HStack {
                    Text("Recherches récentes")
                    Spacer()
                    Button("Effacer") { library.clearSearches() }
                        .font(.footnote)
                }
            }
        }
    }

    @ViewBuilder
    private var resultsContent: some View {
        switch state {
        case .loading, .idle:
            HStack {
                Spacer()
                ProgressView()
                Spacer()
            }
            .listRowSeparator(.hidden)
            .padding(.top, 40)
        case .failed(let message):
            ErrorState(message: message) { Task { await search() } }
                .listRowSeparator(.hidden)
        case .loaded:
            if results.isEmpty {
                ContentUnavailableView.search(text: submitted)
                    .listRowSeparator(.hidden)
            } else {
                ForEach(Array(results.enumerated()), id: \.offset) { _, entry in
                    switch entry {
                    case .track(let track):
                        TrackRow(track: track, context: tracks)
                    case .item(let item):
                        NavigationLink(value: item) {
                            ItemRow(item: item)
                        }
                    }
                }
            }
        }
    }

    // MARK: Actions

    private func run(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        query = trimmed
        if YouTubeLink.parse(trimmed) == nil { library.recordSearch(trimmed) }
        submitted = trimmed
    }

    private func search() async {
        let text = submitted
        guard !text.isEmpty else { return }
        state = .loading
        do {
            if let target = YouTubeLink.parse(text) {
                switch target {
                case .video(let id):
                    let track = try await YouTubeService.shared.track(for: id)
                    if Task.isCancelled { return }
                    results = [.track(track)]
                case .playlist(let id):
                    let item = MusicItem(kind: .playlist, title: "Playlist YouTube", subtitle: "Lien collé",
                                         thumbnail: nil, browseId: id.hasPrefix("RD") ? nil : "VL\(id)",
                                         playlistId: id)
                    results = [.item(item)]
                }
            } else {
                let found = try await YouTubeService.shared.search(text, scope: scope)
                if Task.isCancelled { return }
                results = found
            }
            state = .loaded
        } catch {
            if Task.isCancelled { return }
            state = .failed(error.localizedDescription)
        }
    }
}

struct ItemRow: View {
    let item: MusicItem

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: item.thumbnail, size: 52, corner: 8, circle: item.kind == .artist)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}
