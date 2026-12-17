<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="Icono de GestureHub">

# GestureHub

### Toca el Simulator como si lo tuvieras en la mano.

Una app para macOS que envía **multitáctil real** al Simulator de Xcode y gestiona tus dispositivos desde un **Simulator Hub unificado**.<br>
Gestos con 10 dedos, escenario 3D con bisagra del iPhone Duo, congelación instantánea con 0 % de CPU, OCR con Vision en 0,26 s y simulación de red sin proxy,<br>
además de automatización remota por CLI y MCP v2 desde el navegador, Linux y Windows en un solo lugar.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · **Español** · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#instalación)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (8 domain tools)](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#agentes-de-ia-y-mcp)
[![Contributors](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#colaboradores)

**[Sitio web](https://froloth.github.io/GestureHub/es/)** · **[Guía de uso](https://froloth.github.io/GestureHub/es/guide/)** · **[Blog](https://froloth.github.io/GestureHub/es/blog/)** · **[Descargar](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Notas técnicas](ARCHITECTURE.md)** · **[Registro de capacidades](docs/CAPABILITY_LEDGER.md)** · **[Temas](https://github.com/Froloth/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="Ventana principal de GestureHub: la pantalla de un iPhone en el centro, la barra de herramientas a la izquierda y el inspector a la derecha configurando un gesto de pellizco">
</picture>

</div>

<br>

## Por qué GestureHub

La ventana de dispositivos de Xcode y el Simulator se quedan en **dos** dedos. Los gestos por coordenadas de XCUITest también se quedan en el pellizco y la rotación con dos dedos.
GestureHub generaliza la misma vía de entrada que usa Xcode, elimina el límite de dedos y convierte lo que haces a mano en algo que puedes repetir, grabar y verificar.

|  | Simulator · ventana de dispositivos | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| Tocar, deslizar y pellizcar con 3 o más dedos | - | - | **✓** (hasta 10) |
| Gestos de borde del sistema | ✓ | - | **✓** |
| Control directo de varios dedos con el ratón | hasta 2 | - | **✓** |
| Grabar, reproducir, escenarios | - | en código | **✓** |
| Pruebas de regresión visual (imágenes de referencia) | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| Servidor MCP para agentes de IA (árbol AX, WebInspector, relevo) | - | - | **✓** |
| Congelación instantánea con 0 % de CPU (&lt;10 ms) · instantáneas APFS CoW · caché de instalación &lt;5 ms | - | - | **✓** |
| OCR con Vision en 0,26 s · simulación de red `URLSession` sin proxy · perfilador de CPU | - | - | **✓** |
| Escenario 3D con bisagra del iPhone Duo · Mover 1:1 · Vista frontal (`⌥⌘0`) · Restablecer (`⌘0`) | en parte | - | **✓** |
| Web Hub y MCP remotos sin VM en Linux · Windows · navegador | - | - | **✓** |
| Automatización en iPhone · iPad · Apple Watch físicos | - | ✓ | **✓** (HID · XCTest) |
| Mirada, pellizco y pellizco a dos manos en Vision Pro | ✓ | en parte | **✓** |

## Funciones

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ Muchos dedos, un solo ratón
Haz ⇧-clic para fijar dedos y luego arrastra para moverlos todos juntos. ⌥ pellizca y rota, ⌘ mueve un solo dedo por separado. El pellizco y la rotación del trackpad se convierten directamente en dos dedos.

### 🎯 Nueve gestos precisos
Tocar, mantener pulsado, arrastrar, deslizar, pellizcar, rotar, pellizcar + rotar, borde, arrastrar y soltar. Ajusta el radio, el ángulo, la duración y el easing con valores numéricos y previsualiza la trayectoria.

### ⏺️ Grabar y reproducir
Graba lo que haces a mano como un escenario y luego combina gestos, botones, entrada de texto, comprobaciones de pantalla, una barra de estado fija y la ubicación en un solo flujo.

### 🧭 Árbol AX, WebInspector y SensorReplay
Lee el árbol de accesibilidad del simulador con deltas compactos, acciones sobre elementos y capturas con guías numeradas. Inspecciona páginas `WKWebView` sin Safari (con ocultación automática de secretos) y prepara líneas temporales de sensores multicanal con el SDK `SensorReplay` bajo licencia MIT.

</td>
<td width="50%" valign="top">

### 🧪 Pruebas, diagnóstico y ejecución turbo
Congelación instantánea con 0 % de CPU (`freeze`), instantáneas APFS Copy-on-Write (`saved`), caché de instalación Mach-O `LC_UUID` `<5 ms` (`app-cache`), toque por texto mediante OCR con Vision en 0,26 s (`ocr tap`), captura de red `URLSession` y simulación de fallos sin proxy (`net`), perfilador de CPU Speedscope (`profile`), auditorías de accesibilidad HIG (`ax audit`), JUnit, exportación a XCUITest y monkey tests con semilla.

### 🥽 Plegable 3D, Vision Pro, dispositivos físicos y Web Hub
Escenario 3D con bisagra de 31 huesos para el iPhone Duo (pantallas en vivo sin copia en 0,05 ms, raycast 3D con skinning óseo, círculos multitáctiles `⌥`/`⌥⇧` proyectados, botones físicos 3D de titanio, movimiento 1:1 del dispositivo, `⌥⌘0` Vista frontal y `⌘0` Restablecer valores predeterminados, Captura dual), botones de iPhone/iPad, corona y enlace del Watch, mando del TV, mirada y pellizco en Vision Pro, control físico mediante CoreDevice HID y runner XCTest cifrado, además de un Web Hub integrado (`serve`) y `gesturectl-remote` para Linux, Windows y navegadores.

### 🤖 MCP v2 listo para agentes y presupuestos
8 herramientas de dominio MCP v2 multiplexadas por acción (esquema de herramientas un 48 % menor, JSON estructurado + resúmenes compactos, capturas JPEG 1x, `--legacy-tools` para las 41 herramientas originales), presupuestos automáticos de arranque de RAM y disco del host, detección de herramientas externas y relevo cortés entre agentes.

### 🎨 Colores que ya conoces
Dracula, Nord, Tokyo Night, Catppuccin, Gruvbox, Solarized, One Dark, GitHub. Un tema es un único archivo JSON, así que puedes crear y compartir los tuyos.

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Pestaña Escenario con el tema Dracula">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Pestaña Dispositivo con el tema Catppuccin Latte">
</div>

## Instalación

1. **[Descargar GestureHub.dmg](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Abre el DMG y arrastra GestureHub a la carpeta Aplicaciones.
3. Arranca un simulador y abre GestureHub. También puedes arrancar un dispositivo desde el menú de dispositivos de la barra de herramientas.

¿Es tu primera vez con GestureHub? La [guía de uso](https://froloth.github.io/GestureHub/es/guide/) explica el control directo, los escenarios y cómo conectar `gesturectl` y MCP.

> [!NOTE]
> **Requisitos**: macOS 26 o posterior, un Mac con Apple Silicon, Xcode con runtimes de simulador (probado con Xcode 27.3).
> La app está firmada con un Developer ID y notarizada por Apple. Usa directamente los frameworks de simulador de Xcode, por eso se distribuye aquí y no en la App Store.
> La app está disponible en 16 idiomas y sigue el idioma de tu Mac. También puedes elegirlo en Ajustes > General.

## Control directo

Usa el ratón o el trackpad sobre la pantalla central y el movimiento llega al simulador como multitáctil. La barra de ayuda de arriba te indica qué harán las teclas modificadoras que estás pulsando, y cada dedo que toca muestra su número y su rastro.

| Entrada | Resultado |
| --- | --- |
| **Arrastrar** | Toca con tantos dedos uno al lado del otro como se haya fijado en la barra de herramientas de la izquierda (⌘1-⌘5) |
| **⇧-clic** | Fija un dedo ahí (hasta 10). ⇧-clic sobre un dedo fijado lo quita, ⇧-arrastrar lo mueve |
| Arrastrar *(con dedos fijados)* | Todos los dedos fijados se mueven juntos. Un clic normal es un toque con N dedos |
| **⌥-arrastrar** | Pellizca y rota (alrededor del centro de los dedos fijados, si los hay) |
| **⌘-arrastrar** *(con dedos fijados)* | Los dedos fijados siguen apoyados y solo se mueve el dedo del cursor |
| **⌥⇧-arrastrar** | Mueve varios dedos en paralelo |
| Arrastrar desde un borde | Gestos del sistema como el indicador de inicio y el Centro de notificaciones (mantén ⌃ para desactivarlos) |
| Trackpad | Pellizco y rotación como dos dedos, desplazamiento como arrastre con un dedo |
| Clic derecho | Fijar un dedo, tocar o mantener pulsado, definir el punto de inicio de un gesto, copiar coordenadas |
| Teclado | Haz clic en la pantalla y escribe para enviar teclas al dispositivo (incluida la entrada en coreano) |
| Esc | Quita todos los dedos fijados |
| **Arrastrar con clic derecho · ⇧ desplazamiento** *(3D Duo)* | Mueve la posición del modelo 3D a escala 1:1 (o selecciona el modo **Mover** en la barra 3D inferior) |
| **⌥⌘0 · ⌘0** | **⌥⌘0** devuelve la vista 3D girada/movida al centro frontal manteniendo la bisagra; **⌘0** restablece rotación, bisagra (180°), vista y posición 3D, dedos fijados y estado congelado a sus valores predeterminados |

**Vision Pro**: el clic mira y pellizca, ⌥-arrastrar es un pellizco a dos manos, ⌘-arrastrar orbita el punto de vista, ⌘⌥-arrastrar desplaza el punto de vista y el desplazamiento gira la Digital Crown.

## Línea de comandos y CI

La app incluye `gesturectl`, que usa el mismo motor (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # deslizar hacia arriba con tres dedos
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # pellizcar hacia dentro con cinco dedos
gesturectl ax describe                                   # árbol de accesibilidad (o delta compacto)
gesturectl ax tap --label "Sign In"                      # tocar por etiqueta / identificador / rol AX
gesturectl ax audit                                      # auditoría automática de accesibilidad HIG (áreas de 44pt, etiquetas)
gesturectl ocr tap "Sign In"                             # extracción de texto OCR con Vision en 0,26 s y toque inmediato
gesturectl freeze && gesturectl thaw                     # congelación instantánea con 0 % de CPU y reanudación en <10 ms
gesturectl saved save clean-auth                         # instantánea inmediata del simulador con APFS Copy-on-Write
gesturectl net mock-add "/api/pay" --status 503          # simulación de fallos de URLSession en proceso y sin proxy
gesturectl profile com.example.App --secs 5 --out p.json # perfilador de muestreo de CPU compatible con Speedscope
gesturectl serve --port 8080 --lan                       # Web Hub en vivo + enlaces para compartir + /api/mcp remoto
scripts/gesturectl-remote --url http://mac:8080 list     # puente remoto de CLI y MCP en Linux, Windows y WSL
gesturectl logs com.example.App --seconds 5              # transmitir registros unificados de la app
gesturectl webinspector list                             # destinos WKWebView sin Safari (sim y USB)
gesturectl budget --json                                 # presupuesto de arranque del host y titulares
gesturectl physical list                                 # iPhone / iPad / Watch físicos conectados
gesturectl run login.json --junit report.xml             # ejecutar un escenario como prueba, salida JUnit
gesturectl run login.json --all-devices                  # en cada dispositivo arrancado, uno tras otro
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` termina con un código distinto de cero si falla, así que encaja directamente en GitHub Actions o Jenkins.

## Agentes de IA y MCP

`gesturectl mcp` ejecuta un servidor **MCP v2** eficiente en tokens con 8 herramientas de dominio multiplexadas por acción (`device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`) que reducen `tools/list` en un 48 %, devuelven `structuredContent` con resúmenes de una línea, admiten capturas JPEG 1x con guías AX numeradas opcionales e incluyen deltas AX en las respuestas de acción (`describe: true`). Pasa `--legacy-tools` para mantener por nombre las 41 herramientas originales. Se incluye una skill lista para usar en [`skills/gesturehub/`](skills/gesturehub/SKILL.md).

**Las concesiones de dispositivos, los presupuestos y el relevo cooperativo** evitan que varios agentes y personas colisionen en el mismo simulador: los presupuestos de RAM y disco del host evitan arranques descontrolados (reservando siempre una ranura para Xcode Previews), las ejecuciones externas de `xcodebuild` y `simctl` se detectan de forma segura, los dispositivos protegidos o manejados por una persona nunca se toman, y los agentes pueden solicitar o ceder dispositivos con cortesía mediante `handoff`.

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## Temas

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="Ajustes de temas">

Elige uno en Ajustes (⌘,) > **Temas**, o cambia rápidamente desde Visualización > Tema.

- Básicos: Sistema, Claro, Oscuro
- 12 paletas de herramientas para desarrolladores: Catppuccin Latte y Mocha, Dracula, GitHub Dark y Light, Gruvbox Dark y Light, Nord, One Dark, Solarized Dark y Light, Tokyo Night
- **Translucidez**: el escritorio se ve a través del lienzo detrás del dispositivo. Se desactiva cuando "Reducir transparencia" está activado.
- **Explorar temas**: instala temas directamente desde el repositorio público [gesturehub-themes](https://github.com/Froloth/gesturehub-themes), o suelta un archivo `.ghtheme` sobre la app.

¿Has creado tu propio tema? Envíalo como pull request al repositorio de temas.

<br clear="right">

## Compilar desde el código fuente

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # compila y abre build/GestureHub.app
swift test                       # pruebas unitarias
```

- DMG de release (firmado y notarizado): `./scripts/package-release.sh`
- Cómo funciona, vías de entrada por dispositivo, limitaciones: **[ARCHITECTURE.md](ARCHITECTURE.md)** y **[Registro de capacidades](docs/CAPABILITY_LEDGER.md)**

| Carpeta | Qué hace |
| --- | --- |
| `Sources/GestureHub` | App nativa Simulator Hub de 3 columnas para macOS 26 (SwiftUI · escenario plegable 3D en SceneKit) |
| `Sources/gesturectl` | Herramienta de línea de comandos y servidor MCP v2 / legacy |
| `scripts/gesturectl-remote` | Puente remoto de CLI y HTTP `/api/mcp` sin dependencias para Linux, Windows (`.cmd`) y WSL |
| `Sources/GestureKit` | Motor de gestos, congelación con 0 % de CPU, OCR con Vision, simulación de red sin proxy, perfilador, instantáneas APFS, Web Hub, árbol AX, presupuestos/relevo, WebInspector, puente de dispositivos físicos, servidor MCP |
| `Sources/SimBridge` | Capa en Objective-C para CoreSimulator, SimulatorKit, AccessibilityPlatformTranslation y Vision |
| `Packages/ViewInspector` | Inspector 3D en Metal de jerarquía de vistas sin TCC para apps de simulador firmadas para depuración |
| `Packages/SensorReplay` | Paquete Swift independiente con licencia MIT para consumir líneas temporales de sensores preparadas dentro de apps iOS/watchOS |
| `PhysicalRunner/` | Runner XCTest cifrado (AES-256-GCM) y firmado por el usuario para iPhone, iPad y Apple Watch físicos |
| `skills/gesturehub/` | Skill de agente y documentación concisa de referencia para flujos MCP v2 |
| `GestureLab/` | App de pruebas para iOS que se instala en el simulador para verificar |
| `site/` · `docs/` | Sitio web, guía de uso y blog de ingeniería en 16 idiomas (GitHub Pages) |

## Conviene saber

- GestureHub depende de **frameworks privados** de Xcode, así que un cambio importante en Xcode puede romperlo. Busca lo que necesita en tiempo de ejecución y te avisa de lo que no está disponible.
- Apple no publica el formato de mensaje para tres o más dedos; se construyó a partir de la observación y se verificó en el runtime de iOS 27.0.
- La automatización de iPhone, iPad y Apple Watch físicos está disponible mediante `gesturectl physical` y la herramienta MCP `physical` (requiere permiso explícito por UUID de sesión y el dispositivo desbloqueado; el bloqueo por código rechaza la entrada pero permite capturas de pantalla).

## Sobre Froloth

**[Froloth](https://github.com/Froloth)** es una organización de código abierto creada por dos desarrolladores iOS apasionados. Nos dedicamos con entusiasmo a crear y compartir mejores entornos y herramientas de desarrollo, y exploramos y construimos activamente plataformas basadas en agentes de IA y flujos de automatización.

## Contribuir

Informa de errores y comparte ideas en [Issues](https://github.com/Froloth/GestureHub/issues). Los pull requests son bienvenidos, y también las traducciones de este README.

## Colaboradores

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Licencia

[GPL-3.0](LICENSE) para GestureHub; [`Packages/SensorReplay`](Packages/SensorReplay/LICENSE) tiene licencia MIT independiente para que las apps puedan integrarlo sin obligaciones GPL. Los iconos del inspector usan [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) y [Lucide](https://github.com/lucide-icons/lucide) (ISC). Consulta [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) para más detalles.

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV y Vision Pro son marcas comerciales de Apple Inc. GestureHub no está afiliado a Apple.
