import SwiftUI

// MARK: Mini lecteur

struct MiniPlayerInset: ViewModifier {
    @Environment(PlayerEngine.self) private var player

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if let track = player.current {
                MiniPlayer(track: track)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: player.current?.id == nil)
    }
}

extension View {
    func miniPlayerInset() -> some View { modifier(MiniPlayerInset()) }
}

private struct MiniPlayer: View {
    let track: Track

    @Environment(PlayerEngine.self) private var player
    @Environment(UIState.self) private var ui

    var body: some View {
        HStack(spacing: 12) {
            Artwork(url: track.thumbnail, size: 42, corner: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(player.errorMessage ?? track.artist)
                    .font(.caption)
                    .foregroundStyle(player.errorMessage == nil ? Color.secondary : Color.red)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    if player.isLoading && !player.isPlaying {
                        ProgressView()
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 20))
                    }
                }
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 18))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .bottom) {
            GeometryReader { proxy in
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: proxy.size.width * progress, height: 2)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.horizontal, 14)
            }
            .allowsHitTesting(false)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        .onTapGesture { ui.showPlayer = true }
    }

    private var progress: Double {
        guard player.duration > 0 else { return 0 }
        return min(1, max(0, player.currentTime / player.duration))
    }
}

// MARK: Lecteur plein écran

struct NowPlayingView: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(Library.self) private var library
    @Environment(UIState.self) private var ui

    @State private var scrubbing = false
    @State private var scrubValue = 0.0
    @State private var showQueue = false

    var body: some View {
        VStack(spacing: 0) {
            if let track = player.current {
                content(for: track)
            } else {
                Spacer()
                Text("Rien en cours de lecture")
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 28)
        .padding(.bottom, 16)
        .background(Color(.systemBackground))
        .sheet(isPresented: $showQueue) { QueueView() }
        .onChange(of: player.current == nil) { _, empty in
            if empty { ui.showPlayer = false }
        }
    }

    private func content(for track: Track) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Artwork(url: track.thumbnail, corner: 14)
                .shadow(color: .black.opacity(0.18), radius: 24, y: 12)
                .scaleEffect(player.isPlaying ? 1 : 0.9)
                .animation(.spring(response: 0.45, dampingFraction: 0.8), value: player.isPlaying)
            Spacer(minLength: 24)

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                    Text(track.artist)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button {
                    library.toggleLike(track)
                } label: {
                    Image(systemName: library.isLiked(track.id) ? "heart.fill" : "heart")
                        .font(.system(size: 22))
                        .foregroundStyle(library.isLiked(track.id) ? Theme.accent : Color.primary)
                        .frame(width: 40, height: 44)
                }
                .buttonStyle(.plain)
                TrackMenu(track: track, allowArtistNavigation: false)
            }

            if let message = player.errorMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)
            }

            progressBar
                .padding(.top, 18)

            transport
                .padding(.top, 10)

            footer
                .padding(.top, 14)
        }
    }

    private var progressBar: some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { scrubbing ? scrubValue : player.currentTime },
                    set: { scrubValue = $0 }
                ),
                in: 0...max(player.duration, 1)
            ) { editing in
                if editing {
                    scrubValue = player.currentTime
                    scrubbing = true
                } else {
                    player.seek(to: scrubValue)
                    scrubbing = false
                }
            }
            .tint(.primary)
            HStack {
                Text(Format.time(scrubbing ? scrubValue : player.currentTime))
                Spacer()
                Text("-" + Format.time(max(0, player.duration - (scrubbing ? scrubValue : player.currentTime))))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            Button { player.setShuffle(!player.shuffleOn) } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 18))
                    .foregroundStyle(player.shuffleOn ? Theme.accent : Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
            Button { player.previous() } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 28))
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
            Button { player.togglePlayPause() } label: {
                ZStack {
                    if player.isLoading && !player.isPlaying {
                        ProgressView().controlSize(.large)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 40))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 64)
            }
            Button { player.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 28))
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
            Button { player.cycleRepeat() } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.system(size: 18))
                    .foregroundStyle(player.repeatMode == .off ? Color.secondary : Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }

    private var footer: some View {
        HStack {
            if let track = player.current {
                DownloadButton(track: track)
            }
            Spacer()
            sleepMenu
            Button { showQueue = true } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 20))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
        }
    }

    private var sleepMenu: some View {
        Menu {
            ForEach([15, 30, 45, 60], id: \.self) { minutes in
                Button("\(minutes) minutes") { player.setSleepTimer(minutes: minutes) }
            }
            if player.sleepEnd != nil {
                Button("Désactiver le minuteur", role: .destructive) { player.setSleepTimer(minutes: nil) }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: player.sleepEnd == nil ? "moon" : "moon.fill")
                    .font(.system(size: 20))
                if let end = player.sleepEnd {
                    Text(end, style: .timer)
                        .font(.caption.monospacedDigit())
                }
            }
            .foregroundStyle(player.sleepEnd == nil ? Color.primary : Theme.accent)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Minuteur de sommeil")
    }
}

// MARK: File d'attente

struct QueueView: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let current = player.current {
                    Section("En cours") {
                        TrackRow(track: current, context: [current], allowArtistNavigation: false)
                    }
                }
                Section {
                    ForEach(Array(player.upcoming.enumerated()), id: \.offset) { offset, track in
                        let position = player.index + 1 + offset
                        Button {
                            player.jump(to: position)
                        } label: {
                            HStack(spacing: 12) {
                                Artwork(url: track.thumbnail, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title).lineLimit(1)
                                    Text(track.artist)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button(role: .destructive) {
                                player.removeFromQueue(at: position)
                            } label: {
                                Label("Retirer", systemImage: "minus.circle")
                            }
                        }
                    }
                    .onMove { source, destination in
                        player.moveUpcoming(from: source, to: destination)
                    }
                } header: {
                    HStack {
                        Text("À suivre")
                        Spacer()
                        if !player.upcoming.isEmpty {
                            Button("Vider") { player.clearUpcoming() }
                                .font(.footnote)
                        }
                    }
                } footer: {
                    if player.autoplay {
                        Text("La lecture se poursuit ensuite avec des titres similaires.")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("File d'attente")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EditButton()
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
