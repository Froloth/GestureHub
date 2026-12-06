<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="Ícone do GestureHub">

# GestureHub

### Toque no Simulator como se estivesse na sua mão.

Uma app para macOS que envia **multitoque real** ao Simulator do Xcode.<br>
Deslizar com três dedos, pinça com cinco dedos, olhar e pinça no Vision Pro, tudo com o cursor,<br>
e os mesmos gestos automatizados com cenários, uma CLI e MCP.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · **Português** · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/bbdyno/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/bbdyno/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#instalação)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![41 MCP tools](https://img.shields.io/badge/MCP-41%20tools-3ee0d0?style=flat-square)](#agentes-de-ia-e-mcp)
[![Contributors](https://img.shields.io/github/contributors/bbdyno/GestureHub?style=flat-square&color=ff8a5c)](#colaboradores)

**[Site](https://bbdyno.github.io/GestureHub/)** · **[Download](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Notas técnicas](ARCHITECTURE.md)** · **[Temas](https://github.com/bbdyno/gesturehub-themes)**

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
| Servidor MCP para agentes de IA | - | - | **✓** |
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

</td>
<td width="50%" valign="top">

### 🧪 Testes no mesmo lugar
Os passos de verificação visual comparam com imagens de referência e guardam uma imagem de diferenças. Exporte para código XCUITest, gere relatórios JUnit e execute monkey tests com seed.

### 🥽 Todos os dispositivos, todos os botões
Botão lateral, botão Action e Camera Control no iPhone e iPad, a coroa do Watch, o Siri Remote, a dobradiça do iPhone dobrável e, no Vision Pro, o olhar, a pinça e o ponto de vista.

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

1. **[Download do GestureHub.dmg](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Abra o DMG e arraste o GestureHub para a pasta Aplicativos/Aplicações.
3. Inicie um simulador e abra o GestureHub. Também pode iniciar um dispositivo a partir do menu de dispositivos na barra de ferramentas.

Primeira vez com o GestureHub? O [guia](https://bbdyno.github.io/GestureHub/guide/) explica a manipulação direta, os cenários e como conectar o `gesturectl` e o MCP.

> [!NOTE]
> **Requisitos**: macOS 26 ou posterior, um Mac com Apple Silicon, Xcode com runtimes de simulador (testado com o Xcode 27.2).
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

**Vision Pro**: o clique olha e faz pinça, ⌥ arrastar é uma pinça com as duas mãos, ⌘ arrastar orbita o ponto de vista, ⌘⌥ arrastar move o ponto de vista e o scroll gira a Digital Crown.

## Linha de comando e CI

A app inclui o `gesturectl`, que usa o mesmo motor (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # deslizar para cima com três dedos
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # pinça de cinco dedos (fechar)
gesturectl run login.json --junit report.xml             # executa um cenário como teste, saída JUnit
gesturectl run login.json --all-devices                  # em cada dispositivo iniciado, um de cada vez
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` termina com um código diferente de zero em caso de falha, por isso encaixa diretamente no GitHub Actions ou no Jenkins.

## Agentes de IA e MCP

`gesturectl mcp` é um servidor MCP com 41 ferramentas. Um agente reserva um dispositivo (`acquire_device`) e toca, desliza, faz pinça, escreve, faz capturas e executa cenários.
As **reservas de dispositivo** impedem que vários agentes e pessoas mexam no mesmo simulador ao mesmo tempo, e os agentes nunca ficam com um dispositivo em uso por uma pessoa ou marcado como protegido.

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
- **Explorar temas**: instale temas diretamente do repositório público [gesturehub-themes](https://github.com/bbdyno/gesturehub-themes), ou arraste um `.ghtheme` para a app.

Criou um tema próprio? Envie-o como pull request para o repositório de temas.

<br clear="right">

## Compilar a partir do código-fonte

```bash
git clone https://github.com/bbdyno/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # compila e abre build/GestureHub.app
swift test                       # testes unitários
```

- DMG de release (assinado e notarizado): `./scripts/package-release.sh`
- Como funciona, caminhos de entrada por dispositivo, limitações: **[ARCHITECTURE.md](ARCHITECTURE.md)**

| Pasta | Função |
| --- | --- |
| `Sources/GestureHub` | A app para macOS (SwiftUI) |
| `Sources/gesturectl` | Ferramenta de linha de comando e servidor MCP |
| `Sources/GestureKit` | Definição e reprodução de gestos, cenários, comparação de imagens, JUnit, exportação para XCUITest |
| `Sources/SimBridge` | Camada em Objective-C que carrega o CoreSimulator e o SimulatorKit em tempo de execução |
| `GestureLab/` | App de teste para iOS instalada no simulador para verificação |
| `docs/` | Site (GitHub Pages) |

## Notas importantes

- O GestureHub depende de **frameworks privados** do Xcode, por isso uma mudança grande no Xcode pode quebrá-lo. Ele procura o que precisa em tempo de execução e avisa o que não estiver disponível.
- O formato das mensagens para três ou mais dedos não é publicado pela Apple; foi construído a partir de observação e verificado no runtime do iOS 27.0.
- Dispositivos físicos (iPhone via USB ou Wi-Fi) não são suportados.

## Como contribuir

Reporte bugs e ideias em [Issues](https://github.com/bbdyno/GestureHub/issues). Pull requests são bem-vindos, assim como traduções deste README.

## Colaboradores

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (120)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Licença

[GPL-3.0](LICENSE). Os ícones do inspetor usam [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) e [Lucide](https://github.com/lucide-icons/lucide) (ISC). Consulte [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) para mais detalhes.

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV e Vision Pro são marcas comerciais da Apple Inc. O GestureHub não é afiliado à Apple.
