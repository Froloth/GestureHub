<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="Icône de GestureHub">

# GestureHub

### Manipulez le Simulator comme s'il était dans votre main.

Une app macOS qui envoie du **vrai multi-touch** au Simulator de Xcode.<br>
Balayages à trois doigts, pincements à cinq doigts, regard et pincement sur Vision Pro, le tout depuis votre souris,<br>
et les mêmes gestes automatisés via des scénarios, une CLI et MCP.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · **Français** · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/bbdyno/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/bbdyno/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#installation)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![41 MCP tools](https://img.shields.io/badge/MCP-41%20tools-3ee0d0?style=flat-square)](#agents-ia-et-mcp)
[![Contributors](https://img.shields.io/github/contributors/bbdyno/GestureHub?style=flat-square&color=ff8a5c)](#contributeurs)

**[Site web](https://bbdyno.github.io/GestureHub/)** · **[Télécharger](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Notes techniques](ARCHITECTURE.md)** · **[Thèmes](https://github.com/bbdyno/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="Fenêtre principale de GestureHub : un écran d'iPhone au centre, la barre d'outils à gauche et l'inspecteur à droite en train de configurer un pincement">
</picture>

</div>

<br>

## Pourquoi GestureHub

La fenêtre des appareils de Xcode et le Simulator s'arrêtent à **deux** doigts. Les gestes par coordonnées de XCUITest s'arrêtent eux aussi au pincement et à la rotation à deux doigts.
GestureHub généralise le chemin d'entrée qu'utilise Xcode, supprime la limite de doigts et transforme ce que vous faites à la main en quelque chose que vous pouvez répéter, enregistrer et vérifier.

|  | Simulator · fenêtre des appareils | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| Toucher, balayer, pincer avec 3 doigts ou plus | - | - | **✓** (jusqu'à 10) |
| Gestes système depuis les bords | ✓ | - | **✓** |
| Contrôle direct de plusieurs doigts à la souris | jusqu'à 2 | - | **✓** |
| Enregistrement, relecture, scénarios | - | dans le code | **✓** |
| Tests de régression visuelle (images de référence) | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| Serveur MCP pour agents IA | - | - | **✓** |
| Regard, pincement et pincement à deux mains sur Vision Pro | ✓ | en partie | **✓** |

## Fonctionnalités

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ Plusieurs doigts, une seule souris
⇧-clic pour fixer des doigts, puis faites glisser pour les déplacer tous ensemble. ⌥ pince et fait pivoter, ⌘ déplace un seul doigt indépendamment. Le pincement et la rotation au trackpad deviennent deux doigts tels quels.

### 🎯 Neuf gestes précis
Toucher, appui long, glisser, balayer, pincer, pivoter, pincer + pivoter, bord, glisser-déposer. Réglez le rayon, l'angle, la durée et l'easing en valeurs numériques et prévisualisez la trajectoire.

### ⏺️ Enregistrer et rejouer
Enregistrez vos manipulations sous forme de scénario, puis combinez gestes, boutons, saisie de texte, vérifications d'écran, barre d'état figée et position en un seul parcours.

</td>
<td width="50%" valign="top">

### 🧪 Les tests au même endroit
Les étapes de vérification d'écran comparent avec des images de référence et conservent une image des différences. Exportez en code XCUITest, générez du JUnit et lancez des monkey tests avec graine.

### 🥽 Tous les appareils, tous les boutons
Boutons latéral, Action et Commande de l'appareil photo sur iPhone et iPad, couronne de la Watch, télécommande de la TV, charnière de l'iPhone pliable, ainsi que regard, pincement et point de vue sur Vision Pro.

### 🎨 Des couleurs que vous connaissez déjà
Dracula, Nord, Tokyo Night, Catppuccin, Gruvbox, Solarized, One Dark, GitHub. Un thème tient dans un seul fichier JSON : vous pouvez créer et partager les vôtres.

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Onglet Scénario avec le thème Dracula">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Onglet Appareil avec le thème Catppuccin Latte">
</div>

## Installation

1. **[Télécharger GestureHub.dmg](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Ouvrez le DMG et faites glisser GestureHub dans le dossier Applications.
3. Démarrez un simulateur et lancez GestureHub. Vous pouvez aussi démarrer un appareil depuis le menu des appareils de la barre d'outils.

Vous découvrez GestureHub ? Le [guide d'utilisation](https://bbdyno.github.io/GestureHub/guide/) présente le contrôle direct, les scénarios et la connexion de `gesturectl` et de MCP.

> [!NOTE]
> **Configuration requise** : macOS 26 ou version ultérieure, un Mac Apple Silicon, Xcode avec les runtimes de simulateur (testé avec Xcode 27.2).
> L'app est signée avec un Developer ID et notarisée par Apple. Elle utilise directement les frameworks de simulateur de Xcode, c'est pourquoi elle est distribuée ici plutôt que sur l'App Store.
> L'app est disponible en 16 langues et suit la langue de votre Mac. Vous pouvez aussi la choisir dans Réglages > Général.

## Contrôle direct

Utilisez la souris ou le trackpad sur l'écran du milieu et le mouvement parvient au simulateur en multi-touch. La barre d'aide en haut indique ce que feront les touches de modification que vous maintenez, et chaque doigt en contact affiche son numéro et sa trace.

| Entrée | Résultat |
| --- | --- |
| **Glisser** | Touche avec autant de doigts côte à côte que réglé dans la barre d'outils de gauche (⌘1-⌘5) |
| **⇧-clic** | Fixe un doigt à cet endroit (jusqu'à 10). ⇧-clic sur un doigt fixé pour le retirer, ⇧-glisser pour le déplacer |
| Glisser *(avec des doigts fixés)* | Tous les doigts fixés se déplacent ensemble. Un simple clic est un toucher à N doigts |
| **⌥-glisser** | Pincer et pivoter (autour du centre des doigts fixés s'il y en a) |
| **⌘-glisser** *(avec des doigts fixés)* | Les doigts fixés restent posés et seul le doigt du curseur bouge |
| **⌥⇧-glisser** | Déplace plusieurs doigts en parallèle |
| Glisser depuis un bord | Gestes système comme l'indicateur d'accueil et le Centre de notifications (maintenez ⌃ pour les désactiver) |
| Trackpad | Pincement et rotation à deux doigts, défilement comme un glisser à un doigt |
| Clic droit | Fixer un doigt, toucher ou appui long, définir le point de départ d'un geste, copier les coordonnées |
| Clavier | Cliquez sur l'écran, puis tapez pour envoyer les touches à l'appareil (saisie coréenne comprise) |
| Esc | Retire tous les doigts fixés |

**Vision Pro** : le clic regarde et pince, ⌥-glisser est un pincement à deux mains, ⌘-glisser tourne autour du point de vue, ⌘⌥-glisser déplace le point de vue, et le défilement tourne la Digital Crown.

## Ligne de commande et CI

L'app inclut `gesturectl`, qui utilise le même moteur (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # balayage vers le haut à trois doigts
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # pincement vers l'intérieur à cinq doigts
gesturectl run login.json --junit report.xml             # exécuter un scénario comme test, sortie JUnit
gesturectl run login.json --all-devices                  # sur chaque appareil démarré, l'un après l'autre
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` se termine avec un code non nul en cas d'échec, il s'intègre donc directement à GitHub Actions ou Jenkins.

## Agents IA et MCP

`gesturectl mcp` est un serveur MCP doté de 41 outils. Un agent réserve un appareil (`acquire_device`) puis touche, balaie, pince, saisit du texte, prend des captures d'écran et exécute des scénarios.
Les **réservations d'appareils** empêchent plusieurs agents et personnes de manipuler le même simulateur en même temps, et un agent ne prend jamais un appareil utilisé par une personne ou marqué comme protégé.

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## Thèmes

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="Réglages des thèmes">

Choisissez-en un dans Réglages (⌘,) > **Thèmes**, ou changez rapidement via Présentation > Thème.

- De base : Système, Clair, Sombre
- 12 palettes d'outils de développement : Catppuccin Latte et Mocha, Dracula, GitHub Dark et Light, Gruvbox Dark et Light, Nord, One Dark, Solarized Dark et Light, Tokyo Night
- **Transparence** : le bureau apparaît à travers le canevas derrière l'appareil. Désactivée quand « Réduire la transparence » est activé.
- **Parcourir les thèmes** : installez des thèmes directement depuis le dépôt public [gesturehub-themes](https://github.com/bbdyno/gesturehub-themes), ou déposez un fichier `.ghtheme` sur l'app.

Vous avez créé votre propre thème ? Proposez-le en pull request sur le dépôt des thèmes.

<br clear="right">

## Compiler depuis les sources

```bash
git clone https://github.com/bbdyno/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # compile et ouvre build/GestureHub.app
swift test                       # tests unitaires
```

- DMG de release (signé et notarisé) : `./scripts/package-release.sh`
- Fonctionnement, chemins d'entrée par appareil, limites : **[ARCHITECTURE.md](ARCHITECTURE.md)**

| Dossier | Rôle |
| --- | --- |
| `Sources/GestureHub` | L'app macOS (SwiftUI) |
| `Sources/gesturectl` | Outil en ligne de commande et serveur MCP |
| `Sources/GestureKit` | Planification et lecture des gestes, scénarios, comparaison d'images, JUnit, export XCUITest |
| `Sources/SimBridge` | Couche Objective-C qui charge CoreSimulator et SimulatorKit à l'exécution |
| `GestureLab/` | App de test iOS installée dans le simulateur pour la vérification |
| `docs/` | Site web (GitHub Pages) |

## Bon à savoir

- GestureHub s'appuie sur des **frameworks privés** de Xcode, donc une évolution majeure de Xcode peut le casser. Il recherche ce dont il a besoin à l'exécution et vous indique ce qui n'est pas disponible.
- Le format des messages pour trois doigts ou plus n'est pas publié par Apple ; il a été reconstitué par observation et vérifié sur le runtime iOS 27.0.
- Les appareils physiques (iPhone en USB ou sans fil) ne sont pas pris en charge.

## Contribuer

Signalez bugs et idées dans les [Issues](https://github.com/bbdyno/GestureHub/issues). Les pull requests sont les bienvenues, tout comme les traductions de ce README.

## Contributeurs

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (120)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Licence

[GPL-3.0](LICENSE). Les icônes de l'inspecteur proviennent de [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) et de [Lucide](https://github.com/lucide-icons/lucide) (ISC). Voir [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) pour plus de détails.

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV et Vision Pro sont des marques d'Apple Inc. GestureHub n'est pas affilié à Apple.
