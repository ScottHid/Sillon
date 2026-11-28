import SwiftUI

struct LibraryView: View {
    private enum LibrarySection: String, CaseIterable, Identifiable {
        case downloads = "Téléchargés"
        case playlists = "Playlists"
        case liked = "Favoris"

        var id: String { rawValue }
    }

    @Environment(UIState.self) private var ui
    @State private var section: LibrarySection = .downloads

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Section", selection: $section) {
                    ForEach(LibrarySection.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)

                switch section {
                case .downloads: DownloadsList()
                case .playlists: PlaylistsList()
                case .liked: LikedList()
                }
            }
            .navigationTitle("Bibliothèque")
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
            .sillonDestinations()
        }
        .miniPlayerInset()
    }
}

// MARK: Téléchargés

private struct DownloadsList: View {
    @Environment(Library.self) private var library
    @Environment(DownloadManager.self) private var downloads
    @Environment(PlayerEngine.self) private var player

    @State private var filter = ""

    private var entries: [DownloadedTrack] {
        let text = filter.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return library.downloads }
        return library.downloads.filter {
            $0.track.title.localizedCaseInsensitiveContains(text)
                || $0.track.artist.localizedCaseInsensitiveContains(text)
        }
    }

    var body: some View {
        let tracks = entries.map(\.track)
        List {
            if !downloads.activeTracks.isEmpty {
                Section("En cours") {
                    ForEach(downloads.activeTracks) { track in
                        ActiveDownloadRow(track: track)
                    }
                }
            }
            if !library.downloads.isEmpty {
                Section {
                    HStack(spacing: 10) {
                        Button {
                            player.play(tracks)
                        } label: {
                            Label("Lire", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        Button {
                            player.play(tracks, startAt: Int.random(in: 0..<max(tracks.count, 1)), shuffle: true)
                        } label: {
                            Label("Aléatoire", systemImage: "shuffle").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .controlSize(.regular)
                    .disabled(tracks.isEmpty)
                    .listRowSeparator(.hidden)
                }
                Section {
                    ForEach(entries) { entry in
                        TrackRow(track: entry.track, context: tracks)
                            .swipeActions {
                                Button(role: .destructive) {
                                    library.removeDownload(entry.id)
                                } label: {
                                    Label("Supprimer", systemImage: "trash")
                                }
                            }
                    }
                } footer: {
                    Text("\(library.downloads.count) titres • \(Format.bytes(library.totalBytes))")
                }
            }
        }
        .listStyle(.plain)
        .searchable(text: $filter, prompt: "Filtrer les téléchargements")
        .overlay {
            if library.downloads.isEmpty && downloads.activeTracks.isEmpty {
                ContentUnavailableView {
                    Label("Aucun téléchargement", systemImage: "arrow.down.circle")
                } description: {
                    Text("Touche la flèche à côté d'un titre pour le garder hors ligne. Les fichiers .m4a apparaissent aussi dans l'app Fichiers.")
                }
            }
        }
    }
}

private struct ActiveDownloadRow: View {
    let track: Track

    @Environment(DownloadManager.self) private var downloads

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: track.thumbnail, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(track.title).lineLimit(1)
                statusView
            }
            Spacer(minLength: 0)
            if case .failed = downloads.state(for: track.id) {
                Button {
                    downloads.download(track)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
            }
            Button {
                downloads.cancel(track.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch downloads.state(for: track.id) {
        case .downloading(let progress):
            ProgressView(value: progress)
                .tint(Theme.accent)
        case .failed(let message):
            Text(message)
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(2)
        default:
            Text("En attente")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: Playlists

private struct PlaylistsList: View {
    @Environment(Library.self) private var library
    @Environment(UIState.self) private var ui

    @State private var creating = false
    @State private var newName = ""
    @State private var account: [MusicItem] = []

    var body: some View {
        List {
            Button {
                creating = true
            } label: {
                Label("Nouvelle playlist", systemImage: "plus")
                    .foregroundStyle(Theme.accent)
            }

            if !library.playlists.isEmpty {
                Section("Mes playlists") {
                    ForEach(library.playlists) { playlist in
                        NavigationLink(value: playlist.id) {
                            HStack(spacing: 12) {
                                Artwork(url: playlist.tracks.first?.thumbnail, size: 52)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name).lineLimit(1)
                                    Text("\(playlist.tracks.count) titres")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                library.delete(playlist)
                            } label: {
                                Label("Supprimer", systemImage: "trash")
                            }
                        }
                    }
                }
            }

            if AuthStore.isSignedIn, !account.isEmpty {
                Section("Compte YouTube") {
                    ForEach(account) { item in
                        NavigationLink(value: item) {
                            ItemRow(item: item)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .alert("Nouvelle playlist", isPresented: $creating) {
            TextField("Nom", text: $newName)
            Button("Annuler", role: .cancel) { newName = "" }
            Button("Créer") {
                library.createPlaylist(named: newName)
                newName = ""
            }
        }
        .task(id: ui.accountVersion) {
            guard AuthStore.isSignedIn else {
                account = []
                return
            }
            account = (try? await YouTubeService.shared.accountPlaylists()) ?? []
        }
    }
}

// MARK: Favoris

private struct LikedList: View {
    @Environment(Library.self) private var library
    @Environment(PlayerEngine.self) private var player

    var body: some View {
        List {
            if !library.liked.isEmpty {
                Section {
                    HStack(spacing: 10) {
                        Button {
                            player.play(library.liked)
                        } label: {
                            Label("Lire", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        Button {
                            player.play(library.liked, startAt: Int.random(in: 0..<library.liked.count), shuffle: true)
                        } label: {
                            Label("Aléatoire", systemImage: "shuffle").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .listRowSeparator(.hidden)
                }
                Section {
                    ForEach(library.liked) { track in
                        TrackRow(track: track, context: library.liked)
                            .swipeActions {
                                Button(role: .destructive) {
                                    library.toggleLike(track)
                                } label: {
                                    Label("Retirer", systemImage: "heart.slash")
                                }
                            }
                    }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if library.liked.isEmpty {
                ContentUnavailableView {
                    Label("Aucun favori", systemImage: "heart")
                } description: {
                    Text("Touche le cœur dans le lecteur pour retrouver un titre ici.")
                }
            }
        }
    }
}
