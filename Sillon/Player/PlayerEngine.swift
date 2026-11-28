import AVFoundation
import MediaPlayer
import Observation
import UIKit

enum RepeatMode {
    case off, all, one

    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }
}

/// Lecteur : file d'attente, lecture locale ou en streaming, écran verrouillé, lecture automatique.
@MainActor
@Observable
final class PlayerEngine {
    private(set) var queue: [Track] = []
    private(set) var index = 0
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var isPlaying = false
    private(set) var shuffleOn = false
    private(set) var resolving = false
    private(set) var buffering = false
    var repeatMode: RepeatMode = .off
    var autoplay = true
    var errorMessage: String?
    /// Heure d'arrêt programmée par le minuteur de sommeil.
    private(set) var sleepEnd: Date?

    var current: Track? { queue.indices.contains(index) ? queue[index] : nil }
    var isLoading: Bool { resolving || buffering }
    var upcoming: [Track] { Array(queue.dropFirst(index + 1)) }

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private let library: Library
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var radioTask: Task<Void, Never>?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var controlObservation: NSKeyValueObservation?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var artwork: MPMediaItemArtwork?
    @ObservationIgnored private var originalTail: [Track] = []
    /// Durée connue par les métadonnées. AVPlayer annonce parfois le double sur ces flux MP4 fragmentés.
    @ObservationIgnored private var knownDuration: Double?
    /// Évite d'enchaîner deux fois : la fin de piste peut être signalée par la notification et par l'horloge.
    @ObservationIgnored private var endHandled = false
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    /// Titres illisibles d'affilée : au-delà de trois, on s'arrête au lieu de parcourir toute la file.
    @ObservationIgnored private var failureStreak = 0

    init(library: Library) {
        self.library = library
        player.automaticallyWaitsToMinimizeStalling = true
        configureSession()
        configureRemoteCommands()
        observePlayer()
    }

    // MARK: Commandes publiques

    func play(_ tracks: [Track], startAt: Int = 0, shuffle: Bool = false) {
        guard !tracks.isEmpty else { return }
        var list = tracks
        var start = min(max(startAt, 0), tracks.count - 1)
        if shuffle {
            let first = list.remove(at: start)
            list.shuffle()
            list.insert(first, at: 0)
            start = 0
        }
        queue = list
        index = start
        failureStreak = 0
        shuffleOn = shuffle
        originalTail = shuffle ? Array(tracks.filter { $0.id != list[0].id }) : []
        loadCurrent()
    }

    func playNext(_ track: Track) {
        guard !queue.isEmpty else { play([track]); return }
        queue.removeAll { $0.id == track.id && $0.id != current?.id }
        let position = min(index + 1, queue.count)
        queue.insert(track, at: position)
    }

    func enqueue(_ track: Track) {
        guard !queue.isEmpty else { play([track]); return }
        if !queue.contains(where: { $0.id == track.id }) { queue.append(track) }
    }

    func jump(to position: Int) {
        guard queue.indices.contains(position) else { return }
        index = position
        failureStreak = 0
        loadCurrent()
    }

    /// Réordonne la partie « à suivre » de la file (positions relatives au titre suivant).
    func moveUpcoming(from source: IndexSet, to destination: Int) {
        var tail = Array(queue.dropFirst(index + 1))
        tail.moveItems(from: source, to: destination)
        queue = Array(queue.prefix(index + 1)) + tail
        originalTail = []
    }

    func clearUpcoming() {
        queue = Array(queue.prefix(index + 1))
        originalTail = []
    }

    /// Minuteur de sommeil : met la lecture en pause après le délai. `nil` l'annule.
    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        sleepTask = nil
        guard let minutes, minutes > 0 else {
            sleepEnd = nil
            return
        }
        sleepEnd = Date().addingTimeInterval(Double(minutes) * 60)
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Double(minutes) * 60))
            guard !Task.isCancelled, let self else { return }
            self.player.pause()
            self.sleepEnd = nil
        }
    }

    func removeFromQueue(at position: Int) {
        guard queue.indices.contains(position), position != index else { return }
        queue.remove(at: position)
        if position < index { index -= 1 }
    }

    func togglePlayPause() {
        if player.currentItem == nil {
            if current != nil { loadCurrent() }
            return
        }
        if player.timeControlStatus == .paused { player.play() } else { player.pause() }
    }

    func next() { advance(automatic: false) }

    func previous() {
        if currentTime > 3 || index == 0 {
            seek(to: 0)
        } else {
            index -= 1
            loadCurrent()
        }
    }

    func seek(to seconds: Double) {
        let target = max(0, min(seconds, duration > 0 ? duration : seconds))
        if target < (knownDuration ?? duration) - 1 { endHandled = false }
        currentTime = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.updateNowPlaying() }
        }
    }

    func setShuffle(_ on: Bool) {
        guard on != shuffleOn, !queue.isEmpty else { return }
        shuffleOn = on
        let head = Array(queue.prefix(index + 1))
        var tail = Array(queue.dropFirst(index + 1))
        if on {
            originalTail = tail
            tail.shuffle()
        } else {
            let remaining = Set(tail.map(\.id))
            let known = Set(originalTail.map(\.id))
            tail = originalTail.filter { remaining.contains($0.id) } + tail.filter { !known.contains($0.id) }
        }
        queue = head + tail
    }

    func cycleRepeat() { repeatMode = repeatMode.next }

    func stop() {
        loadTask?.cancel()
        radioTask?.cancel()
        setSleepTimer(minutes: nil)
        player.pause()
        player.replaceCurrentItem(with: nil)
        queue = []
        index = 0
        currentTime = 0
        duration = 0
        isPlaying = false
        resolving = false
        buffering = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: Chargement

    private func loadCurrent(forceRefresh: Bool = false) {
        guard let track = current else { return }
        loadTask?.cancel()
        radioTask?.cancel()
        resolving = true
        errorMessage = nil
        currentTime = 0
        duration = track.duration ?? 0
        knownDuration = track.duration
        endHandled = false
        artwork = nil
        if !forceRefresh { library.recordPlay(track) }
        updateNowPlaying()
        loadArtwork(for: track)

        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let asset: AVURLAsset
                var streamed = false
                if let local = self.library.localURL(for: track.id) {
                    asset = AVURLAsset(url: local)
                } else {
                    let stream = try await YouTubeService.shared.resolveAudio(videoId: track.id,
                                                                              forceRefresh: forceRefresh)
                    if let real = stream.duration, real > 0 {
                        self.knownDuration = real
                        self.duration = real
                    }
                    let headers = ["User-Agent": stream.userAgent]
                    asset = AVURLAsset(url: stream.url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
                    streamed = true
                }
                try Task.checkCancellation()
                self.attach(AVPlayerItem(asset: asset), for: track, streamed: streamed, retried: forceRefresh)
            } catch {
                if Task.isCancelled { return }
                self.resolving = false
                self.isPlaying = false
                self.errorMessage = error.localizedDescription
                self.skipAfterFailure()
            }
        }
    }

    /// Titre illisible (restriction d'âge, retiré, etc.) : on passe au suivant après un court instant,
    /// le temps que le message d'erreur soit lisible.
    private func skipAfterFailure() {
        guard failureStreak < 3, index + 1 < queue.count else { return }
        failureStreak += 1
        let failedId = current?.id
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, !Task.isCancelled, self.current?.id == failedId,
                  self.errorMessage != nil, !self.isPlaying else { return }
            self.index += 1
            self.loadCurrent()
        }
    }

    private func attach(_ item: AVPlayerItem, for track: Track, streamed: Bool, retried: Bool) {
        // Ces flux MP4 fragmentés annoncent environ le double de leur durée : AVPlayer ne signalerait
        // jamais la fin et l'horloge continuerait dans le vide. On fixe donc la fin à la durée connue.
        if let known = knownDuration, known > 0 {
            item.forwardPlaybackEndTime = CMTime(seconds: known + 0.5, preferredTimescale: 600)
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.trackEnded() }
        }

        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            let status = observed.status
            let seconds = observed.duration.seconds
            let message = observed.error?.localizedDescription
            Task { @MainActor in
                self?.itemStatusChanged(status, duration: seconds, message: message,
                                        streamed: streamed, retried: retried)
            }
        }

        player.replaceCurrentItem(with: item)
        resolving = false
        activateSession()
        player.play()
    }

    private func itemStatusChanged(_ status: AVPlayerItem.Status, duration seconds: Double,
                                   message: String?, streamed: Bool, retried: Bool) {
        switch status {
        case .readyToPlay:
            failureStreak = 0
            if knownDuration == nil, seconds.isFinite, seconds > 0 { duration = seconds }
            updateNowPlaying()
        case .failed:
            // Une URL de flux expirée donne souvent une erreur : on redemande une URL fraîche une fois.
            if streamed && !retried {
                loadCurrent(forceRefresh: true)
            } else {
                resolving = false
                isPlaying = false
                errorMessage = message ?? "Lecture impossible."
                skipAfterFailure()
            }
        default:
            break
        }
    }

    // MARK: Fin de piste et enchaînement

    private func trackEnded() {
        guard !endHandled else { return }
        endHandled = true
        if repeatMode == .one {
            seek(to: 0)
            player.play()
            return
        }
        advance(automatic: true)
    }

    private func advance(automatic: Bool) {
        if index + 1 < queue.count {
            index += 1
            loadCurrent()
        } else if repeatMode == .all, !queue.isEmpty {
            index = 0
            loadCurrent()
        } else if autoplay, let last = current {
            extendWithRadio(from: last)
        } else if automatic {
            player.pause()
            seek(to: 0)
        } else {
            seek(to: 0)
        }
    }

    /// Fin de file : on poursuit avec des titres proches du dernier morceau joué.
    private func extendWithRadio(from last: Track) {
        radioTask?.cancel()
        resolving = true
        radioTask = Task { [weak self] in
            guard let self else { return }
            let known = Set(self.queue.map(\.id))
            let fresh = ((try? await YouTubeService.shared.radio(for: last.id)) ?? [])
                .filter { !known.contains($0.id) }
            if Task.isCancelled { return }
            self.resolving = false
            if fresh.isEmpty {
                self.player.pause()
                self.seek(to: 0)
                return
            }
            self.queue.append(contentsOf: fresh)
            self.index += 1
            self.loadCurrent()
        }
    }

    // MARK: Observation du lecteur

    private func observePlayer() {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor in
                guard let self, seconds.isFinite else { return }
                if let known = self.knownDuration, known > 0 {
                    self.currentTime = min(seconds, known)
                    // Filet de sécurité si la notification de fin n'arrive pas.
                    if seconds >= known + 1.5, self.isPlaying { self.trackEnded() }
                } else {
                    self.currentTime = seconds
                }
            }
        }

        controlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] observed, _ in
            let status = observed.timeControlStatus
            Task { @MainActor in
                guard let self else { return }
                self.isPlaying = status != .paused
                self.buffering = status == .waitingToPlayAtSpecifiedRate
                self.updateNowPlaying()
            }
        }
    }

    // MARK: Session audio et commandes à distance

    private func configureSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap {
                AVAudioSession.InterruptionType(rawValue: $0)
            }
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map { AVAudioSession.InterruptionOptions(rawValue: $0) }
            Task { @MainActor in
                guard let self else { return }
                if type == .ended, options?.contains(.shouldResume) == true, self.player.currentItem != nil {
                    self.player.play()
                }
            }
        }

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap {
                AVAudioSession.RouteChangeReason(rawValue: $0)
            }
            Task { @MainActor in
                if reason == .oldDeviceUnavailable { self?.player.pause() }
            }
        }
    }

    private func activateSession() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.player.play() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.player.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                return .commandFailed
            }
            Task { @MainActor in self?.seek(to: position) }
            return .success
        }
    }

    // MARK: Écran verrouillé

    private func loadArtwork(for track: Track) {
        guard let url = track.thumbnail else { return }
        Task { [weak self] in
            guard let image = await ImageLoader.shared.image(for: url) else { return }
            guard let self, self.current?.id == track.id else { return }
            self.artwork = Self.makeArtwork(image)
            self.updateNowPlaying()
        }
    }

    /// Hors acteur : MediaPlayer rappelle ce bloc depuis une file d'arrière-plan.
    nonisolated private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func updateNowPlaying() {
        guard let track = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let album = track.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
