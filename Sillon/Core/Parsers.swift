import Foundation

/// Transforme les réponses brutes de YouTube Music en modèles de l'app.
enum Parser {
    private static let artistPages: Set<String> = [
        "MUSIC_PAGE_TYPE_ARTIST", "MUSIC_PAGE_TYPE_USER_CHANNEL", "MUSIC_PAGE_TYPE_LIBRARY_ARTIST"
    ]
    private static let pageTypePath =
        "browseEndpoint.browseEndpointContextSupportedConfigs.browseEndpointContextMusicConfig.pageType"

    // MARK: Briques de base

    static func duration(_ text: String) -> Double? {
        let parts = text.split(separator: ":").map(String.init)
        guard parts.count >= 2, parts.count <= 3, parts.allSatisfy({ Int($0) != nil }) else { return nil }
        return parts.reduce(0.0) { $0 * 60 + Double(Int($1) ?? 0) }
    }

    /// Dernière vignette de la liste, redimensionnée pour les URLs googleusercontent.
    static func thumbnail(_ json: JSON, size: Int = 544) -> URL? {
        let candidates = json.findAll("thumbnails").first?.array ?? []
        guard let last = candidates.last?["url"].string else { return nil }
        var value = last
        if let range = value.range(of: "=w[0-9]+-h[0-9]+", options: .regularExpression) {
            value.replaceSubrange(range, with: "=w\(size)-h\(size)")
        }
        return URL(string: value)
    }

    private static func pageType(of run: JSON) -> String? {
        run["navigationEndpoint"].at(pageTypePath).string
    }

    private static func cleanArtist(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: ", ")).trimmingCharacters(in: .whitespaces)
    }

    // MARK: Pistes

    /// Ligne `musicResponsiveListItemRenderer` représentant une piste.
    static func track(fromListItem r: JSON, fallbackArtist: String? = nil,
                      fallbackThumbnail: URL? = nil, fallbackAlbum: String? = nil) -> Track? {
        let videoId = r["playlistItemData"]["videoId"].string ?? r.first("videoId").string
        guard let id = videoId else { return nil }

        let columns = r["flexColumns"].array
        let title = columns.first?.at("musicResponsiveListItemFlexColumnRenderer.text").runsText ?? ""
        guard !title.isEmpty else { return nil }

        var artists: [String] = []
        var artistId: String?
        var album: String?
        var length: Double?

        var textObjects: [JSON] = columns.dropFirst().map {
            $0.at("musicResponsiveListItemFlexColumnRenderer.text")
        }
        textObjects += r["fixedColumns"].array.map {
            $0.at("musicResponsiveListItemFixedColumnRenderer.text")
        }
        for text in textObjects {
            for run in text["runs"].array {
                let value = run["text"].string ?? ""
                let page = pageType(of: run)
                if let page, artistPages.contains(page) {
                    artists.append(value)
                    if artistId == nil { artistId = run.at("navigationEndpoint.browseEndpoint.browseId").string }
                } else if page == "MUSIC_PAGE_TYPE_ALBUM" {
                    album = value
                } else if let seconds = duration(value) {
                    length = seconds
                }
            }
        }

        if artists.isEmpty {
            let runs = columns.dropFirst().first?
                .at("musicResponsiveListItemFlexColumnRenderer.text")["runs"].array ?? []
            let first = runs.compactMap { $0["text"].string }.first { $0 != " • " }
            if let first, duration(first) == nil { artists = [first] }
        }

        let artist = artists.isEmpty ? (fallbackArtist ?? "") : cleanArtist(artists.joined(separator: ", "))
        return Track(id: id, title: title, artist: artist, album: album ?? fallbackAlbum,
                     duration: length, thumbnail: thumbnail(r["thumbnail"], size: 226) ?? fallbackThumbnail,
                     artistId: artistId)
    }

    /// `playlistPanelVideoRenderer` : file d'attente / radio.
    static func track(fromPanel r: JSON) -> Track? {
        guard let id = r["videoId"].string else { return nil }
        let title = r["title"].runsText
        guard !title.isEmpty else { return nil }
        let runs = r["longBylineText"]["runs"].array
        var groups: [[String]] = [[]]
        var artistId: String?
        for run in runs {
            let value = run["text"].string ?? ""
            if value == " • " {
                groups.append([])
            } else {
                groups[groups.count - 1].append(value)
                if artistId == nil, let page = pageType(of: run), artistPages.contains(page) {
                    artistId = run.at("navigationEndpoint.browseEndpoint.browseId").string
                }
            }
        }
        let artist = cleanArtist(groups.first?.joined() ?? "")
        let album = groups.count > 1 ? groups[1].joined() : nil
        return Track(id: id, title: title, artist: artist, album: album,
                     duration: duration(r["lengthText"].runsText),
                     thumbnail: thumbnail(r["thumbnail"], size: 226), artistId: artistId)
    }

    // MARK: Éléments d'étagère

    /// Carte `musicTwoRowItemRenderer` (accueil, pages artiste).
    static func entry(fromTwoRow r: JSON) -> Entry? {
        let title = r["title"].runsText
        guard !title.isEmpty else { return nil }
        let subtitle = r["subtitle"].runsText
        let thumb = thumbnail(r["thumbnailRenderer"])
        let nav = r["navigationEndpoint"]

        if let videoId = nav["watchEndpoint"]["videoId"].string {
            let parts = subtitle.components(separatedBy: " • ")
            let artist = parts.count > 1 ? parts[1] : parts[0]
            return .track(Track(id: videoId, title: title, artist: artist, album: nil,
                                duration: nil, thumbnail: thumb, artistId: nil))
        }
        if let playlistId = nav["watchPlaylistEndpoint"]["playlistId"].string {
            return .item(MusicItem(kind: .playlist, title: title, subtitle: subtitle, thumbnail: thumb,
                                   browseId: nil, playlistId: playlistId))
        }
        if let browseId = nav["browseEndpoint"]["browseId"].string {
            let page = nav.at(pageTypePath).string ?? ""
            let kind: ItemKind
            if page == "MUSIC_PAGE_TYPE_ALBUM" { kind = .album }
            else if artistPages.contains(page) { kind = .artist }
            else { kind = .playlist }
            return .item(MusicItem(kind: kind, title: title, subtitle: subtitle, thumbnail: thumb,
                                   browseId: browseId, playlistId: nil))
        }
        return nil
    }

    /// Ligne de liste : piste, ou album / artiste / playlist selon la destination.
    static func entry(fromListItem r: JSON, fallbackArtist: String? = nil,
                      fallbackThumbnail: URL? = nil) -> Entry? {
        if let track = track(fromListItem: r, fallbackArtist: fallbackArtist, fallbackThumbnail: fallbackThumbnail) {
            return .track(track)
        }
        let browse = r["navigationEndpoint"]["browseEndpoint"]
        guard let browseId = browse["browseId"].string else { return nil }
        let columns = r["flexColumns"].array
        let title = columns.first?.at("musicResponsiveListItemFlexColumnRenderer.text").runsText ?? ""
        guard !title.isEmpty else { return nil }
        let subtitle = columns.dropFirst().first?
            .at("musicResponsiveListItemFlexColumnRenderer.text").runsText ?? ""
        let page = r["navigationEndpoint"].at(pageTypePath).string ?? ""
        let kind: ItemKind
        if page == "MUSIC_PAGE_TYPE_ALBUM" { kind = .album }
        else if artistPages.contains(page) { kind = .artist }
        else { kind = .playlist }
        return .item(MusicItem(kind: kind, title: title, subtitle: subtitle,
                               thumbnail: thumbnail(r["thumbnail"], size: 360),
                               browseId: browseId, playlistId: nil))
    }

    static func entry(fromContent c: JSON) -> Entry? {
        if c["musicTwoRowItemRenderer"].exists { return entry(fromTwoRow: c["musicTwoRowItemRenderer"]) }
        if c["musicResponsiveListItemRenderer"].exists {
            return entry(fromListItem: c["musicResponsiveListItemRenderer"])
        }
        return nil
    }

    // MARK: Étagères

    static func carousel(_ c: JSON) -> Shelf? {
        let title = c.at("header.musicCarouselShelfBasicHeaderRenderer.title").runsText
        let entries = c["contents"].array.compactMap { entry(fromContent: $0) }
        guard !entries.isEmpty else { return nil }
        return Shelf(title: title, entries: entries)
    }

    static func listShelf(_ s: JSON, fallbackArtist: String? = nil, fallbackThumbnail: URL? = nil) -> Shelf? {
        let title = s["title"].runsText
        let entries = s["contents"].array.compactMap { content -> Entry? in
            let r = content["musicResponsiveListItemRenderer"]
            guard r.exists else { return nil }
            return entry(fromListItem: r, fallbackArtist: fallbackArtist, fallbackThumbnail: fallbackThumbnail)
        }
        guard !entries.isEmpty else { return nil }
        return Shelf(title: title, entries: entries)
    }

    /// Toutes les étagères d'une page (accueil, recherche, exploration).
    static func shelves(from json: JSON) -> [Shelf] {
        var shelves: [Shelf] = []
        for section in json.findAll("sectionListRenderer") + json.findAll("sectionListContinuation") {
            for content in section["contents"].array {
                if content["musicCarouselShelfRenderer"].exists,
                   let shelf = carousel(content["musicCarouselShelfRenderer"]) {
                    shelves.append(shelf)
                } else if content["musicShelfRenderer"].exists,
                          let shelf = listShelf(content["musicShelfRenderer"]) {
                    shelves.append(shelf)
                }
            }
        }
        return shelves
    }

    // MARK: Pages de détail

    static func detail(from json: JSON, kind: ItemKind) -> Detail {
        let headerKeys = ["musicResponsiveHeaderRenderer", "musicDetailHeaderRenderer",
                          "musicImmersiveHeaderRenderer", "musicVisualHeaderRenderer"]
        var header = JSON(nil)
        for key in headerKeys {
            let found = json.first(key)
            if found.exists { header = found; break }
        }
        let title = header["title"].runsText
        var subtitle = header["subtitle"].runsText
        let second = header["secondSubtitle"].runsText
        if !second.isEmpty { subtitle += subtitle.isEmpty ? second : " • \(second)" }
        let thumb = thumbnail(header["thumbnail"]) ?? thumbnail(header["foregroundThumbnail"])
        let description = header.first("description").first("runs").array.compactMap { $0["text"].string }.joined()

        let artistName = kind == .album ? header["straplineTextOne"].runsText : nil
        var tracks: [Track] = []
        var shelves: [Shelf] = []

        for shelf in json.findAll("musicPlaylistShelfRenderer") + json.findAll("musicShelfRenderer") {
            if let parsed = listShelf(shelf, fallbackArtist: artistName, fallbackThumbnail: kind == .album ? thumb : nil) {
                if kind == .artist {
                    shelves.append(Shelf(title: parsed.title.isEmpty ? "Titres" : parsed.title, entries: parsed.entries))
                } else if tracks.isEmpty {
                    tracks = parsed.tracks
                }
            }
        }
        for carousel in json.findAll("musicCarouselShelfRenderer") {
            if let shelf = Parser.carousel(carousel) { shelves.append(shelf) }
        }
        if kind == .artist {
            tracks = shelves.first(where: { !$0.tracks.isEmpty })?.tracks ?? []
        }
        return Detail(kind: kind, title: title, subtitle: subtitle,
                      description: description.isEmpty ? nil : description,
                      thumbnail: thumb, tracks: tracks, shelves: shelves)
    }

    static func panelTracks(from json: JSON) -> [Track] {
        json.findAll("playlistPanelVideoRenderer").compactMap { track(fromPanel: $0) }
    }

    static func suggestions(from json: JSON) -> [String] {
        json.findAll("searchSuggestionRenderer").map { $0["suggestion"].runsText }.filter { !$0.isEmpty }
    }
}
