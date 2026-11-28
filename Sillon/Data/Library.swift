import Foundation
import Observation

struct DownloadedTrack: Identifiable, Codable, Hashable {
    var track: Track
    var fileName: String
    var bytes: Int64
    var addedAt: Date

    var id: String { track.id }
}

struct UserPlaylist: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var tracks: [Track] = []
    var createdAt = Date()
}

private struct LibraryFile: Codable {
    var downloads: [DownloadedTrack] = []
    var liked: [Track] = []
    var playlists: [UserPlaylist] = []
    var recents: [Track] = []
    var searches: [String] = []
}

/// Fichiers audio : dossier Documents, visible dans l'app Fichiers.
enum FileStore {
    static var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static func url(for fileName: String) -> URL {
        directory.appendingPathComponent(fileName)
    }

    static func sanitized(_ value: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let cleaned = value.components(separatedBy: illegal).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "Sans titre" : String(cleaned.prefix(120))
    }

    /// "Artiste - Titre.m4a", suffixé par l'identifiant seulement en cas de collision.
    static func fileName(for track: Track) -> String {
        let base = track.artist.isEmpty ? sanitized(track.title) : sanitized("\(track.artist) - \(track.title)")
        var name = "\(base).m4a"
        if FileManager.default.fileExists(atPath: url(for: name).path) {
            name = "\(base) [\(track.id)].m4a"
        }
        return name
    }
}

/// Bibliothèque locale : téléchargements, favoris, playlists, historique.
@MainActor
@Observable
final class Library {
    private(set) var downloads: [DownloadedTrack] = []
    private(set) var liked: [Track] = []
    private(set) var playlists: [UserPlaylist] = []
    private(set) var recents: [Track] = []
    private(set) var searches: [String] = []

    private let storeURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("library.json")
    }()

    init() {
        load()
        pruneMissingFiles()
    }

    // MARK: Téléchargements

    func isDownloaded(_ id: String) -> Bool {
        downloads.contains { $0.id == id }
    }

    func localURL(for id: String) -> URL? {
        guard let entry = downloads.first(where: { $0.id == id }) else { return nil }
        let url = FileStore.url(for: entry.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func addDownload(_ track: Track, fileName: String, bytes: Int64) {
        downloads.removeAll { $0.id == track.id }
        downloads.insert(DownloadedTrack(track: track, fileName: fileName, bytes: bytes, addedAt: Date()), at: 0)
        save()
    }

    func removeDownload(_ id: String) {
        guard let entry = downloads.first(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: FileStore.url(for: entry.fileName))
        downloads.removeAll { $0.id == id }
        save()
    }

    func removeAllDownloads() {
        for entry in downloads {
            try? FileManager.default.removeItem(at: FileStore.url(for: entry.fileName))
        }
        downloads = []
        save()
    }

    var totalBytes: Int64 { downloads.reduce(0) { $0 + $1.bytes } }

    private func pruneMissingFiles() {
        let before = downloads.count
        downloads.removeAll { !FileManager.default.fileExists(atPath: FileStore.url(for: $0.fileName).path) }
        if downloads.count != before { save() }
    }

    // MARK: Favoris

    func isLiked(_ id: String) -> Bool { liked.contains { $0.id == id } }

    func toggleLike(_ track: Track) {
        if isLiked(track.id) {
            liked.removeAll { $0.id == track.id }
        } else {
            liked.insert(track, at: 0)
        }
        save()
    }

    // MARK: Playlists

    @discardableResult
    func createPlaylist(named name: String, with track: Track? = nil) -> UserPlaylist {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var playlist = UserPlaylist(name: trimmed.isEmpty ? "Nouvelle playlist" : trimmed)
        if let track { playlist.tracks = [track] }
        playlists.insert(playlist, at: 0)
        save()
        return playlist
    }

    func rename(_ playlist: UserPlaylist, to name: String) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[index].name = name
        save()
    }

    func delete(_ playlist: UserPlaylist) {
        playlists.removeAll { $0.id == playlist.id }
        save()
    }

    func add(_ tracks: [Track], to playlist: UserPlaylist) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        for track in tracks where !playlists[index].tracks.contains(where: { $0.id == track.id }) {
            playlists[index].tracks.append(track)
        }
        save()
    }

    func remove(_ track: Track, from playlist: UserPlaylist) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[index].tracks.removeAll { $0.id == track.id }
        save()
    }

    func move(in playlist: UserPlaylist, from source: IndexSet, to destination: Int) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[index].tracks.moveItems(from: source, to: destination)
        save()
    }

    func playlist(_ id: UUID) -> UserPlaylist? {
        playlists.first { $0.id == id }
    }

    // MARK: Historique

    func recordPlay(_ track: Track) {
        recents.removeAll { $0.id == track.id }
        recents.insert(track, at: 0)
        if recents.count > 40 { recents.removeLast(recents.count - 40) }
        save()
    }

    func recordSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        searches.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        searches.insert(trimmed, at: 0)
        if searches.count > 10 { searches.removeLast(searches.count - 10) }
        save()
    }

    func clearSearches() {
        searches = []
        save()
    }

    // MARK: Persistance

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let file = try? JSONDecoder().decode(LibraryFile.self, from: data) else { return }
        downloads = file.downloads
        liked = file.liked
        playlists = file.playlists
        recents = file.recents
        searches = file.searches
    }

    private func save() {
        let file = LibraryFile(downloads: downloads, liked: liked, playlists: playlists,
                               recents: recents, searches: searches)
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }
}
