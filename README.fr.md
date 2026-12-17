<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="Icône de GestureHub">

# GestureHub

### Manipulez le Simulator comme s'il était dans votre main.

Une app macOS qui envoie du **vrai multi-touch** au Simulator de Xcode et gère votre parc depuis un **Simulator Hub unifié**.<br>
Gestes à 10 doigts, scène 3D à charnière de l'iPhone Duo, gel instantané à 0 % CPU, OCR Vision en 0,26 s et simulation réseau sans proxy,<br>
plus l'automatisation distante CLI et MCP v2 depuis le navigateur, Linux et Windows au même endroit.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · **Français** · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#installation)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (8 domain tools)](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#agents-ia-et-mcp)
[![Contributors](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#contributeurs)

**[Site web](https://froloth.github.io/GestureHub/fr/)** · **[Guide d'utilisation](https://froloth.github.io/GestureHub/fr/guide/)** · **[Blog](https://froloth.github.io/GestureHub/fr/blog/)** · **[Télécharger](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Notes techniques](ARCHITECTURE.md)** · **[Registre des capacités](docs/CAPABILITY_LEDGER.md)** · **[Thèmes](https://github.com/Froloth/gesturehub-themes)**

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
| Serveur MCP pour agents IA (arbre AX, WebInspector, relais) | - | - | **✓** |
| Gel instantané à 0 % CPU (&lt;10 ms) · instantanés APFS CoW · cache d'installation &lt;5 ms | - | - | **✓** |
| OCR Vision en 0,26 s · simulation réseau `URLSession` sans proxy · profileur CPU | - | - | **✓** |
| Scène 3D à charnière de l'iPhone Duo · Déplacement 1:1 · Vue de face (`⌥⌘0`) · Réinitialiser (`⌘0`) | en partie | - | **✓** |
| Web Hub et MCP distants sans VM sur Linux · Windows · navigateur | - | - | **✓** |
| Automatisation sur iPhone · iPad · Apple Watch physiques | - | ✓ | **✓** (HID · XCTest) |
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

### 🧭 Arbre AX, WebInspector et SensorReplay
Lisez l'arbre d'accessibilité des simulateurs par deltas compacts, avec actions sur les éléments et captures guidées numérotées. Inspectez des pages `WKWebView` sans Safari (avec masquage automatique des secrets) et préparez des chronologies de capteurs multi-canaux grâce au SDK `SensorReplay` sous licence MIT.

</td>
<td width="50%" valign="top">

### 🧪 Tests, diagnostics et exécution turbo
Gel instantané à 0 % CPU (`freeze`), instantanés APFS Copy-on-Write (`saved`), cache d'installation Mach-O `LC_UUID` `<5 ms` (`app-cache`), toucher par texte via OCR Vision en 0,26 s (`ocr tap`), capture réseau `URLSession` et simulation de pannes sans proxy (`net`), profileur CPU Speedscope (`profile`), audits d'accessibilité HIG (`ax audit`), JUnit, export XCUITest et monkey tests avec graine.

### 🥽 Pliable 3D, Vision Pro, appareils physiques et Web Hub
Scène 3D à charnière de l'iPhone Duo à 31 os (écrans en direct zéro copie en 0,05 ms, raycast 3D à skinning osseux, cercles multi-touch `⌥`/`⌥⇧` projetés, boutons physiques 3D en titane, déplacement 1:1 de l'appareil, `⌥⌘0` Vue de face et `⌘0` Réinitialiser par défaut, Double capture), boutons iPhone/iPad, couronne et jumelage Watch, télécommande TV, regard/pincement Vision Pro, contrôle physique via CoreDevice HID et runner XCTest chiffré, ainsi qu'un Web Hub intégré (`serve`) et `gesturectl-remote` pour Linux, Windows et les navigateurs.

### 🤖 MCP v2 prêt pour les agents et budgets
8 outils de domaine MCP v2 multiplexés par action (schéma d'outils réduit de 48 %, JSON structuré + résumés compacts, captures JPEG 1x, `--legacy-tools` pour les 41 outils d'origine), budgets automatiques de démarrage RAM/disque hôte, détection d'outils externes et relais poli entre agents.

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

1. **[Télécharger GestureHub.dmg](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Ouvrez le DMG et faites glisser GestureHub dans le dossier Applications.
3. Démarrez un simulateur et lancez GestureHub. Vous pouvez aussi démarrer un appareil depuis le menu des appareils de la barre d'outils.

Vous découvrez GestureHub ? Le [guide d'utilisation](https://froloth.github.io/GestureHub/fr/guide/) présente le contrôle direct, les scénarios et la connexion de `gesturectl` et de MCP.

> [!NOTE]
> **Configuration requise** : macOS 26 ou version ultérieure, un Mac Apple Silicon, Xcode avec les runtimes de simulateur (testé avec Xcode 27.3).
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
| **Glisser clic droit · ⇧ défilement** *(3D Duo)* | Déplace la position du modèle 3D à l'échelle 1:1 (ou choisissez le mode **Déplacer** dans la barre 3D inférieure) |
| **⌥⌘0 · ⌘0** | **⌥⌘0** recentre la vue 3D pivotée/déplacée de face en conservant l'angle de charnière ; **⌘0** réinitialise la rotation, la charnière (180°), la vue et la position 3D, les doigts fixés et l'état figé aux valeurs par défaut |

**Vision Pro** : le clic regarde et pince, ⌥-glisser est un pincement à deux mains, ⌘-glisser tourne autour du point de vue, ⌘⌥-glisser déplace le point de vue, et le défilement tourne la Digital Crown.

## Ligne de commande et CI

L'app inclut `gesturectl`, qui utilise le même moteur (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # balayage vers le haut à trois doigts
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # pincement vers l'intérieur à cinq doigts
gesturectl ax describe                                   # arbre d'accessibilité (ou delta compact)
gesturectl ax tap --label "Sign In"                      # toucher par label / identifiant / rôle AX
gesturectl ax audit                                      # audit d'accessibilité HIG automatisé (cibles 44pt, labels)
gesturectl ocr tap "Sign In"                             # extraction de texte OCR Vision en 0,26 s et toucher immédiat
gesturectl freeze && gesturectl thaw                     # gel instantané à 0 % CPU et réveil en <10 ms
gesturectl saved save clean-auth                         # instantané de simulateur immédiat APFS Copy-on-Write
gesturectl net mock-add "/api/pay" --status 503          # simulation de panne URLSession en processus sans proxy
gesturectl profile com.example.App --secs 5 --out p.json # profileur d'échantillonnage CPU compatible Speedscope
gesturectl serve --port 8080 --lan                       # Web Hub en direct + liens de partage + /api/mcp distant
scripts/gesturectl-remote --url http://mac:8080 list     # pont CLI et MCP distant sur Linux, Windows et WSL
gesturectl logs com.example.App --seconds 5              # diffuser les journaux unifiés de l'app
gesturectl webinspector list                             # cibles WKWebView sans Safari (sim et USB)
gesturectl budget --json                                 # budget de démarrage hôte et propriétaires
gesturectl physical list                                 # iPhone / iPad / Watch physiques connectés
gesturectl run login.json --junit report.xml             # exécuter un scénario comme test, sortie JUnit
gesturectl run login.json --all-devices                  # sur chaque appareil démarré, l'un après l'autre
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` se termine avec un code non nul en cas d'échec, il s'intègre donc directement à GitHub Actions ou Jenkins.

## Agents IA et MCP

`gesturectl mcp` lance un serveur **MCP v2** économe en jetons avec 8 outils de domaine multiplexés par action (`device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`) qui réduisent `tools/list` de 48 %, renvoient un `structuredContent` accompagné d'un résumé sur une ligne, prennent en charge les captures JPEG 1x avec repères AX numérotés en option et intègrent les deltas AX dans les réponses d'action (`describe: true`). Passez `--legacy-tools` pour conserver les 41 outils d'origine par leur nom. Une skill prête à l'emploi pour les agents est incluse dans [`skills/gesturehub/`](skills/gesturehub/SKILL.md).

**Les réservations d'appareils, budgets et relais coopératifs** empêchent plusieurs agents et personnes d'entrer en collision sur le même simulateur : des budgets RAM/disque hôte évitent la multiplication des démarrages (en réservant toujours un emplacement pour Xcode Previews), les exécutions externes de `xcodebuild`/`simctl` sont détectées de manière sûre, les appareils protégés ou manipulés par une personne ne sont jamais pris, et les agents peuvent poliment demander ou céder un appareil avec `handoff`.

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
- **Parcourir les thèmes** : installez des thèmes directement depuis le dépôt public [gesturehub-themes](https://github.com/Froloth/gesturehub-themes), ou déposez un fichier `.ghtheme` sur l'app.

Vous avez créé votre propre thème ? Proposez-le en pull request sur le dépôt des thèmes.

<br clear="right">

## Compiler depuis les sources

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # compile et ouvre build/GestureHub.app
swift test                       # tests unitaires
```

- DMG de release (signé et notarisé) : `./scripts/package-release.sh`
- Fonctionnement, chemins d'entrée par appareil, limites : **[ARCHITECTURE.md](ARCHITECTURE.md)** et **[Registre des capacités](docs/CAPABILITY_LEDGER.md)**

| Dossier | Rôle |
| --- | --- |
| `Sources/GestureHub` | App native Simulator Hub à 3 colonnes pour macOS 26 (SwiftUI · scène pliable 3D SceneKit) |
| `Sources/gesturectl` | Outil en ligne de commande et serveur MCP v2 / legacy |
| `scripts/gesturectl-remote` | Pont CLI distant et HTTP `/api/mcp` sans dépendance pour Linux, Windows (`.cmd`) et WSL |
| `Sources/GestureKit` | Moteur de gestes, gel 0 % CPU, OCR Vision, simulation réseau sans proxy, profileur, instantanés APFS, Web Hub, arbre AX, budgets/relais, WebInspector, pont appareils physiques, serveur MCP |
| `Sources/SimBridge` | Couche Objective-C pour CoreSimulator, SimulatorKit, AccessibilityPlatformTranslation et Vision |
| `Packages/ViewInspector` | Inspecteur 3D Metal de hiérarchie de vues sans TCC pour apps de simulateur signées en debug |
| `Packages/SensorReplay` | Paquet Swift indépendant sous licence MIT pour consommer les chronologies de capteurs préparées dans les apps iOS/watchOS |
| `PhysicalRunner/` | Runner XCTest signé par l'utilisateur et chiffré (AES-256-GCM) pour iPhone, iPad et Apple Watch physiques |
| `skills/gesturehub/` | Skill d'agent et documentation concise de référence pour les workflows MCP v2 |
| `GestureLab/` | App de test iOS installée dans le simulateur pour la vérification |
| `site/` · `docs/` | Site web, guide d'utilisation et blog d'ingénierie en 16 langues (GitHub Pages) |

## Bon à savoir

- GestureHub s'appuie sur des **frameworks privés** de Xcode, donc une évolution majeure de Xcode peut le casser. Il recherche ce dont il a besoin à l'exécution et vous indique ce qui n'est pas disponible.
- Le format des messages pour trois doigts ou plus n'est pas publié par Apple ; il a été reconstitué par observation et vérifié sur le runtime iOS 27.0.
- L'automatisation sur iPhone, iPad et Apple Watch physiques est disponible via `gesturectl physical` et l'outil MCP `physical` (elle nécessite une autorisation explicite par UUID de session et un appareil déverrouillé ; un verrouillage par code refuse l'entrée tout en autorisant les captures d'écran).

## À propos de Froloth

**[Froloth](https://github.com/Froloth)** est une organisation open source créée par deux développeurs iOS passionnés. Nous avons à cœur de concevoir et de partager de meilleurs environnements et outils de développement, tout en explorant et en construisant activement des plateformes orientées agents IA et des workflows d'automatisation.

## Contribuer

Signalez bugs et idées dans les [Issues](https://github.com/Froloth/GestureHub/issues). Les pull requests sont les bienvenues, tout comme les traductions de ce README.

## Contributeurs

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Licence

[GPL-3.0](LICENSE) pour GestureHub ; [`Packages/SensorReplay`](Packages/SensorReplay/LICENSE) est placé indépendamment sous licence MIT afin que les apps puissent l'intégrer sans obligations GPL. Les icônes de l'inspecteur proviennent de [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) et de [Lucide](https://github.com/lucide-icons/lucide) (ISC). Voir [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) pour plus de détails.

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV et Vision Pro sont des marques d'Apple Inc. GestureHub n'est pas affilié à Apple.
