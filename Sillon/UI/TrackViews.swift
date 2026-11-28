import SwiftUI

/// Bouton d'état de téléchargement d'une piste.
struct DownloadButton: View {
    let track: Track

    @Environment(Library.self) private var library
    @Environment(DownloadManager.self) private var downloads

    var body: some View {
        Button(action: tap) {
            glyph
                .frame(width: 32, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder
    private var glyph: some View {
        if library.isDownloaded(track.id) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(Theme.accent)
        } else {
            switch downloads.state(for: track.id) {
            case .queued:
                ProgressView().controlSize(.small)
            case .downloading(let progress):
                ZStack {
                    Circle().stroke(Color(.tertiarySystemFill), lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: max(0.04, progress))
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "stop.fill")
                        .font(.system(size: 7))
                        .foregroundStyle(Theme.accent)
                }
                .frame(width: 20, height: 20)
            case .failed:
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 20))
                    .foregroundStyle(.red)
            case nil:
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var accessibilityText: String {
        if library.isDownloaded(track.id) { return "Téléchargé" }
        switch downloads.state(for: track.id) {
        case .queued, .downloading: return "Annuler le téléchargement"
        case .failed: return "Réessayer le téléchargement"
        case nil: return "Télécharger"
        }
    }

    private func tap() {
        if library.isDownloaded(track.id) { return }
        switch downloads.state(for: track.id) {
        case .queued, .downloading: downloads.cancel(track.id)
        case .failed, nil: downloads.download(track)
        }
    }
}

/// Menu d'actions d'une piste (file d'attente, playlist, favori, téléchargement, artiste).
struct TrackMenu: View {
    let track: Track
    var allowArtistNavigation = true

    @Environment(Library.self) private var library
    @Environment(DownloadManager.self) private var downloads
    @Environment(PlayerEngine.self) private var player

    @State private var showPicker = false
    @State private var artistTarget: MusicItem?

    var body: some View {
        Menu {
            Button { player.playNext(track) } label: {
                Label("Lire ensuite", systemImage: "text.insert")
            }
            Button { player.enqueue(track) } label: {
                Label("Ajouter à la file", systemImage: "text.append")
            }
            Button { startRadio() } label: {
                Label("Lancer la radio", systemImage: "dot.radiowaves.left.and.right")
            }
            Divider()
            Button { library.toggleLike(track) } label: {
                if library.isLiked(track.id) {
                    Label("Retirer des favoris", systemImage: "heart.slash")
                } else {
                    Label("Ajouter aux favoris", systemImage: "heart")
                }
            }
            Button { showPicker = true } label: {
                Label("Ajouter à une playlist", systemImage: "music.note.list")
            }
            if library.isDownloaded(track.id) {
                Button(role: .destructive) { library.removeDownload(track.id) } label: {
                    Label("Supprimer le téléchargement", systemImage: "trash")
                }
            } else {
                Button { downloads.download(track) } label: {
                    Label("Télécharger", systemImage: "arrow.down.circle")
                }
            }
            if let link = URL(string: "https://music.youtube.com/watch?v=\(track.id)") {
                ShareLink(item: link, subject: Text(track.title)) {
                    Label("Partager le lien", systemImage: "square.and.arrow.up")
                }
            }
            if allowArtistNavigation, let artistId = track.artistId {
                Divider()
                Button {
                    artistTarget = MusicItem(kind: .artist, title: track.artist, subtitle: "",
                                             thumbnail: nil, browseId: artistId, playlistId: nil)
                } label: {
                    Label("Voir l'artiste", systemImage: "person.crop.circle")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 44)
                .contentShape(Rectangle())
        }
        .sheet(isPresented: $showPicker) {
            PlaylistPicker(tracks: [track])
        }
        .navigationDestination(item: $artistTarget) { item in
            DetailView(item: item)
        }
    }

    private func startRadio() {
        Task {
            let related = (try? await YouTubeService.shared.radio(for: track.id)) ?? []
            let rest = related.filter { $0.id != track.id }
            player.play([track] + rest)
        }
    }
}

struct TrackRow: View {
    let track: Track
    let context: [Track]
    var showsArtwork = true
    var allowArtistNavigation = true

    @Environment(PlayerEngine.self) private var player

    private var isCurrent: Bool { player.current?.id == track.id }

    private var subtitle: String {
        var parts = [track.artist]
        if let album = track.album, !album.isEmpty { parts.append(album) }
        return parts.filter { !$0.isEmpty }.joined(separator: " • ")
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: play) {
                HStack(spacing: 12) {
                    if showsArtwork {
                        Artwork(url: track.thumbnail, size: 48)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.body)
                            .foregroundStyle(isCurrent ? Theme.accent : .primary)
                            .lineLimit(1)
                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            DownloadButton(track: track)
            TrackMenu(track: track, allowArtistNavigation: allowArtistNavigation)
        }
    }

    private func play() {
        let start = context.firstIndex(where: { $0.id == track.id }) ?? 0
        player.play(context.isEmpty ? [track] : context, startAt: context.isEmpty ? 0 : start)
    }
}

/// Choix d'une playlist locale pour une ou plusieurs pistes.
struct PlaylistPicker: View {
    let tracks: [Track]

    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var creating = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Button {
                    creating = true
                } label: {
                    Label("Nouvelle playlist", systemImage: "plus")
                }
                ForEach(library.playlists) { playlist in
                    Button {
                        library.add(tracks, to: playlist)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(playlist.name).foregroundStyle(.primary)
                                Text("\(playlist.tracks.count) titres")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                }
            }
            .navigationTitle("Ajouter à une playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
            }
            .alert("Nouvelle playlist", isPresented: $creating) {
                TextField("Nom", text: $newName)
                Button("Annuler", role: .cancel) { newName = "" }
                Button("Créer") {
                    let playlist = library.createPlaylist(named: newName)
                    library.add(tracks, to: playlist)
                    newName = ""
                    dismiss()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: Cartes et étagères

struct ItemCard: View {
    let entry: Entry
    let context: [Track]

    @Environment(PlayerEngine.self) private var player

    private let width: CGFloat = 148

    var body: some View {
        switch entry {
        case .track(let track):
            Button {
                let start = context.firstIndex(where: { $0.id == track.id }) ?? 0
                player.play(context, startAt: start)
            } label: {
                card(url: track.thumbnail, title: track.title, subtitle: track.artist, circle: false)
            }
            .buttonStyle(.plain)
        case .item(let item):
            NavigationLink(value: item) {
                card(url: item.thumbnail, title: item.title, subtitle: item.subtitle, circle: item.kind == .artist)
            }
            .buttonStyle(.plain)
        }
    }

    private func card(url: URL?, title: String, subtitle: String, circle: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Artwork(url: url, size: width, corner: 10, circle: circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: width, alignment: circle ? .center : .leading)
            .multilineTextAlignment(circle ? .center : .leading)
        }
        .frame(width: width)
        .contentShape(Rectangle())
    }
}

struct ShelfView: View {
    let shelf: Shelf
    var forceCards = false

    private var allTracks: Bool {
        !shelf.entries.isEmpty && shelf.entries.allSatisfy {
            if case .track = $0 { return true }
            return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !shelf.title.isEmpty {
                SectionTitle(shelf.title)
                    .padding(.horizontal, 20)
            }
            if allTracks && !forceCards && shelf.tracks.count >= 8 {
                rowsGrid
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(shelf.entries.enumerated()), id: \.offset) { _, entry in
                            ItemCard(entry: entry, context: shelf.tracks)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    /// Grande liste de titres : colonnes de quatre lignes qui défilent horizontalement.
    private var rowsGrid: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHGrid(rows: Array(repeating: GridItem(.fixed(58), spacing: 4), count: 4), spacing: 12) {
                ForEach(Array(shelf.tracks.enumerated()), id: \.offset) { _, track in
                    TrackRow(track: track, context: shelf.tracks)
                        .frame(width: 320)
                }
            }
            .padding(.horizontal, 20)
        }
        .frame(height: 58 * 4 + 12)
    }
}
