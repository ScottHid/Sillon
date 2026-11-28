import SwiftUI
import WebKit

struct SettingsView: View {
    @Environment(Library.self) private var library
    @Environment(PlayerEngine.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(\.dismiss) private var dismiss

    @State private var showLogin = false
    @State private var confirmDelete = false
    @State private var signedIn = AuthStore.isSignedIn
    @AppStorage(RenewalReminder.defaultsKey) private var reminder = true
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var player = player
        NavigationStack {
            Form {
                Section {
                    if signedIn {
                        Label("Compte YouTube connecté", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.primary, Theme.accent)
                        Button("Se déconnecter", role: .destructive) {
                            AuthStore.signOut()
                            signedIn = false
                            ui.accountVersion += 1
                        }
                    } else {
                        Button("Connecter mon compte YouTube") { showLogin = true }
                    }
                } header: {
                    Text("Compte")
                } footer: {
                    Text("Facultatif. La connexion personnalise l'accueil et affiche tes playlists YouTube Music. Le téléchargement fonctionne sans compte.")
                }

                if let days = Signature.daysLeft {
                    Section {
                        LabeledContent("Installation valide encore") {
                            Text(days <= 1 ? "moins d'un jour" : "\(days) jours")
                                .foregroundStyle(days <= 2 ? Color.red : Color.secondary)
                        }
                        Toggle("Me prévenir la veille", isOn: $reminder)
                            .onChange(of: reminder) { _, _ in
                                Task { await RenewalReminder.refresh() }
                            }
                        Button("Ouvrir AltStore") {
                            if let url = URL(string: "altstore://") { openURL(url) }
                        }
                    } header: {
                        Text("Renouvellement")
                    } footer: {
                        Text("Avec un Apple ID gratuit, l'app doit être renouvelée tous les 7 jours : dans AltStore, onglet Mes apps, puis Rafraîchir. AltStore peut le faire seul quand l'iPhone et le PC sont sur le même Wi-Fi.")
                    }
                }

                Section("Lecture") {
                    Toggle("Lecture automatique", isOn: $player.autoplay)
                }

                Section {
                    LabeledContent("Titres téléchargés", value: "\(library.downloads.count)")
                    LabeledContent("Espace utilisé", value: Format.bytes(library.totalBytes))
                    Button("Supprimer tous les téléchargements", role: .destructive) {
                        confirmDelete = true
                    }
                    .disabled(library.downloads.isEmpty)
                } header: {
                    Text("Stockage")
                } footer: {
                    Text("Les titres sont enregistrés en audio seul (AAC, .m4a), sans pochette ni vidéo. Ils apparaissent dans l'app Fichiers, dans Sur mon iPhone > Sillon.")
                }

                Section("À propos") {
                    Text("Sillon est prévu pour un usage personnel. Télécharger un contenu protégé peut contrevenir aux conditions de YouTube et au droit d'auteur : à toi de vérifier ce que tu as le droit de conserver.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
            .sheet(isPresented: $showLogin) {
                LoginView {
                    signedIn = AuthStore.isSignedIn
                    ui.accountVersion += 1
                }
            }
            .confirmationDialog("Supprimer tous les téléchargements ?", isPresented: $confirmDelete,
                                titleVisibility: .visible) {
                Button("Supprimer", role: .destructive) {
                    player.stop()
                    library.removeAllDownloads()
                }
            } message: {
                Text("Les fichiers audio seront effacés de cet iPhone. Cette action est définitive.")
            }
        }
    }
}

/// Connexion Google dans une web view : seuls les cookies YouTube sont conservés (Keychain).
struct LoginView: View {
    var onSignedIn: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            LoginWebView {
                onSignedIn()
                dismiss()
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("Connexion")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
            }
        }
    }
}

private struct LoginWebView: UIViewRepresentable {
    var onFinished: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinished: onFinished) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        if let url = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fmusic.youtube.com%2F") {
            view.load(URLRequest(url: url))
        }
        view.navigationDelegate = context.coordinator
        context.coordinator.start(watching: view)
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
    }

    /// Surveille les cookies toutes les 1,5 s : la connexion Google se termine sur plusieurs pages
    /// et les cookies YouTube n'arrivent pas toujours au moment où une page finit de charger.
    final class Coordinator: NSObject, WKNavigationDelegate {
        let onFinished: () -> Void
        private var done = false
        private var forcedYouTube = false
        private var timer: Timer?
        private weak var webView: WKWebView?

        init(onFinished: @escaping () -> Void) {
            self.onFinished = onFinished
        }

        func start(watching webView: WKWebView) {
            self.webView = webView
            timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                self?.check()
            }
        }

        func stop() {
            timer?.invalidate()
            timer = nil
        }

        /// Empêche iOS d'ouvrir l'app YouTube Music à la fin de la connexion (liens universels) :
        /// la navigation reste dans la web view. La valeur 3 est « autoriser sans tenter le lien d'app ».
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let noAppLink = WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2)
            decisionHandler(noAppLink ?? .allow)
        }

        private func check() {
            guard !done, let webView else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                DispatchQueue.main.async { self?.evaluate(cookies) }
            }
        }

        private func evaluate(_ cookies: [HTTPCookie]) {
            guard !done else { return }
            let sessionNames: Set<String> = ["SAPISID", "__Secure-3PAPISID"]

            let youtube = cookies.filter { $0.domain.contains("youtube.com") }
            if youtube.contains(where: { sessionNames.contains($0.name) }) {
                done = true
                stop()
                AuthStore.cookieHeader = youtube.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                onFinished()
                return
            }

            // Connecté chez Google mais pas encore sur YouTube : on ouvre YouTube Music pour récupérer ses cookies.
            let signedInGoogle = cookies.contains { $0.domain.contains("google.com") && sessionNames.contains($0.name) }
            if signedInGoogle, !forcedYouTube, let url = URL(string: "https://music.youtube.com/") {
                forcedYouTube = true
                webView?.load(URLRequest(url: url))
            }
        }
    }
}
