import SwiftUI

extension View {
    /// Destinations de navigation communes à chaque onglet.
    func sillonDestinations() -> some View {
        self
            .navigationDestination(for: MusicItem.self) { item in
                DetailView(item: item)
            }
            .navigationDestination(for: UUID.self) { id in
                LocalPlaylistView(id: id)
            }
    }
}

/// Page playlist, album ou artiste YouTube Music.
struct DetailView: View {
    let item: MusicItem

    @Environment(Library.self) private var library
    @Environment(PlayerEngine.self) private var player
    @Environment(DownloadManager.self) private var downloads

    @State private var detail: Detail?
    @State private var state: LoadState = .loading
    @State private var showPicker = false
    @State private var savedNotice = false

    private var kind: ItemKind { detail?.kind ?? item.kind }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                header
                if let detail {
                    actions(detail)
                    trackList(detail)
                    ForEach(extraShelves(detail)) { shelf in
                        ShelfView(shelf: shelf)
                            .padding(.horizontal, -20)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            switch state {
            case .loading, .idle:
                if detail == nil { ProgressView() }
            case .failed(let message):
                if detail == nil { ErrorState(message: message) { Task { await load() } } }
            case .loaded:
                EmptyView()
            }
        }
        .task { if detail == nil { await load() } }
        .sheet(isPresented: $showPicker) {
            PlaylistPicker(tracks: detail?.tracks ?? [])
        }
        .alert("Playlist enregistrée", isPresented: $savedNotice) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Retrouve-la dans Bibliothèque > Playlists.")
        }
    }

    // MARK: Sections

    private var header: some View {
        VStack(spacing: 10) {
            Artwork(url: detail?.thumbnail ?? item.thumbnail, size: 220, corner: 12, circle: kind == .artist)
                .shadow(color: .black.opacity(0.15), radius: 18, y: 8)
                .padding(.top, 8)
            Text(detail?.title ?? item.title)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            let subtitle = detail?.subtitle ?? item.subtitle
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let description = detail?.description {
                Text(description)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func actions(_ detail: Detail) -> some View {
        if !detail.tracks.isEmpty {
            HStack(spacing: 10) {
                Button {
                    player.play(detail.tracks)
                } label: {
                    Label("Lire", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    player.play(detail.tracks, startAt: Int.random(in: 0..<detail.tracks.count), shuffle: true)
                } label: {
                    Label("Aléatoire", systemImage: "shuffle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Menu {
                    Button {
                        downloads.download(detail.tracks)
                    } label: {
                        Label("Tout télécharger (\(detail.tracks.count))", systemImage: "arrow.down.circle")
                    }
                    Button {
                        showPicker = true
                    } label: {
                        Label("Ajouter à une playlist", systemImage: "music.note.list")
                    }
                    if kind != .artist {
                        Button {
                            let playlist = library.createPlaylist(named: detail.title)
                            library.add(detail.tracks, to: playlist)
                            savedNotice = true
                        } label: {
                            Label("Enregistrer comme playlist", systemImage: "square.and.arrow.down")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
    }

    @ViewBuilder
    private func trackList(_ detail: Detail) -> some View {
        if !detail.tracks.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                if kind == .artist { SectionTitle("Titres populaires").padding(.bottom, 6) }
                ForEach(Array(detail.tracks.enumerated()), id: \.offset) { _, track in
                    TrackRow(track: track, context: detail.tracks, showsArtwork: kind != .album)
                }
            }
        } else if state == .loaded {
            Text("Aucun titre à afficher.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }

    /// Étagères annexes (albums, singles, similaires), sans répéter la liste principale.
    private func extraShelves(_ detail: Detail) -> [Shelf] {
        let mainIds = detail.tracks.map(\.id)
        return detail.shelves.filter { shelf in
            let onlyTracks = !shelf.tracks.isEmpty && shelf.tracks.count == shelf.entries.count
            return !(onlyTracks && shelf.tracks.map(\.id) == mainIds)
        }
    }

    private func load() async {
        state = .loading
        do {
            let loaded = try await YouTubeService.shared.detail(for: item)
            if Task.isCancelled { return }
            detail = loaded
            state = .loaded
        } catch {
            if Task.isCancelled { return }
            state = .failed(error.localizedDescription)
        }
    }
}

/// Playlist créée dans l'app.
struct LocalPlaylistView: View {
    let id: UUID

    @Environment(Library.self) private var library
    @Environment(PlayerEngine.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(\.dismiss) private var dismiss

    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false

    var body: some View {
        Group {
            if let playlist = library.playlist(id) {
                List {
                    Section {
                        VStack(spacing: 12) {
                            Artwork(url: playlist.tracks.first?.thumbnail, size: 200, corner: 12)
                                .shadow(color: .black.opacity(0.15), radius: 18, y: 8)
                            Text("\(playlist.tracks.count) titres")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if !playlist.tracks.isEmpty {
                                HStack(spacing: 10) {
                                    Button {
                                        player.play(playlist.tracks)
                                    } label: {
                                        Label("Lire", systemImage: "play.fill").frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    Button {
                                        player.play(playlist.tracks, startAt: Int.random(in: 0..<playlist.tracks.count),
                                                    shuffle: true)
                                    } label: {
                                        Label("Aléatoire", systemImage: "shuffle").frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.bordered)
                                }
                                .controlSize(.large)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                    Section {
                        ForEach(playlist.tracks) { track in
                            TrackRow(track: track, context: playlist.tracks)
                                .swipeActions {
                                    Button(role: .destructive) {
                                        library.remove(track, from: playlist)
                                    } label: {
                                        Label("Retirer", systemImage: "minus.circle")
                                    }
                                }
                        }
                        .onMove { source, destination in
                            library.move(in: playlist, from: source, to: destination)
                        }
                    }
                }
                .listStyle(.plain)
                .navigationTitle(playlist.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        EditButton()
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button {
                                downloads.download(playlist.tracks)
                            } label: {
                                Label("Tout télécharger", systemImage: "arrow.down.circle")
                            }
                            Button {
                                newName = playlist.name
                                renaming = true
                            } label: {
                                Label("Renommer", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                confirmDelete = true
                            } label: {
                                Label("Supprimer la playlist", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
                .alert("Renommer", isPresented: $renaming) {
                    TextField("Nom", text: $newName)
                    Button("Annuler", role: .cancel) {}
                    Button("OK") { library.rename(playlist, to: newName) }
                }
                .confirmationDialog("Supprimer cette playlist ?", isPresented: $confirmDelete,
                                    titleVisibility: .visible) {
                    Button("Supprimer", role: .destructive) {
                        library.delete(playlist)
                        dismiss()
                    }
                }
            } else {
                ContentUnavailableView("Playlist introuvable", systemImage: "music.note.list")
            }
        }
    }
}
