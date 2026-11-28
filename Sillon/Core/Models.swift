import Foundation

struct Track: Identifiable, Codable, Hashable {
    let id: String          // videoId YouTube
    var title: String
    var artist: String
    var album: String?
    var duration: Double?   // secondes
    var thumbnail: URL?
    var artistId: String?

    var durationText: String {
        guard let duration else { return "" }
        return Format.time(duration)
    }
}

enum ItemKind: String, Codable, Hashable {
    case playlist, album, artist
}

/// Playlist, album ou artiste affiché dans une étagère.
struct MusicItem: Identifiable, Hashable {
    var kind: ItemKind
    var title: String
    var subtitle: String
    var thumbnail: URL?
    var browseId: String?
    var playlistId: String?

    var id: String { "\(kind.rawValue)-\(browseId ?? playlistId ?? title)" }
}

enum Entry: Identifiable, Hashable {
    case track(Track)
    case item(MusicItem)

    var id: String {
        switch self {
        case .track(let track): return "t-\(track.id)"
        case .item(let item): return "i-\(item.id)"
        }
    }
}

struct Shelf: Identifiable {
    let id = UUID()
    var title: String
    var entries: [Entry]

    var tracks: [Track] {
        entries.compactMap { entry -> Track? in
            if case .track(let track) = entry { return track }
            return nil
        }
    }
}

/// Contenu d'une page playlist, album ou artiste.
struct Detail {
    var kind: ItemKind
    var title: String
    var subtitle: String
    var description: String?
    var thumbnail: URL?
    var tracks: [Track]
    var shelves: [Shelf]
}

extension Array {
    /// Déplace des éléments, avec le même contrat que `move(fromOffsets:toOffset:)` de SwiftUI.
    mutating func moveItems(from source: IndexSet, to destination: Int) {
        let offsets = source.sorted()
        let moving = offsets.map { self[$0] }
        let shift = offsets.filter { $0 < destination }.count
        for offset in offsets.reversed() { remove(at: offset) }
        insert(contentsOf: moving, at: destination - shift)
    }
}

enum Format {
    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}
