# Where every file goes

This is the only table for files that are not Swift targets. `compare.sh` sees only tests and contracts, so a lost script or asset would go unnoticed. Stage 10 may delete `Imported/` and `MacPilot/` only when every file left in them has a row here.

Paths are relative to the original repository. A folder includes everything in it, dotfiles too. "Imported" means the same path under `Imported/<repository>/`; "MacPilot" means the same path under `MacPilot/`. "Dropped" gives the reason. The old copies under `Imported/` and `MacPilot/` stay until stage 10, unless a stage moves them. Dormant release and installation tools are historical inputs, not instructions to run them.

| Source and path | After stage 1 | Final place | Stage |
| --- | --- | --- | --- |
| All — `Package.swift` | root `Package.swift` | the same | 1 |
| All — `Sources/`, `Tests/`, with BrowserHub `Packages/ABRemote/` | root, by target | the same; all test suites of TerminalUI and Swiftail run outside the five-suite comparison | 1 |
| GestureKit — `Sources/SimulatorEngine/Resources/SimHelper/` | root | the same; 3b edits it | 1 |
| GestureKit — `GestureLab/`, `SimHelper/` | root | the same | 1 |
| GestureKit — `PhysicalRunner/` with `prepare.py` | root | root (3c edits it), and app `Resources/PhysicalRunner`; it writes only outside the bundle | 1, app copy 8b |
| GestureKit — `scripts/gesturectl-remote`, `.cmd` | Imported | identical to `scripts/` at the root; dropped | 10 |
| GestureKit — `packaging/homebrew/` with `gesturectl.rb` | Imported | `packaging/homebrew/`, built from this repository | 10 |
| GestureKit — `skills/` | Imported | identical to `skills/gesturehub` at `70a8bb2`; 8c writes the new set at the root; the copy is dropped | 10 |
| GestureKit — `docs/CAPABILITY_LEDGER.md`, `LICENSE` | Imported | identical to the root copies at `70a8bb2`; dropped | 10 |
| GestureKit — `.github/`, `.gitignore`, `.spi.yml`, other `docs/`, README.md, THIRD_PARTY_NOTICES.md | Imported | merged into the root files | 10 |
| GestureStageKit — `Sources/ViewInspector/Resources/view-capture/` | root | the same | 1 |
| GestureStageKit — NOTICE.md | Imported | app `Resources/ViewInspector-NOTICE.md`; then merged into `THIRD_PARTY_NOTICES.md` | 8b app, 10 |
| GestureStageKit — `LICENSE` | Imported | identical to the root copy at `70a8bb2`; dropped | 10 |
| GestureStageKit — `.github/`, `.gitignore`, `.spi.yml`, README.md, THIRD_PARTY_NOTICES.md | Imported | merged into the root files | 10 |
| TerminalUI — `.github/`, `.gitignore`, `.swiftlint.yml`, AGENTS.md, README.md, `docs/`, `TerminalUI.xcworkspace/` | Imported | merged into the root files; workspace dropped | 10 |
| Swiftail — `Tests/*/Fixtures/`, `Tests/*/Vectors/` | root | the same | 1 |
| Swiftail — `Scripts/`, `Tools/`, `Examples/` | Imported | decided in 10, with a reason for each | 10 |
| Swiftail — LICENSE, THIRD-PARTY-NOTICES.md | Imported | app `Resources`; then merged into `THIRD_PARTY_NOTICES.md` | 8b app, 10 |
| Swiftail — `.github/`, `.gitignore`, `.spi.yml`, `.swiftlint.yml`, AGENTS.md, CLAUDE.md, README.md, SECURITY.md, context7.json, llms.txt, `docs/`, `skills/` | Imported | merged or dropped, with a reason for each | 10 |
| mac-pilot — `…/scripts/mac-cu-src/` | MacPilot; `MCPHandler.swift` split from `main.swift` | `Sources/MacControl`; 4a to 4c edit it in place | 10 |
| mac-pilot — `…/scripts/focus.py`, `focus-overlay.swift` | MacPilot | root `hooks/` | 9 |
| mac-pilot — `…/scripts/setup.py`, `native_build.py` | MacPilot | dropped: the app replaces the local build | 10 |
| mac-pilot — skill folder: SKILL.md, `references/`, `agents/` | MacPilot | root `skills/` | 8c |
| mac-pilot — skill folder: `chrome-extension/`, `assets/` | MacPilot | beside `MacControl`, not in the app: another ID and host name; an existing install keeps its copy, and new users load BrowserHub's extension | 10 |
| mac-pilot — skill folder: LICENSE, README.md, `.gitignore` | MacPilot | app `Resources`; then merged into `THIRD_PARTY_NOTICES.md` | 8b app, 10 |
| mac-pilot — `.agents/`, `.claude-plugin/`, manifests in `mac-computer-use/`, `hooks/` with `register.tsx`, `types/`, README.md | MacPilot | hooks and types to root `hooks/`; manifests merged into the plugin; old ones dropped | 9 |
| mac-pilot — `scripts/` with tests, `mac-computer-use/tests/` | MacPilot | tests to root `Tests/`; `package_release.py`, `validate_distribution.py` dropped | 10; `modes.test.tsx` 9 |
| mac-pilot — NOTICE.md | MacPilot | app `Resources`; then merged into `THIRD_PARTY_NOTICES.md` | 8b app, 10 |
| mac-pilot — `.github/`, `.gitignore`, AGENTS.md, CHANGELOG.md, LICENSE, README*.md, VERSION, `docs/` | MacPilot | merged into the root files | 10 |
| BrowserHub — `Package.resolved`, `Apps/BrowserHubMobile/` | root | the same; 6a and 6b change the package pins | 1 |
| BrowserHub — `.swiftlint.yml`, `Tests/Fixtures/`, `Tests/HubRemoteTests/Fixtures/` | root | the same | 1 |
| BrowserHub — `chrome-extension/` | root | root, and app `Resources/chrome-extension` | 1, app copy 8b |
| BrowserHub — `scripts/chromium_runtime.py`, `provision-chromium.py` | Imported | `scripts/chromium/` and app `Resources/chromium/`; links at the old paths until 10 | 8b |
| BrowserHub — `scripts/check-chromium-runtime.py` | Imported | `scripts/chromium/`; the exporter runs it at the old path until then | 10 |
| BrowserHub — `scripts/install-extension.sh` | Imported | `scripts/`, and app `Resources/install-extension.command` | 8b |
| BrowserHub — `scripts/install-standalone.py`, `package-app.sh`, `package-release.sh`, `app.entitlements` | Imported | dropped: one app replaces the standalone install | 10 |
| BrowserHub — the 11 live scripts: `agent-browser-check.py`, `agent-registration-check.py`, `apple-events-live-check.py`, `automated-chrome-live-check.py`, `check-agent-plugin.py`, `chromium-profile-check.py`, `compare-mac-cu.py`, `devtools-live-check.sh`, `extension-live-check.py`, `mcp-sessions-check.py`, `measure-cli-latency.sh`; their helpers `screen-windows.swift`, `ax-test-window-dialog.swift`, `build-mac-cu-baseline.sh` | Imported | `scripts/live/` | 5 |
| BrowserHub — `scripts/check-mcp-tools.py`, `check-webkit-terminal.py`, `webkit-terminal.py` | Imported | `scripts/live/`; until then `agent-browser-check.py` gets the path of `webkit-terminal.py`, which it expects beside itself | 10 |
| BrowserHub — `docs/menu-design/` with the generated sources and `Assets.xcassets` | Imported | `docs/menu-design`, still target `MenuDesign`; moved by the integrator before 7. The color catalog is compiled into the app since 8b | 7 |
| BrowserHub — `docs/automated-chrome/` | Imported | `docs/automated-chrome/` | 10 |
| BrowserHub — `skills/` | Imported | root `skills/` | 8c |
| BrowserHub — `.claude-plugin/`, `.codex-plugin/`, `.agents/` without its skills | Imported | merged into the plugin; dropped | 9 |
| BrowserHub — `browserhub.mcp.json` | Imported | dropped: the installed old plugin keeps its own copy | 10 |
| BrowserHub — `.agents/skills/browserhub-menu-design`, `froloth-browser-design` | Imported | root `.agents/skills/` | 10 |
| BrowserHub — THIRD_PARTY_NOTICES.md | Imported | app `Resources`; then merged | 8b app, 10 |
| BrowserHub — `.gitignore`, AGENTS.md, README*.md, LICENSE, remaining `docs/` | Imported | merged into the root files | 10 |
