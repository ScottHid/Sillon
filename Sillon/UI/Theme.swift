import SwiftUI
import Observation

enum Theme {
    static let accent = Color(red: 0.93, green: 0.29, blue: 0.20)
}

/// État d'interface partagé (lecteur plein écran).
@MainActor
@Observable
final class UIState {
    var showPlayer = false
    var showSettings = false
    /// Incrémenté à la connexion ou déconnexion YouTube, pour recharger l'accueil.
    var accountVersion = 0
}

enum LoadState: Equatable {
    case idle
    case loading
    case failed(String)
    case loaded
}

struct Artwork: View {
    let url: URL?
    var size: CGFloat?
    var corner: CGFloat = 8
    var circle = false

    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(Color(.secondarySystemFill))
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: (size ?? 80) * 0.32))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: size, height: size)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: corner, style: .continuous)))
            .task(id: url) {
                guard let url else {
                    image = nil
                    return
                }
                image = await ImageLoader.shared.image(for: url)
            }
    }
}

struct ErrorState: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Impossible de charger", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Réessayer", action: retry)
                .buttonStyle(.bordered)
        }
    }
}

struct SectionTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.title3.weight(.semibold))
    }
}
