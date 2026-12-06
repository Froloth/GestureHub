<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="Icono de GestureHub">

# GestureHub

### Toca el Simulator como si lo tuvieras en la mano.

Una app para macOS que envía **multitáctil real** al Simulator de Xcode.<br>
Deslizamientos con tres dedos, pellizcos con cinco, mirada y pellizco en Vision Pro, todo desde el ratón,<br>
y los mismos gestos automatizados con escenarios, una CLI y MCP.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · **Español** · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/bbdyno/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/bbdyno/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#instalación)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![41 MCP tools](https://img.shields.io/badge/MCP-41%20tools-3ee0d0?style=flat-square)](#agentes-de-ia-y-mcp)
[![Contributors](https://img.shields.io/github/contributors/bbdyno/GestureHub?style=flat-square&color=ff8a5c)](#colaboradores)

**[Sitio web](https://bbdyno.github.io/GestureHub/)** · **[Descargar](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Notas técnicas](ARCHITECTURE.md)** · **[Temas](https://github.com/bbdyno/gesturehub-themes)**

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
| Servidor MCP para agentes de IA | - | - | **✓** |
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

</td>
<td width="50%" valign="top">

### 🧪 Pruebas en el mismo lugar
Los pasos de comprobación de pantalla comparan con imágenes de referencia y guardan una imagen de diferencias. Exporta a código XCUITest, genera JUnit y ejecuta monkey tests con semilla.

### 🥽 Todos los dispositivos, todos los botones
Botones lateral, de Acción y Control de Cámara en iPhone y iPad, la corona del Watch, el mando del TV, la bisagra del iPhone plegable, y mirada, pellizco y punto de vista en Vision Pro.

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

1. **[Descargar GestureHub.dmg](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Abre el DMG y arrastra GestureHub a la carpeta Aplicaciones.
3. Arranca un simulador y abre GestureHub. También puedes arrancar un dispositivo desde el menú de dispositivos de la barra de herramientas.

¿Es tu primera vez con GestureHub? La [guía de uso](https://bbdyno.github.io/GestureHub/guide/) explica el control directo, los escenarios y cómo conectar `gesturectl` y MCP.

> [!NOTE]
> **Requisitos**: macOS 26 o posterior, un Mac con Apple Silicon, Xcode con runtimes de simulador (probado con Xcode 27.2).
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

**Vision Pro**: el clic mira y pellizca, ⌥-arrastrar es un pellizco a dos manos, ⌘-arrastrar orbita el punto de vista, ⌘⌥-arrastrar desplaza el punto de vista y el desplazamiento gira la Digital Crown.

## Línea de comandos y CI

La app incluye `gesturectl`, que usa el mismo motor (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # deslizar hacia arriba con tres dedos
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # pellizcar hacia dentro con cinco dedos
gesturectl run login.json --junit report.xml             # ejecutar un escenario como prueba, salida JUnit
gesturectl run login.json --all-devices                  # en cada dispositivo arrancado, uno tras otro
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` termina con un código distinto de cero si falla, así que encaja directamente en GitHub Actions o Jenkins.

## Agentes de IA y MCP

`gesturectl mcp` es un servidor MCP con 41 herramientas. Un agente reserva un dispositivo (`acquire_device`) y toca, desliza, pellizca, escribe, hace capturas de pantalla y ejecuta escenarios.
Las **reservas de dispositivos** evitan que varios agentes y personas manejen el mismo simulador a la vez, y los agentes nunca toman un dispositivo que esté usando una persona o que esté marcado como protegido.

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
- **Explorar temas**: instala temas directamente desde el repositorio público [gesturehub-themes](https://github.com/bbdyno/gesturehub-themes), o suelta un archivo `.ghtheme` sobre la app.

¿Has creado tu propio tema? Envíalo como pull request al repositorio de temas.

<br clear="right">

## Compilar desde el código fuente

```bash
git clone https://github.com/bbdyno/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # compila y abre build/GestureHub.app
swift test                       # pruebas unitarias
```

- DMG de release (firmado y notarizado): `./scripts/package-release.sh`
- Cómo funciona, vías de entrada por dispositivo, limitaciones: **[ARCHITECTURE.md](ARCHITECTURE.md)**

| Carpeta | Qué hace |
| --- | --- |
| `Sources/GestureHub` | La app de macOS (SwiftUI) |
| `Sources/gesturectl` | Herramienta de línea de comandos y servidor MCP |
| `Sources/GestureKit` | Planificación y reproducción de gestos, escenarios, comparación de imágenes, JUnit, exportación a XCUITest |
| `Sources/SimBridge` | Capa en Objective-C que carga CoreSimulator y SimulatorKit en tiempo de ejecución |
| `GestureLab/` | App de pruebas para iOS que se instala en el simulador para verificar |
| `docs/` | Sitio web (GitHub Pages) |

## Conviene saber

- GestureHub depende de **frameworks privados** de Xcode, así que un cambio importante en Xcode puede romperlo. Busca lo que necesita en tiempo de ejecución y te avisa de lo que no está disponible.
- Apple no publica el formato de mensaje para tres o más dedos; se construyó a partir de la observación y se verificó en el runtime de iOS 27.0.
- No se admiten dispositivos físicos (iPhone por USB o inalámbrico).

## Contribuir

Informa de errores y comparte ideas en [Issues](https://github.com/bbdyno/GestureHub/issues). Los pull requests son bienvenidos, y también las traducciones de este README.

## Colaboradores

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (120)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Licencia

[GPL-3.0](LICENSE). Los iconos del inspector usan [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) y [Lucide](https://github.com/lucide-icons/lucide) (ISC). Consulta [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) para más detalles.

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV y Vision Pro son marcas comerciales de Apple Inc. GestureHub no está afiliado a Apple.
