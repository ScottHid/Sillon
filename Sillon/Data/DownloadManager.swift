import Foundation
import Observation
import UIKit

/// Télécharge uniquement la piste audio (AAC .m4a), par blocs de 1 Mo.
/// Les URLs de googlevideo refusent parfois les gros transferts d'un seul tenant, d'où les plages.
@MainActor
@Observable
final class DownloadManager {
    enum State: Equatable {
        case queued
        case downloading(Double)
        case failed(String)
    }

    private(set) var states: [String: State] = [:]
    /// Pistes en file, en cours ou en échec, dans l'ordre de demande.
    private(set) var activeTracks: [Track] = []

    private let library: Library
    private var pending: [Track] = []
    private var active = 0
    private var tasks: [String: Task<Void, Never>] = [:]
    private let maxConcurrent = 2
    private let chunkSize = 1_048_576

    @ObservationIgnored
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    init(library: Library) {
        self.library = library
    }

    func state(for id: String) -> State? { states[id] }

    func download(_ track: Track) {
        if library.isDownloaded(track.id) { return }
        if let current = states[track.id] {
            // Un téléchargement échoué peut être relancé, les autres états sont déjà en cours.
            guard case .failed = current else { return }
        }
        states[track.id] = .queued
        if !activeTracks.contains(where: { $0.id == track.id }) { activeTracks.append(track) }
        pending.removeAll { $0.id == track.id }
        pending.append(track)
        pump()
    }

    func download(_ tracks: [Track]) {
        for track in tracks { download(track) }
    }

    /// Annule un téléchargement en attente ou en cours, ou écarte un échec.
    func cancel(_ id: String) {
        pending.removeAll { $0.id == id }
        activeTracks.removeAll { $0.id == id }
        if let task = tasks[id] {
            task.cancel()
        } else {
            states[id] = nil
        }
    }

    private func pump() {
        while active < maxConcurrent, !pending.isEmpty {
            let track = pending.removeFirst()
            active += 1
            tasks[track.id] = Task { [weak self] in
                await self?.run(track)
            }
        }
    }

    private func finish(_ id: String) {
        tasks[id] = nil
        active -= 1
        pump()
    }

    private func run(_ track: Track) async {
        let background = UIApplication.shared.beginBackgroundTask(withName: "sillon.download")
        defer {
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
            finish(track.id)
        }

        states[track.id] = .downloading(0)
        var attempt = 0
        while true {
            do {
                try await fetch(track, forceRefresh: attempt > 0)
                states[track.id] = nil
                activeTracks.removeAll { $0.id == track.id }
                return
            } catch {
                if Task.isCancelled {
                    states[track.id] = nil
                    return
                }
                attempt += 1
                if attempt >= 2 {
                    states[track.id] = .failed(error.localizedDescription)
                    return
                }
            }
        }
    }

    private func fetch(_ track: Track, forceRefresh: Bool) async throws {
        let stream = try await YouTubeService.shared.resolveAudio(videoId: track.id, forceRefresh: forceRefresh)
        let fileName = FileStore.fileName(for: track)
        let destination = FileStore.url(for: fileName)
        let partial = destination.appendingPathExtension("part")

        try? FileManager.default.removeItem(at: partial)
        FileManager.default.createFile(atPath: partial.path, contents: nil)
        let handle = try FileHandle(forWritingTo: partial)

        var offset = 0
        var total = stream.contentLength ?? 0
        do {
            while true {
                try Task.checkCancellation()
                let end = total > 0 ? min(offset + chunkSize, total) - 1 : offset + chunkSize - 1
                var request = URLRequest(url: stream.url)
                request.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
                request.setValue(stream.userAgent, forHTTPHeaderField: "User-Agent")

                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 206 || http.statusCode == 200 else {
                    throw YTError.http((response as? HTTPURLResponse)?.statusCode ?? 0)
                }
                if total == 0, let range = http.value(forHTTPHeaderField: "Content-Range"),
                   let slash = range.lastIndex(of: "/"),
                   let parsed = Int(range[range.index(after: slash)...]) {
                    total = parsed
                }
                try handle.write(contentsOf: data)
                offset += data.count

                if http.statusCode == 200 || data.isEmpty { break }
                if total > 0 {
                    states[track.id] = .downloading(min(1, Double(offset) / Double(total)))
                    if offset >= total { break }
                } else if data.count < chunkSize {
                    break
                }
            }
            if total > 0 && offset < total { throw YTError.badResponse }
            try handle.close()
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: partial, to: destination)
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
        var saved = track
        // La durée de YouTube est précise à la milliseconde : elle remplace celle, arrondie, de la liste.
        if let real = stream.duration, real > 0 { saved.duration = real }
        library.addDownload(saved, fileName: fileName, bytes: Int64(offset))
    }
}
