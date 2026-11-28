import Foundation

/// Reconnaît un lien YouTube collé dans la recherche.
enum YouTubeLink {
    enum Target: Equatable {
        case video(String)
        case playlist(String)
    }

    static func parse(_ text: String) -> Target? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let host = url.host?.lowercased(),
              host.contains("youtube.com") || host == "youtu.be" || host.hasSuffix(".youtu.be") else { return nil }

        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        let path = url.pathComponents

        if host.contains("youtu.be") {
            if path.count > 1, isVideoId(path[1]) { return .video(path[1]) }
            return nil
        }
        if let id = value("v"), isVideoId(id) { return .video(id) }
        if path.count > 2, ["shorts", "embed", "live"].contains(path[1]), isVideoId(path[2]) {
            return .video(path[2])
        }
        if let list = value("list"), !list.isEmpty { return .playlist(list) }
        return nil
    }

    private static func isVideoId(_ id: String) -> Bool {
        id.count == 11 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}
