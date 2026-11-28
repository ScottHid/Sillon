import Foundation

enum SearchScope: String, CaseIterable, Identifiable {
    case songs = "Titres"
    case albums = "Albums"
    case artists = "Artistes"
    case playlists = "Playlists"

    var id: String { rawValue }

    /// Paramètres de filtre de la recherche YouTube Music.
    var params: String {
        switch self {
        case .songs: return "EgWKAQIIAWoMEA4QChADEAQQCRAF"
        case .albums: return "EgWKAQIYAWoMEA4QChADEAQQCRAF"
        case .artists: return "EgWKAQIgAWoMEA4QChADEAQQCRAF"
        case .playlists: return "EgeKAQQoAEABagwQDhAKEAMQBBAJEAU%3D"
        }
    }
}

struct AudioStream {
    let url: URL
    let contentLength: Int?
    /// Durée réelle annoncée par YouTube (approxDurationMs), plus fiable que celle que mesure AVPlayer.
    let duration: Double?
    let userAgent: String
    let expires: Date
}

/// API de haut niveau : accueil, recherche, pages, radio et résolution du flux audio.
actor YouTubeService {
    static let shared = YouTubeService()

    private var streamCache: [String: AudioStream] = [:]

    // MARK: Navigation

    func home() async throws -> [Shelf] {
        var json = try await InnerTube.shared.post("browse", body: ["browseId": "FEmusic_home"],
                                                   client: .music, music: true)
        var shelves = Parser.shelves(from: json)
        // L'accueil ne livre que trois étagères d'un coup : on enchaîne quelques continuations.
        for _ in 0..<3 {
            guard let token = json.first("nextContinuationData")["continuation"].string else { break }
            guard let next = try? await InnerTube.shared.post("browse", body: ["continuation": token],
                                                               client: .music, music: true) else { break }
            let more = Parser.shelves(from: next)
            if more.isEmpty { break }
            shelves += more
            json = next
        }
        return shelves
    }

    func search(_ query: String, scope: SearchScope) async throws -> [Entry] {
        let json = try await InnerTube.shared.post("search", body: ["query": query, "params": scope.params],
                                                   client: .music, music: true)
        return json.findAll("musicShelfRenderer").flatMap { shelf in
            shelf["contents"].array.compactMap { content -> Entry? in
                let r = content["musicResponsiveListItemRenderer"]
                return r.exists ? Parser.entry(fromListItem: r) : nil
            }
        }
    }

    func suggestions(_ input: String) async -> [String] {
        guard let json = try? await InnerTube.shared.post("music/get_search_suggestions", body: ["input": input],
                                                          client: .music, music: true) else { return [] }
        return Parser.suggestions(from: json)
    }

    func detail(for item: MusicItem) async throws -> Detail {
        if let browseId = item.browseId {
            let json = try await InnerTube.shared.post("browse", body: ["browseId": browseId],
                                                       client: .music, music: true)
            var detail = Parser.detail(from: json, kind: item.kind)
            if detail.title.isEmpty { detail.title = item.title }
            if detail.thumbnail == nil { detail.thumbnail = item.thumbnail }
            return detail
        }
        if let playlistId = item.playlistId {
            let tracks = try await queue(playlistId: playlistId, videoId: nil)
            return Detail(kind: .playlist, title: item.title, subtitle: item.subtitle, description: nil,
                          thumbnail: item.thumbnail, tracks: tracks, shelves: [])
        }
        throw YTError.badResponse
    }

    /// Radio : titres proches d'un morceau. Sert aux recommandations et à la lecture automatique.
    func radio(for videoId: String) async throws -> [Track] {
        try await queue(playlistId: "RDAMVM\(videoId)", videoId: videoId)
    }

    private func queue(playlistId: String, videoId: String?) async throws -> [Track] {
        var body: [String: Any] = ["playlistId": playlistId, "isAudioOnly": true]
        if let videoId { body["videoId"] = videoId }
        let json = try await InnerTube.shared.post("next", body: body, client: .music, music: true)
        return Parser.panelTracks(from: json)
    }

    /// Playlists de la bibliothèque du compte connecté.
    func accountPlaylists() async throws -> [MusicItem] {
        let json = try await InnerTube.shared.post("browse", body: ["browseId": "FEmusic_liked_playlists"],
                                                   client: .music, music: true)
        let items = json.findAll("musicTwoRowItemRenderer").compactMap { Parser.entry(fromTwoRow: $0) }
        return items.compactMap { entry -> MusicItem? in
            if case .item(let item) = entry, item.kind == .playlist, item.browseId != nil { return item }
            return nil
        }
    }

    /// Métadonnées d'une vidéo à partir de son identifiant (lien collé par l'utilisateur).
    func track(for videoId: String) async throws -> Track {
        let json = try await playerResponse(for: videoId)
        guard json["playabilityStatus"]["status"].string == "OK" else {
            throw YTError.unplayable(json["playabilityStatus"]["reason"].string ?? "")
        }
        let details = json["videoDetails"]
        guard let title = details["title"].string else { throw YTError.badResponse }
        var artist = details["author"].string ?? ""
        if artist.hasSuffix(" - Topic") { artist = String(artist.dropLast(" - Topic".count)) }
        return Track(id: videoId, title: title, artist: artist, album: nil,
                     duration: Double(details["lengthSeconds"].string ?? ""),
                     thumbnail: URL(string: "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"),
                     artistId: details["channelId"].string)
    }

    /// Appel `player` avec jusqu'à trois essais : le premier échoue souvent avec « confirmez que vous
    /// n'êtes pas un robot » tant qu'on n'a pas d'identifiant de visiteur. La réponse en fournit un,
    /// que l'essai suivant réutilise.
    private func playerResponse(for videoId: String) async throws -> JSON {
        let body: [String: Any] = ["videoId": videoId, "contentCheckOk": true, "racyCheckOk": true]
        var last = JSON(nil)
        for attempt in 0..<3 {
            let json = try await InnerTube.shared.post("player", body: body, client: .visionOS,
                                                       music: false, refreshVisitor: attempt > 0)
            if json["playabilityStatus"]["status"].string == "OK" { return json }
            last = json
        }
        return last
    }

    // MARK: Flux audio

    /// URL audio directe (AAC 128 kbps, conteneur MP4) via le client VisionOS.
    func resolveAudio(videoId: String, forceRefresh: Bool = false) async throws -> AudioStream {
        if !forceRefresh, let cached = streamCache[videoId], cached.expires > Date().addingTimeInterval(120) {
            return cached
        }
        let json = try await playerResponse(for: videoId)

        let status = json["playabilityStatus"]["status"].string ?? ""
        guard status == "OK" else {
            throw YTError.unplayable(json["playabilityStatus"]["reason"].string ?? "")
        }

        let formats = json["streamingData"]["adaptiveFormats"].array.filter {
            ($0["mimeType"].string ?? "").hasPrefix("audio/mp4") && $0["url"].string != nil
        }
        // itag 140 = AAC-LC 128 kbps, lisible partout sur iOS. Sinon le meilleur débit mp4.
        let chosen = formats.first(where: { $0["itag"].int == 140 })
            ?? formats.max(by: { ($0["bitrate"].int ?? 0) < ($1["bitrate"].int ?? 0) })
        guard let format = chosen, let urlString = format["url"].string, let url = URL(string: urlString) else {
            throw YTError.noAudio
        }
        let lifetime = Double(json["streamingData"]["expiresInSeconds"].string ?? "") ?? 3600
        let stream = AudioStream(url: url,
                                 contentLength: Int(format["contentLength"].string ?? ""),
                                 duration: Double(format["approxDurationMs"].string ?? "").map { $0 / 1000 },
                                 userAgent: YTClient.visionOS.userAgent,
                                 expires: Date().addingTimeInterval(lifetime))
        streamCache[videoId] = stream
        return stream
    }
}
