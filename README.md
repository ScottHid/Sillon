# Sillon

Lecteur et téléchargeur de musique YouTube Music pour iPhone. Tout tourne sur l'appareil, sans serveur.

- Accueil avec recommandations (personnalisées si tu connectes ton compte YouTube)
- Recherche de titres, albums, artistes et playlists, avec suggestions
- Collage d'un lien YouTube dans la recherche pour récupérer le titre ou la playlist
- Pages artiste, album et playlist
- Téléchargement de l'audio seul (AAC, `.m4a`), sans vidéo ni pochette dans le fichier
- Lecteur avec file d'attente, mélange, répétition, écran verrouillé, lecture en arrière-plan
- Lecture automatique : quand la file se termine, l'app enchaîne avec des titres proches
- Bibliothèque : téléchargements, favoris, playlists locales
- Les fichiers apparaissent dans l'app Fichiers (Sur mon iPhone > Sillon)

Cible : iOS 17 minimum, SwiftUI, aucune dépendance externe.

## Compiler sans Mac

Le projet est décrit par `project.yml` (XcodeGen). Un workflow GitHub Actions génère le projet Xcode, compile sans signature et publie un `.ipa`.

1. Crée un dépôt GitHub (privé) et pousse ce dossier dedans.
2. Onglet Actions, workflow « Build IPA », puis « Run workflow » (il se lance aussi à chaque push sur `main`).
3. Quand il est vert, télécharge l'artefact `Sillon-ipa` et dézippe-le pour obtenir `Sillon.ipa`.
4. Installe `Sillon.ipa` sur l'iPhone avec [Sideloadly](https://sideloadly.io) ou [AltStore](https://altstore.io) depuis Windows, avec ton Apple ID.

Si le workflow échoue, télécharge l'artefact `build-log` : c'est le journal de compilation.

## Mises à jour depuis l'iPhone (source AltStore)

À chaque push sur `main`, le workflow publie aussi `Sillon.ipa` et un fichier `altstore.json` dans la release `latest`. Dépôt public requis : AltStore doit pouvoir lire ces fichiers sans te connecter.

1. Dans AltStore, onglet Sources, ajoute la source : `https://github.com/ScottHid/Sillon/releases/download/latest/altstore.json`
2. Installe Sillon depuis cette source.
3. Ensuite, quand un nouveau build est publié, AltStore affiche la mise à jour dans Mes apps : un geste suffit, sans PC ni zip.

La version de l'app est `1.0.<numéro du run>`, ce qui permet à AltStore de savoir quelle version est la plus récente.

## Renouvellement tous les 7 jours

Avec un Apple ID gratuit, l'app expire au bout de 7 jours. AltStore la renouvelle tout seul quand l'iPhone et le PC (avec AltServer) sont sur le même Wi-Fi. Sinon : AltStore, onglet Mes apps, Rafraîchir.

Dans Réglages, la section Renouvellement affiche le nombre de jours restants (lu dans le profil de signature embarqué) et peut envoyer une notification la veille de l'expiration.

## Sur un Mac

```
brew install xcodegen
xcodegen generate
open Sillon.xcodeproj
```

Choisis ton équipe de signature dans Signing & Capabilities, puis lance sur l'iPhone.

## Comment ça marche

- `Core/InnerTube.swift` appelle l'API interne de YouTube Music (client `WEB_REMIX`) pour l'accueil, la recherche, les pages et la radio.
- Le flux audio vient du client `VISIONOS` : il renvoie des URLs directes, sans token de preuve d'origine ni déchiffrement de signature. Le téléchargement lit le fichier par blocs de 1 Mo.
- `Core/Parsers.swift` lit les réponses JSON de façon tolérante. Le schéma de YouTube change souvent, un décodage strict casserait vite.
- `Player/PlayerEngine.swift` lit le fichier local s'il existe, sinon le flux en streaming.

## Format audio

YouTube sert l'audio en AAC 128 kbps (`.m4a`) ou en Opus. L'app garde l'AAC tel quel, sans réencodage : pas de perte de qualité et lecture native sur iPhone. Le MP3 demanderait de convertir le fichier, ce qui exige ffmpeg ou un serveur. Le `.m4a` se lit partout (Musique, Fichiers, VLC) et se convertit en MP3 sur PC si besoin.

## Quand la lecture casse

YouTube retire régulièrement des clients de son API. Les constantes du client sont dans `YTClient.visionOS` (`Core/InnerTube.swift`). Compare-les avec la table `INNERTUBE_CLIENTS` de [yt-dlp](https://github.com/yt-dlp/yt-dlp/blob/master/yt_dlp/extractor/youtube/_base.py), qui est mise à jour en général le jour même.

## Connexion au compte YouTube

Facultative. La connexion ouvre une page Google dans l'app, puis garde uniquement les cookies `youtube.com` dans le Keychain. Elle sert à personnaliser l'accueil et à lister tes playlists. Le téléchargement n'en dépend pas. Google refuse parfois les connexions faites dans une web view : dans ce cas, utilise l'app sans compte.

## Usage

Projet personnel. Télécharger des contenus protégés peut contrevenir aux conditions d'utilisation de YouTube et au droit d'auteur. Apple n'accepterait pas l'app sur l'App Store : elle est faite pour être installée en sideload.
