import Foundation

enum YTError: LocalizedError {
    case http(Int)
    case badResponse
    case unplayable(String)
    case noAudio

    var errorDescription: String? {
        switch self {
        case .http(let code): return "YouTube a répondu \(code)."
        case .badResponse: return "Réponse YouTube illisible."
        case .unplayable(let reason): return reason.isEmpty ? "Cette vidéo n'est pas lisible." : reason
        case .noAudio: return "Aucun flux audio disponible."
        }
    }
}

/// Identité d'un client InnerTube. Les valeurs viennent de la table INNERTUBE_CLIENTS de yt-dlp :
/// quand la lecture casse, c'est la première chose à comparer.
struct YTClient {
    let name: String
    let version: String
    let userAgent: String
    let extra: [String: String]

    static let music = YTClient(
        name: "WEB_REMIX",
        version: "1.20260707.12.00",
        userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0",
        extra: [:]
    )

    /// Client anonyme sans PO token : URLs audio directes, sans déchiffrement de signature.
    static let visionOS = YTClient(
        name: "VISIONOS",
        version: "1.02",
        userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
        extra: [
            "deviceMake": "Apple",
            "deviceModel": "RealityDevice17,1",
            "osName": "visionOS",
            "osVersion": "26.5.23O471"
        ]
    )
}

/// Appels HTTP bruts vers l'API interne de YouTube.
actor InnerTube {
    static let shared = InnerTube()

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 25
        return URLSession(configuration: config)
    }()

    /// Identifiant de visiteur par service (music / www). Sans lui, YouTube répond souvent
    /// « Connectez-vous pour confirmer que vous n'êtes pas un robot » sur le client de lecture.
    private var visitors: [String: String] = [:]

    private var language: String {
        Locale.preferredLanguages.first.flatMap { $0.split(separator: "-").first.map(String.init) } ?? "en"
    }

    private var region: String {
        Locale.current.region?.identifier ?? "US"
    }

    func post(_ endpoint: String, body: [String: Any], client: YTClient, music: Bool,
              refreshVisitor: Bool = false) async throws -> JSON {
        let key = music ? "music" : "www"
        let visitorData = visitors[key]
        let host = music ? "https://music.youtube.com" : "https://www.youtube.com"
        let origin = host
        guard let url = URL(string: "\(host)/youtubei/v1/\(endpoint)?prettyPrint=false") else {
            throw YTError.badResponse
        }

        var clientContext: [String: Any] = [
            "clientName": client.name,
            "clientVersion": client.version,
            "hl": language,
            "gl": region
        ]
        for (key, value) in client.extra { clientContext[key] = value }
        if let visitorData { clientContext["visitorData"] = visitorData }

        var payload = body
        payload["context"] = ["client": clientContext]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(origin, forHTTPHeaderField: "Origin")
        if let visitorData { request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        if music {
            for (key, value) in AuthStore.headers(origin: origin) {
                request.setValue(value, forHTTPHeaderField: key)
            }
        }

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw YTError.http(http.statusCode)
        }
        guard let json = JSON(data: data) else { throw YTError.badResponse }
        if let seen = json["responseContext"]["visitorData"].string, visitorData == nil || refreshVisitor {
            visitors[key] = seen
        }
        return json
    }
}
