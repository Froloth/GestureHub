<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="Ícone do GestureHub">

# GestureHub

### Toque no Simulator como se estivesse na sua mão.

Uma app para macOS que envia **multitoque real** ao Simulator do Xcode e gere a sua frota a partir de um **Simulator Hub unificado**.<br>
Gestos com 10 dedos, palco 3D com dobradiça do iPhone Duo, congelamento instantâneo com 0% de CPU, Vision OCR em 0,26 s e mocking de rede sem proxy,<br>
além de automação remota via navegador e Linux · Windows com CLI e MCP v2 num só lugar.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · **Português** · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#instalação)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (8 ferramentas de domínio)](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#agentes-de-ia-e-mcp)
[![Contributors](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#colaboradores)

**[Site](https://froloth.github.io/GestureHub/pt/)** · **[Guia do utilizador](https://froloth.github.io/GestureHub/pt/guide/)** · **[Blog](https://froloth.github.io/GestureHub/pt/blog/)** · **[Download](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Notas técnicas](ARCHITECTURE.md)** · **[Registro de capacidades](docs/CAPABILITY_LEDGER.md)** · **[Temas](https://github.com/Froloth/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="Janela principal do GestureHub: a imagem de um iPhone ao centro, a barra de ferramentas à esquerda e o inspetor à direita, onde se configura um gesto de pinça">
</picture>

</div>

<br>

## O que o GestureHub resolve

A janela de dispositivos do Xcode e o Simulator têm um limite de **dois** dedos. Os gestos por coordenadas do XCUITest também não vão além da pinça e da rotação com dois dedos.
O GestureHub generaliza o mesmo caminho de entrada que o Xcode usa, elimina o limite de dedos e transforma o que se faz à mão em algo que se pode repetir, gravar e verificar.

|  | Simulator · janela de dispositivos | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| Toque, deslizar e pinça com 3+ dedos | - | - | **✓** (até 10) |
| Gestos de borda do sistema | ✓ | - | **✓** |
| Manipulação direta de vários dedos com o cursor | até 2 | - | **✓** |
| Gravar, reproduzir, cenários | - | em código | **✓** |
| Testes de regressão visual (imagens de referência) | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| Servidor MCP para agentes de IA (árvore AX, WebInspector, handoff) | - | - | **✓** |
| Congelamento instantâneo com 0% de CPU (&lt;10 ms) · snapshots APFS CoW · cache de instalação &lt;5 ms | - | - | **✓** |
| Vision OCR em 0,26 s · mocking de rede `URLSession` sem proxy · profiler de CPU | - | - | **✓** |
| Palco 3D com dobradiça do iPhone Duo · Mover 1:1 · Vista Frontal (`⌥⌘0`) · Repor (`⌘0`) | em parte | - | **✓** |
| Web Hub remoto e MCP sem VM em Linux · Windows · navegador | - | - | **✓** |
| Automação física de iPhone · iPad · Apple Watch | - | ✓ | **✓** (HID · XCTest) |
| Olhar, pinça e pinça com as duas mãos no Vision Pro | ✓ | em parte | **✓** |

## Funcionalidades

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ Muitos dedos, um só cursor
Use ⇧-clique para fixar dedos no lugar e arraste para movê-los todos juntos. ⌥ faz pinça e rotação, ⌘ move um único dedo de forma independente. A pinça e a rotação do trackpad chegam como dois dedos, tal como são.

### 🎯 Nove gestos precisos
Toque, toque longo, arrastar, deslizar, pinça, rotação, pinça + rotação, borda, arrastar e soltar. Defina raio, ângulo, duração e curva de aceleração (easing) com valores numéricos e pré-visualize o trajeto.

### ⏺️ Gravar e reproduzir
Grave como cenário o que faz à mão e depois combine gestos, botões, entrada de texto, verificações visuais, uma barra de estado congelada e localização num único fluxo.

### 🧭 Árvore AX, WebInspector e SensorReplay
Leia a árvore de acessibilidade do simulador com deltas compactos, ações em elementos e guias numeradas em capturas de tela. Inspecione páginas `WKWebView` sem o Safari (com ocultação automática de segredos) e reproduza linhas do tempo de sensores multicanal com o SDK `SensorReplay` sob licença MIT.

</td>
<td width="50%" valign="top">

### 🧪 Testes, diagnóstico e runtime turbo
Congelamento instantâneo com 0% de CPU (`freeze`), snapshots APFS Copy-on-Write (`saved`), cache de instalação Mach-O `LC_UUID` `<5 ms` (`app-cache`), toque por texto com Vision OCR em 0,26 s (`ocr tap`), captura de rede e simulação de falhas `URLSession` sem proxy (`net`), profiler de CPU Speedscope (`profile`), auditorias de acessibilidade HIG (`ax audit`), JUnit, exportação XCUITest e monkey tests com seed.

### 🥽 Dobrável 3D, Vision Pro, físicos e Web Hub
Palco 3D com dobradiça de 31 ossos do iPhone Duo (ecrãs em tempo real zero-copy em 0,05 ms, raycast 3D com bone skinning, círculos multitoque `⌥`/`⌥⇧` projetados, botões físicos 3D em titânio, movimento 1:1 da posição do dispositivo, `⌥⌘0` Vista Frontal e `⌘0` para repor predefinições, captura dupla), botões do iPhone/iPad, coroa e emparelhamento do Watch, Siri Remote, olhar/pinça no Vision Pro, CoreDevice HID físico e executor XCTest criptografado, além de Web Hub integrado (`serve`) e `gesturectl-remote` para Linux, Windows e navegadores.

### 🤖 MCP v2 pronto para agentes e orçamentos
8 ferramentas de domínio do MCP v2 multiplexadas por ação (esquema de ferramentas 48% menor, JSON estruturado + resumos compactos, capturas JPEG 1x, `--legacy-tools` para as 41 ferramentas originais), orçamentos automáticos de inicialização de RAM/disco do host, detecção de ferramentas externas e handoff cooperativo entre agentes.

### 🎨 Cores que já conhece
Dracula, Nord, Tokyo Night, Catppuccin, Gruvbox, Solarized, One Dark, GitHub. Cada tema é um único JSON, por isso é fácil criar os seus próprios e trocá-los com outras pessoas.

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Painel de cenários no tema Dracula">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Painel de dispositivo no tema Catppuccin Latte">
</div>

## Instalação

1. **[Download do GestureHub.dmg](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Abra o DMG e arraste o GestureHub para a pasta Aplicativos/Aplicações.
3. Inicie um simulador e abra o GestureHub. Também pode iniciar um dispositivo a partir do menu de dispositivos na barra de ferramentas.

Primeira vez com o GestureHub? O [guia](https://froloth.github.io/GestureHub/pt/guide/) explica a manipulação direta, os cenários e como conectar o `gesturectl` e o MCP.

> [!NOTE]
> **Requisitos**: macOS 26 ou posterior, um Mac com Apple Silicon, Xcode com runtimes de simulador (testado com o Xcode 27.3).
> A app é assinada com um Developer ID e notarizada pela Apple. Usa diretamente os frameworks de simulador do Xcode, por isso é distribuída aqui e não na App Store.
> A app está disponível em 16 idiomas e segue o idioma do seu Mac. Você também pode escolher em Ajustes > Geral.

## Manipulação direta

Use o cursor ou o trackpad sobre a imagem do dispositivo ao centro e o movimento chega ao simulador como multitoque. A barra de dicas no topo indica o que fazem as teclas modificadoras mantidas pressionadas, e cada dedo em contacto mostra o seu número e trajeto.

| Entrada | Resultado |
| --- | --- |
| **Arrastar** | Toca com tantos dedos lado a lado quantos os definidos na barra de ferramentas à esquerda (⌘1-⌘5) |
| **⇧ clique** | Fixa um dedo nesse ponto (até 10). ⇧-clique num dedo fixado para removê-lo, ⇧-arraste para movê-lo |
| Arrastar *(com dedos fixados)* | Todos os dedos fixados acompanham o movimento. Um clique simples é um toque com N dedos |
| **⌥ arrastar** | Pinça e rotação (em torno do centro dos dedos fixados, se houver) |
| **⌘ arrastar** *(com dedos fixados)* | Os dedos fixados continuam pressionados e só o dedo do cursor se move |
| **⌥⇧ arrastar** | Move vários dedos em paralelo |
| Arrastar a partir de uma borda | Gestos do sistema, como o indicador de início e a Central de Notificações (mantenha ⌃ para desativar) |
| Trackpad | Pinça e rotação como dois dedos, scroll como arrasto de um dedo |
| Clique direito | Fixar um dedo, toque ou toque longo, definir o ponto inicial de um gesto, copiar coordenadas |
| Teclado | Clique na imagem do dispositivo e escreva para lhe enviar as teclas (inclui entrada em coreano) |
| Esc | Remove todos os dedos fixados |
| **Arrastar com botão direito · ⇧ scroll** *(3D Duo)* | Move a posição do modelo 3D do dispositivo em 1:1 (ou selecione o modo **Mover** na barra 3D inferior) |
| **⌥⌘0 · ⌘0** | **⌥⌘0** devolve a vista 3D rodada/movida ao centro frontal; **⌘0** repõe orientação, rotação, posição e zoom 3D, dedos fixados e estado congelado mantendo o ângulo de dobra atual |

**Vision Pro**: o clique olha e faz pinça, ⌥ arrastar é uma pinça com as duas mãos, ⌘ arrastar orbita o ponto de vista, ⌘⌥ arrastar move o ponto de vista e o scroll gira a Digital Crown.

## Linha de comando e CI

A app inclui o `gesturectl`, que usa o mesmo motor (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # deslizar para cima com três dedos
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # pinça de cinco dedos (fechar)
gesturectl ax describe                                   # árvore de acessibilidade (ou delta compacto)
gesturectl ax tap --label "Sign In"                      # tocar por rótulo / identificador / função AX
gesturectl ax audit                                      # auditoria automática de acessibilidade HIG (alvos 44pt, rótulos)
gesturectl ocr tap "Sign In"                             # extração de texto Vision OCR em 0,26 s e toque instantâneo
gesturectl freeze && gesturectl thaw                     # congelamento instantâneo a 0% de CPU e despertar em <10 ms
gesturectl saved save clean-auth                         # snapshot instantâneo do simulador via APFS Copy-on-Write
gesturectl net mock-add "/api/pay" --status 503          # mocking de falhas URLSession in-process sem proxy
gesturectl profile com.example.App --secs 5 --out p.json # profiler de amostragem de CPU compatível com Speedscope
gesturectl serve --port 8080 --lan --token T             # Web Hub ao vivo + links de partilha + /api/mcp remoto
scripts/gesturectl-remote --url http://mac:8080 --token T list # ponte remota de CLI e MCP em Linux, Windows e WSL
gesturectl logs com.example.App --seconds 5              # transmitir logs unificados da app
gesturectl webinspector list                             # alvos WKWebView sem Safari (simulador e USB)
gesturectl budget --json                                 # orçamento de inicialização do host e proprietários
gesturectl physical list                                 # iPhone / iPad / Watch físicos conectados
gesturectl run login.json --junit report.xml             # executa um cenário como teste, saída JUnit
gesturectl run login.json --all-devices                  # em cada dispositivo iniciado, um de cada vez
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` termina com um código diferente de zero em caso de falha, por isso encaixa diretamente no GitHub Actions ou no Jenkins.

## Agentes de IA e MCP

`gesturectl mcp` executa um servidor **MCP v2** eficiente em tokens com 8 ferramentas de domínio multiplexadas por ação (`device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`) que reduzem `tools/list` em 48%, devolvem `structuredContent` com resumos de uma linha, suportam capturas JPEG 1x com guias AX numeradas opcionais e incluem deltas AX nas respostas de ação (`describe: true`). Passe `--legacy-tools` para manter as 41 ferramentas originais pelo nome. Uma skill pronta a usar para agentes está incluída em [`skills/gesturehub/`](skills/gesturehub/SKILL.md).

**Concessões de dispositivos, orçamentos e handoff cooperativo** impedem que vários agentes e pessoas colidam no mesmo simulador: orçamentos de RAM/disco do host evitam inicializações descontroladas (reservando sempre uma vaga para o Xcode Previews), execuções externas de `xcodebuild`/`simctl` são detetadas com segurança, dispositivos protegidos ou operados por humanos nunca são tomados e os agentes podem pedir ou libertar dispositivos educadamente com `handoff`.

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## Temas

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="Opções de tema">

Escolha um nas preferências (⌘,) > **Temas**, ou mude rapidamente no menu Visualização > Tema.

- Básicos: Sistema, Claro, Escuro
- 12 paletas de ferramentas de programação: Catppuccin Latte e Mocha, Dracula, GitHub Dark e Light, Gruvbox Dark e Light, Nord, One Dark, Solarized Dark e Light, Tokyo Night
- **Translucidez**: o desktop transparece na área atrás do dispositivo. Fica desativada quando a opção "Reduzir transparência" está ativa.
- **Explorar temas**: instale temas diretamente do repositório público [gesturehub-themes](https://github.com/Froloth/gesturehub-themes), ou arraste um `.ghtheme` para a app.

Criou um tema próprio? Envie-o como pull request para o repositório de temas.

<br clear="right">

## Compilar a partir do código-fonte

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # compila e abre build/GestureHub.app
swift test                       # testes unitários
```

- DMG de release (assinado e notarizado): `./scripts/package-release.sh`
- Como funciona, caminhos de entrada por dispositivo, limitações: **[ARCHITECTURE.md](ARCHITECTURE.md)** e **[Registro de capacidades](docs/CAPABILITY_LEDGER.md)**

| Pasta | Função |
| --- | --- |
| `Sources/GestureHub` | App nativa Simulator Hub de 3 colunas para macOS 26 (SwiftUI · palco dobrável 3D em SceneKit) |
| `Sources/gesturectl` | Ferramenta de linha de comando e servidor MCP v2 / legado |
| `scripts/gesturectl-remote` | Ponte remota de CLI e HTTP `/api/mcp` sem dependências para Linux, Windows (`.cmd`) e WSL |
| `Sources/GestureKit` | Motor de gestos, congelamento 0% CPU, Vision OCR, mocking de rede sem proxy, profiler, snapshots APFS, Web Hub, árvore AX, orçamentos/handoff, WebInspector, ponte para dispositivos físicos, servidor MCP |
| `Sources/SimBridge` | Camada em Objective-C para CoreSimulator, SimulatorKit, AccessibilityPlatformTranslation e Vision |
| `Packages/ViewInspector` | Inspetor 3D Metal da hierarquia de vistas sem TCC para apps de simulador assinadas em debug |
| `Packages/SensorReplay` | Pacote Swift independente sob licença MIT para consumir linhas do tempo de sensores preparadas em apps iOS/watchOS |
| `PhysicalRunner/` | Executor XCTest criptografado (AES-256-GCM) e assinado pelo utilizador para iPhone, iPad e Apple Watch físicos |
| `skills/gesturehub/` | Skill de agente e documentação concisa de referência para fluxos MCP v2 |
| `GestureLab/` | App de teste para iOS instalada no simulador para verificação |
| `site/` · `docs/` | Site em 16 idiomas, guia do utilizador e blog de engenharia (GitHub Pages) |

## Notas importantes

- O GestureHub depende de **frameworks privados** do Xcode, por isso uma mudança grande no Xcode pode quebrá-lo. Ele procura o que precisa em tempo de execução e avisa o que não estiver disponível.
- O formato das mensagens para três ou mais dedos não é publicado pela Apple; foi construído a partir de observação e verificado no runtime do iOS 27.0.
- A automação de iPhone, iPad e Apple Watch físicos está disponível via `gesturectl physical` e MCP `physical` (exige permissão explícita de UUID por sessão e dispositivo desbloqueado; o bloqueio por código recusa entrada enquanto ainda permite capturas de tela).

## Sobre a Froloth

**[Froloth](https://github.com/Froloth)** é uma organização de código aberto criada por dois desenvolvedores iOS apaixonados. Dedicamo-nos profundamente a construir e partilhar melhores ambientes e ferramentas de desenvolvimento, e estamos ativamente a explorar e a criar plataformas baseadas em agentes de IA e fluxos de automação.

## Como contribuir

Reporte bugs e ideias em [Issues](https://github.com/Froloth/GestureHub/issues). Pull requests são bem-vindos, assim como traduções deste README.

## Colaboradores

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Licença

[GPL-3.0](LICENSE) para o GestureHub; [`Packages/SensorReplay`](Packages/SensorReplay/LICENSE) tem licença MIT independente para que as apps o possam incorporar sem obrigações da GPL. Os ícones do inspetor usam [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) e [Lucide](https://github.com/lucide-icons/lucide) (ISC). Consulte [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) para mais detalhes.

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV e Vision Pro são marcas comerciais da Apple Inc. O GestureHub não é afiliado à Apple.
