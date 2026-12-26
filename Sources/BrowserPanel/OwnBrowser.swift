import AppKit
import BrowserKit
import Foundation
import SwiftUI

/// 사람이 쓰는 브라우저. 사람이 누를 때만 묻고, 브라우저 영역은 띄우지 않는다.
struct OwnBrowser: Identifiable, Hashable {
    let id: String
    let name: String

    /// Apple 이벤트로 탭을 읽을 수 있고 지금 실행 중인 브라우저. 실행 중이 아닌 것에 물으면 macOS가 띄운다.
    @MainActor static var running: [Self] {
        let names = ["safari", "chrome", "chromium", "brave", "edge", "vivaldi", "arc", "opera"]
        let open = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return names.compactMap { try? AppleBrowser.resolve($0) }
            .filter { open.contains($0.bundleID) }
            .map { Self(id: $0.bundleID, name: $0.name) }
    }

    func tabs() async throws -> [BrowserTab] {
        BrowserTab.list(try await call(["action": "tabs"]))
    }

    func select(_ tab: BrowserTab) async throws {
        _ = try await call(["action": "select_tab", "tab": tab.id])
    }

    @MainActor
    func activate() {
        NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == id }?.activate()
    }

    private func call(_ arguments: [String: String]) async throws -> String {
        let all = arguments.merging(["engine": "apple_events", "browser": id]) { own, _ in own }
        return try await withCheckedThrowingContinuation { done in
            // 브라우저의 답을 기다리는 일이라 Swift 동시성의 스레드에 두지 않는다.
            Thread.detachNewThread {
                done.resume(with: Result {
                    let folder = FileManager.default.temporaryDirectory
                    do {
                        return try BrowserTool(home: BrowserHome(folder: folder)).call(all).text
                    } catch let error as BrowserError {
                        let access = (try? AppleBrowser.resolve(id))?.access ?? .undecided
                        let isOpen = !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
                        throw problem(error, access: access, isOpen: isOpen)
                    }
                })
            }
        }
    }

    /// 사람에게 하는 말. 엔진의 글은 에이전트를 위한 영어라서, 모르는 오류에만 원문으로 덧붙인다.
    func problem(_ error: BrowserError, access: AppleBrowser.Access, isOpen: Bool) -> OwnBrowserProblem {
        if access == .denied {
            return OwnBrowserProblem(text: String(localized: """
                macOS가 GestureHub의 \(name) 제어를 막고 있습니다. \
                시스템 설정 > 개인정보 보호 및 보안 > 자동화 > GestureHub에서 이 브라우저를 켜고 다시 시도하세요.
                """), needsPermission: true)
        }
        guard isOpen else {
            return OwnBrowserProblem(text: String(localized: "\(name) 앱이 실행 중이 아닙니다. 앱을 열고 다시 시도하세요."))
        }
        switch error.kind {
        case .timeout where access == .allowed:
            return OwnBrowserProblem(text: String(localized: "\(name)의 답이 없습니다. 페이지에 대화상자가 열려 있으면 닫고 다시 시도하세요."))
        case .timeout:
            // 요청의 시간이 끝나면 macOS의 질문도 닫힌다.
            return OwnBrowserProblem(text: String(localized: """
                macOS가 GestureHub의 \(name) 제어를 허용할지 물었지만 답을 받지 못했습니다. \
                다시 시도를 누르면 macOS가 다시 묻습니다. 그때 허용을 누르세요.
                """))
        case .missingTab:
            return OwnBrowserProblem(text: String(localized: "그 탭이나 창이 이제 없습니다. 다시 시도를 누르면 목록을 새로 읽습니다."))
        case .busy:
            return OwnBrowserProblem(text: String(localized: "다른 작업이 \(name) 앱을 쓰고 있습니다. 잠시 뒤 다시 시도하세요."))
        default:
            return OwnBrowserProblem(text: String(localized: "\(name)의 탭을 읽거나 열지 못했습니다. 다시 시도하세요."),
                                     detail: error.message)
        }
    }
}

/// 탭 목록을 읽거나 탭을 열지 못한 까닭과, 풀 수 있는 곳.
struct OwnBrowserProblem: Error, Equatable {
    let text: String
    /// 이 창이 모르는 오류의 원문.
    var detail: String?
    var needsPermission = false
}

/// 내 브라우저의 탭, Chrome 확장 프로그램 연결, 자동화 권한.
struct OwnBrowserView: View {
    let home: (@Sendable () async throws -> URL)?
    let style: BrowserPanelStyle
    @State private var browsers: [OwnBrowser] = []
    @StateObject private var list = OwnBrowserTabs()

    var body: some View {
        Form {
            Section("열린 탭") {
                if browsers.isEmpty {
                    Text("실행 중인 지원 브라우저 없음").foregroundStyle(.secondary)
                } else {
                    Picker("브라우저", selection: $list.chosen) {
                        ForEach(browsers) { Text(verbatim: $0.name).tag(Optional($0)) }
                    }
                    Button("탭 목록 불러오기") { list.load() }.disabled(list.chosen == nil || list.isLoading)
                }
                if let problem = list.problem { failure(problem) }
                if let tabs = list.tabs {
                    if tabs.isEmpty { Text("열린 탭 없음").foregroundStyle(.secondary) }
                    ForEach(tabs) { row($0) }
                }
            }
            ExtensionSection(home: home, style: style)
            Section("권한") {
                LabeledContent("브라우저별 자동화") {
                    Button("시스템 설정 열기") { openAutomation() }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onAppear(perform: refresh)
        .onDisappear { list.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func failure(_ problem: OwnBrowserProblem) -> some View {
        var row = BrowserFailureRow(reason: problem.text, detail: problem.detail, style: style) { list.load() }
        row.isBusy = list.isLoading
        if problem.needsPermission { row.settings = { openAutomation() } }
        return row
    }

    private func row(_ tab: BrowserTab) -> some View {
        LabeledContent {
            Button("브라우저에서 보기") { list.show(tab) }.disabled(list.isLoading)
                .accessibilityLabel(Text("\(tab.title) 브라우저에서 보기"))
        } label: {
            Text(verbatim: tab.title.isEmpty ? tab.site : tab.title).lineLimit(1)
            Text(verbatim: tab.isShown ? String(localized: "\(tab.site) · 보이는 탭") : tab.site)
        }
    }

    private func refresh() {
        browsers = OwnBrowser.running
        if list.chosen.map(browsers.contains) != true { list.chosen = browsers.first }
    }

    private func openAutomation() {
        let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        guard let url = URL(string: address), NSWorkspace.shared.open(url) else {
            list.problem = OwnBrowserProblem(text: String(localized: "시스템 설정을 열 수 없습니다."))
            return
        }
    }
}

/// 에이전트가 로그인된 Chrome을 쓰게 하는 확장 프로그램의 연결.
private struct ExtensionSection: View {
    let home: (@Sendable () async throws -> URL)?
    let style: BrowserPanelStyle
    /// 프로필마다 이 앱에 연결됐는지. 아직 모르면 없다.
    @State private var profiles: [Bool]?
    @State private var isInstallerMissing = false
    /// 설정을 읽지 못한 까닭. 이때는 연결됐는지 알 수 없다.
    @State private var problem: String?
    @State private var attempt = 0

    var body: some View {
        Section("Chrome 확장 프로그램") {
            LabeledContent("연결") {
                Text(verbatim: status).foregroundStyle(isConnected ? style.success : Color.secondary)
            }
            if let problem {
                BrowserFailureRow(reason: problem, style: style) { attempt += 1 }
            } else if !isConnected {
                VStack(alignment: .leading, spacing: 4) {
                    Text("1. 설치 파일 보기를 누르고 install-extension.command를 실행하세요.")
                    Text("2. chrome://extensions에서 개발자 모드를 켜세요.")
                    Text("3. ‘압축해제된 확장 프로그램 로드’를 누르고 터미널에 표시된 폴더를 고르세요.")
                    Text("이미 설치했다면 확장 프로그램을 새로고침하세요.")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            }
            Button("설치 파일 보기") { showInstaller() }
            if isInstallerMissing {
                Label("설치 파일이 없습니다. GestureHub를 다시 설치하세요.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(style.danger)
            }
        }
        .task(id: attempt) {
            guard let home else { return }
            while !Task.isCancelled {
                do {
                    let folder = try await home()
                    profiles = await Task.detached {
                        ExtensionEngines(home: BrowserHome(folder: folder)).profileConnections().map(\.compatible)
                    }.value
                    problem = nil
                } catch {
                    profiles = nil
                    problem = BrowserPanelText.reason(error)
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var isConnected: Bool { profiles?.isEmpty == false && profiles?.contains(false) == false }

    private var status: String {
        guard let profiles else { return problem == nil ? String(localized: "확인 중") : String(localized: "알 수 없음") }
        if profiles.contains(false) { return String(localized: "다른 설치본에 연결됨") }
        return profiles.isEmpty ? String(localized: "연결 안 됨") : String(localized: "프로필 \(profiles.count)개 연결됨")
    }

    private func showInstaller() {
        guard let installer = Bundle.main.url(forResource: "install-extension", withExtension: "command") else {
            isInstallerMissing = true
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([installer])
    }
}
