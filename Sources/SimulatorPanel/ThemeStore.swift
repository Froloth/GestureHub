import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 테마 목록, 선택, 가져오기, 테마 저장소에서 내려받기를 맡는다.
/// - 내장 테마: AppTheme.builtIn
/// - 설치한 테마: ~/Library/Application Support/GestureHub/Themes/<id>.json (GESTUREHUB_STATE_DIR가 있으면 그 아래 Themes)
/// - 고른 테마: UserDefaults "GestureHub.themeID"
@MainActor
package final class ThemeStore: ObservableObject {
    package static let shared = ThemeStore()

    // MARK: 저장소 주소(바꿀 곳은 여기 한 곳)

    /// 테마 저장소의 원본 파일 주소. index.json과 themes/*.json을 여기서 받는다.
    static let defaultCatalogBaseURL = URL(string: "https://raw.githubusercontent.com/Froloth/gesturehub-themes/main/")!
    /// 사람이 보는 저장소 페이지.
    static let repositoryWebURL = URL(string: "https://github.com/Froloth/gesturehub-themes")!

    /// 실제로 쓰는 카탈로그 주소. GESTUREHUB_THEME_CATALOG로 바꿀 수 있다(시험용, file:// 주소도 된다).
    static var catalogBaseURL: URL {
        if let custom = ProcessInfo.processInfo.environment["GESTUREHUB_THEME_CATALOG"], !custom.isEmpty {
            let withSlash = custom.hasSuffix("/") ? custom : custom + "/"
            if let url = URL(string: withSlash), url.scheme != nil { return url }
            return URL(fileURLWithPath: withSlash, isDirectory: true)
        }
        return defaultCatalogBaseURL
    }

    /// 설치한 테마를 두는 폴더. GESTUREHUB_THEMES_DIR로 이 폴더만 바꿀 수 있다(화면 확인용).
    static var themesDirectory: URL {
        if let custom = ProcessInfo.processInfo.environment["GESTUREHUB_THEMES_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        if let custom = ProcessInfo.processInfo.environment["GESTUREHUB_STATE_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true).appendingPathComponent("Themes", isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("GestureHub/Themes", isDirectory: true)
    }

    private static let selectedKey = "GestureHub.themeID"
    private static let translucencyKey = "GestureHub.translucency"

    /// 창 뒤 비침. 테마 값을 따르거나 사용자가 정한다.
    package enum TranslucencyChoice: String, CaseIterable, Identifiable {
        case theme, off, subtle, strong
        package var id: String { rawValue }

        /// 사용자가 고른 값. 테마를 따르면 nil.
        var value: Double? {
            switch self {
            case .theme: return nil
            case .off: return 0
            case .subtle: return 0.35
            case .strong: return 0.7
            }
        }

        package var label: String {
            switch self {
            case .theme: return String(localized: "테마 따르기")
            case .off: return String(localized: "끔")
            case .subtle: return String(localized: "약하게")
            case .strong: return String(localized: "강하게")
            }
        }

        /// 숫자 값을 사람이 읽는 말로.
        static func describe(_ amount: Double) -> String {
            if amount <= 0.01 { return String(localized: "끔") }
            return amount < 0.5 ? String(localized: "약하게") : String(localized: "강하게")
        }
    }

    /// AppKit 그리기 코드(터치 오버레이)가 읽는 지금 테마. 메인 스레드에서만 바꾼다.
    nonisolated(unsafe) static var drawing: AppTheme = .system {
        didSet { installStageAppearanceProvider() }
    }

    nonisolated static func installStageAppearanceProvider() {
        StageAppearance.currentProvider = {
            StageAppearance(
                accentNSColor: ThemeStore.drawing.accentNSColor,
                touchMarkColor: ThemeStore.drawing.touchMarkColor,
                canvasNSColor: ThemeStore.drawing.colors.canvas.nsColor,
                touchPreviewNSColor: ThemeStore.drawing.colors.touch.nsColor
            )
        }
    }

    // MARK: 상태

    enum CatalogState: Equatable {
        case idle
        case loading
        case loaded([ThemeCatalogEntry])
        case failed(title: String, detail: String)
    }

    @Published private(set) var installed: [AppTheme] = []
    @Published package private(set) var selectedID: String
    @Published private(set) var catalog: CatalogState = .idle
    @Published private(set) var downloading: Set<String> = []
    @Published package var translucencyChoice: TranslucencyChoice {
        didSet { UserDefaults.standard.set(translucencyChoice.rawValue, forKey: Self.translucencyKey) }
    }
    /// 잠깐 보여 주는 안내(가져오기 성공 등).
    @Published var notice: String?

    /// --theme로 이번 실행에만 고른 테마. 저장하지 않는다.
    private let sessionThemeID: String?
    /// --appearance dark|light로 모양을 강제한다(화면 확인용).
    private let appearanceOverride: ThemeAppearance?
    /// --translucency 0...1로 이번 실행에만 투명도를 정한다(화면 확인용).
    private let translucencyOverride: Double?
    private var noticeTask: Task<Void, Never>?

    package var all: [AppTheme] { AppTheme.builtIn + installed }

    package var current: AppTheme { all.first { $0.id == selectedID } ?? .system }

    /// 지금 쓸 창 뒤 비침(0...1). "투명도 줄이기"는 화면 쪽에서 한 번 더 반영한다.
    package var translucency: Double {
        min(1, max(0, translucencyOverride ?? translucencyChoice.value ?? current.translucency ?? 0))
    }

    /// 좌측 허브 사이드바의 창 뒤 비침(0...1).
    /// 기본 테마(시스템·라이트·다크)에서도 '테마 따르기'일 때 macOS 표준 `.sidebar` 유리 질감(0.45)을 기본 적용해
    /// 우측 `.inspector` 컬럼과 균형을 맞추고, 사용자가 '끔'을 고르면 완전히 불투명(0)하게 그린다.
    var sidebarTranslucency: Double {
        if let translucencyOverride {
            return min(1, max(0, translucencyOverride))
        }
        switch translucencyChoice {
        case .off:
            return 0
        case .subtle:
            return 0.35
        case .strong:
            return 0.7
        case .theme:
            return min(1, max(0, current.translucency ?? 0.45))
        }
    }

    private init() {
        let args = ProcessInfo.processInfo.arguments
        func value(after flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        appearanceOverride = value(after: "--appearance").flatMap(ThemeAppearance.init(rawValue:))
        sessionThemeID = value(after: "--theme")
        translucencyOverride = value(after: "--translucency").flatMap(Double.init)
        translucencyChoice = UserDefaults.standard.string(forKey: Self.translucencyKey).flatMap(TranslucencyChoice.init(rawValue:)) ?? .theme
        selectedID = UserDefaults.standard.string(forKey: Self.selectedKey) ?? AppTheme.system.id
        reloadInstalled()
        if let wanted = sessionThemeID, let match = resolve(wanted) {
            selectedID = match.id
        }
        if !all.contains(where: { $0.id == selectedID }) { selectedID = AppTheme.system.id }
        Self.drawing = current
        Self.installStageAppearanceProvider()
    }

    /// "midnight", "builtin.dark", "dark"처럼 짧게 써도 찾는다.
    private func resolve(_ id: String) -> AppTheme? {
        all.first { $0.id == id } ?? all.first { $0.id == "builtin.\(id)" } ?? all.first { $0.id.hasSuffix(".\(id)") }
    }

    // MARK: 고르기

    package func select(_ id: String) {
        guard let theme = all.first(where: { $0.id == id }) else { return }
        selectedID = theme.id
        if sessionThemeID == nil { UserDefaults.standard.set(theme.id, forKey: Self.selectedKey) }
        applyAppearance()
    }

    /// 앱 모양(라이트·다크)을 테마에 맞춘다. NSApp이 준비된 뒤 부른다.
    package func applyAppearance() {
        Self.drawing = current
        let appearance = appearanceOverride ?? current.appearance
        switch appearance {
        case .system: NSApp?.appearance = nil
        case .light: NSApp?.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp?.appearance = NSAppearance(named: .darkAqua)
        }
        // 오버레이처럼 AppKit이 직접 그리는 화면도 새 색으로 다시 그린다.
        for window in NSApp?.windows ?? [] { window.contentView?.needsDisplay = true }
    }

    // MARK: 설치한 테마

    func reloadInstalled() {
        let fm = FileManager.default
        let dir = Self.themesDirectory
        let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var themes: [String: AppTheme] = [:]
        for file in files where ThemeFile.fileExtensions.contains(file.pathExtension.lowercased()) {
            guard let data = try? Data(contentsOf: file) else { continue }
            do {
                let theme = try ThemeFile.decode(data)
                themes[theme.id] = theme
            } catch {
                NSLog("GestureHub: 테마 파일을 건너뜀 %@: %@", file.lastPathComponent, error.localizedDescription)
            }
        }
        installed = themes.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func isInstalled(_ id: String) -> Bool { installed.contains { $0.id == id } }

    func installedVersion(_ id: String) -> String? { installed.first { $0.id == id }?.version }

    /// 검사를 마친 테마 파일을 설치한다. 같은 id가 있으면 바꿔 쓴다.
    @discardableResult
    private func install(_ data: Data) throws -> AppTheme {
        let theme = try ThemeFile.decode(data)
        let fm = FileManager.default
        let dir = Self.themesDirectory
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        // 같은 id를 다른 이름의 파일로 넣어 둔 경우도 정리한다.
        for file in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        where ThemeFile.fileExtensions.contains(file.pathExtension.lowercased()) && file.deletingPathExtension().lastPathComponent != theme.id {
            if let d = try? Data(contentsOf: file), let other = try? ThemeFile.decode(d), other.id == theme.id {
                try? fm.removeItem(at: file)
            }
        }
        try data.write(to: dir.appendingPathComponent("\(theme.id).json"), options: .atomic)
        reloadInstalled()
        return theme
    }

    /// 파일에서 테마를 가져온다. 마지막으로 가져온 테마를 바로 적용한다.
    package func importFiles(_ urls: [URL]) {
        var lastImported: AppTheme?
        var failures: [String] = []
        for url in urls {
            do {
                let data = try Data(contentsOf: url)
                lastImported = try install(data)
            } catch let error as ThemeValidationError {
                failures.append("\(url.lastPathComponent)\n\(error.localizedDescription)")
            } catch {
                failures.append(String(localized: "\(url.lastPathComponent)\n파일을 읽거나 저장하지 못했습니다. \(error.localizedDescription)"))
            }
        }
        if let theme = lastImported {
            select(theme.id)
            showNotice(String(localized: "‘\(theme.name)’ 테마를 가져와 적용했습니다"))
        }
        if !failures.isEmpty {
            presentProblem(failures.count == 1 ? String(localized: "테마를 가져오지 못했습니다") : String(localized: "테마 \(failures.count)개를 가져오지 못했습니다"),
                           failures.joined(separator: "\n\n"))
        }
    }

    package func openImportPanel() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "테마 가져오기")
        panel.prompt = String(localized: "테마 가져오기")
        panel.message = String(localized: "GestureHub 테마 파일(.ghtheme, .json)을 고르세요.")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.json] + [UTType(filenameExtension: "ghtheme")].compactMap { $0 }
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            let urls = panel.urls
            Task { @MainActor in self?.importFiles(urls) }
        }
    }

    /// 설치한 테마를 휴지통으로 옮긴다. 적용 중이었다면 시스템 테마로 돌아간다.
    func remove(_ id: String) {
        guard let theme = installed.first(where: { $0.id == id }) else { return }
        let fm = FileManager.default
        for file in (try? fm.contentsOfDirectory(at: Self.themesDirectory, includingPropertiesForKeys: nil)) ?? [] {
            guard let d = try? Data(contentsOf: file), let t = try? ThemeFile.decode(d), t.id == id else { continue }
            if (try? fm.trashItem(at: file, resultingItemURL: nil)) == nil { try? fm.removeItem(at: file) }
        }
        let wasSelected = selectedID == id
        reloadInstalled()
        if wasSelected { select(AppTheme.system.id) }
        showNotice(String(localized: "‘\(theme.name)’ 테마를 휴지통으로 옮겼습니다"))
    }

    /// 테마를 파일로 저장한다. 새 테마를 만들 때 출발점으로 쓴다.
    func export(_ theme: AppTheme) {
        guard let data = try? ThemeFile.encode(theme) else { return }
        let panel = NSSavePanel()
        panel.title = String(localized: "테마 내보내기")
        panel.prompt = String(localized: "내보내기")
        panel.message = String(localized: "이 파일의 색을 고쳐 나만의 테마를 만들 수 있습니다. id와 name도 바꿔 주세요.")
        panel.nameFieldStringValue = "\(theme.isBuiltIn ? "my-" + theme.id.replacingOccurrences(of: "builtin.", with: "") : theme.id).ghtheme"
        panel.allowedContentTypes = [UTType(filenameExtension: "ghtheme") ?? .json]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    func revealThemesFolder() {
        let dir = Self.themesDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    /// 오류를 지금 앞에 있는 창 위에 띄운다. 설정 창이 닫혀 있어도(파일을 열어 가져올 때) 보이게 AppKit 알림을 쓴다.
    private func presentProblem(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "확인"))
        if let window = NSApp.keyWindow ?? NSApp.mainWindow, window.attachedSheet == nil {
            alert.beginSheetModal(for: window)
        } else {
            RunLoop.main.perform { MainActor.assumeIsolated { _ = alert.runModal() } }
        }
    }

    private func showNotice(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    // MARK: 테마 저장소(카탈로그)

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        return URLSession(configuration: config)
    }()

    /// 처음 한 번만 받는다. 실패했거나 아직이면 다시 받는다.
    func loadCatalogIfNeeded() {
        switch catalog {
        case .idle, .failed: Task { await refreshCatalog() }
        default: break
        }
    }

    func refreshCatalog() async {
        guard catalog != .loading else { return }
        catalog = .loading
        let url = Self.catalogBaseURL.appendingPathComponent("index.json")
        do {
            let data = try await fetch(url)
            let decoded: ThemeCatalog
            do {
                decoded = try JSONDecoder().decode(ThemeCatalog.self, from: data)
            } catch {
                catalog = .failed(title: String(localized: "테마 목록을 읽지 못했습니다"), detail: String(localized: "저장소의 index.json 형식이 이 앱과 맞지 않습니다. 앱을 업데이트하거나 잠시 뒤 다시 시도하세요."))
                return
            }
            if decoded.formatVersion > ThemeFile.supportedFormat {
                catalog = .failed(title: String(localized: "앱 업데이트가 필요합니다"), detail: String(localized: "테마 저장소가 더 새로운 형식을 씁니다. GestureHub를 업데이트하면 테마를 받을 수 있습니다."))
                return
            }
            catalog = .loaded(decoded.themes.filter { ThemeFile.isValidID($0.id) && !$0.id.hasPrefix("builtin.") })
        } catch {
            catalog = .failed(title: Self.describeTitle(error), detail: Self.describeDetail(error))
        }
    }

    /// 카탈로그에서 테마를 받아 설치하고 적용한다. 업데이트도 같은 길로 간다.
    func download(_ entry: ThemeCatalogEntry) async {
        guard !downloading.contains(entry.id) else { return }
        guard let url = Self.fileURL(for: entry.path) else {
            presentProblem(String(localized: "‘\(entry.name)’ 테마를 받지 못했습니다"), String(localized: "저장소에 적힌 파일 경로가 올바르지 않습니다."))
            return
        }
        let updating = isInstalled(entry.id)
        downloading.insert(entry.id)
        defer { downloading.remove(entry.id) }
        do {
            let data = try await fetch(url)
            let theme = try ThemeFile.decode(data)
            guard theme.id == entry.id else {
                throw ThemeValidationError(problems: [String(localized: "받은 파일의 id(\(theme.id))가 목록의 id(\(entry.id))와 다릅니다.")])
            }
            try install(data)
            select(theme.id)
            showNotice(updating ? String(localized: "‘\(theme.name)’ 테마를 업데이트했습니다") : String(localized: "‘\(theme.name)’ 테마를 받아 적용했습니다"))
        } catch let error as ThemeValidationError {
            presentProblem(String(localized: "‘\(entry.name)’ 테마를 설치하지 못했습니다"), error.localizedDescription)
        } catch {
            presentProblem(String(localized: "‘\(entry.name)’ 테마를 받지 못했습니다"), Self.describeDetail(error))
        }
    }

    /// 저장소 안의 상대 경로만 받는다(바깥 주소나 ".."은 막는다).
    private static func fileURL(for path: String) -> URL? {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains(".."), !path.contains("://"),
              path.range(of: "^[A-Za-z0-9._/-]+$", options: .regularExpression) != nil else { return nil }
        return URL(string: path, relativeTo: catalogBaseURL)?.absoluteURL
    }

    private struct HTTPStatusError: Error { let code: Int }

    private func fetch(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw HTTPStatusError(code: http.statusCode)
        }
        return data
    }

    private static func describeTitle(_ error: Error) -> String {
        if let http = error as? HTTPStatusError, http.code == 404 { return String(localized: "테마 저장소가 아직 준비되지 않았습니다") }
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return String(localized: "인터넷에 연결되어 있지 않습니다")
            case .timedOut: return String(localized: "테마 저장소가 응답하지 않습니다")
            case .fileDoesNotExist: return String(localized: "테마 저장소가 아직 준비되지 않았습니다")
            default: break
            }
        }
        return String(localized: "테마 목록을 불러오지 못했습니다")
    }

    private static func describeDetail(_ error: Error) -> String {
        if let http = error as? HTTPStatusError {
            if http.code == 404 { return String(localized: "아직 공개된 테마 목록이 없습니다. 테마 파일이 있다면 ‘가져오기…’로 바로 넣을 수 있습니다.") }
            return String(localized: "서버가 \(http.code) 오류를 돌려주었습니다. 잠시 뒤 다시 시도하세요.")
        }
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return String(localized: "연결되면 다시 시도하세요. 내장 테마와 이미 받은 테마는 그대로 쓸 수 있습니다.")
            case .timedOut:
                return String(localized: "잠시 뒤 다시 시도하세요.")
            case .fileDoesNotExist:
                return String(localized: "아직 공개된 테마 목록이 없습니다. 테마 파일이 있다면 ‘가져오기…’로 바로 넣을 수 있습니다.")
            default:
                return url.localizedDescription
            }
        }
        return error.localizedDescription
    }
}
