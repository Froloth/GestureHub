import Foundation
import GestureCore

// 시뮬레이터 키보드: 하드웨어 키보드 연결, 화면 키보드, 입력 언어(키보드 목록·전환), 한글 직접 입력.
//
// 실험으로 확인한 사실(iOS 27.0 시뮬레이터):
// - CoreSimulator -[SimDevice setHardwareKeyboardEnabled:keyboardType:error:]로 연결을 끄면 화면 키보드가 뜬다
//   (다음 키 입력 때 뜨므로 Shift를 한 번 보내 바로 뜨게 한다).
// - 소비자 페이지 Eject(0x0C/0xB8)는 화면 키보드를 보이고 숨긴다.
// - 입력 언어는 CoreSimulator -[SimDevice setKeyboardLanguage:error:]로 곧바로 정할 수 있다(Simulator 앱의
//   "Mac과 같은 키보드 언어 사용"이 쓰는 방법). 인자는 모드(ko_KR, en_US, ja_JP-Romaji, zh_Hans-Pinyin 등)이고,
//   기기 키보드 목록에 없는 언어면 목록에 추가한다. 입력창 포커스와 상관없이 바뀐다.
// - Ctrl+Space(다음 언어)와 Caps Lock(영문↔비영문)으로도 바뀌지만, 기기 설정의 KeyboardLastUsed는
//   영문으로 바꿀 때 기록되지 않는 때가 많아 바뀌었는지 확인할 수 없다. 그래서 전환에는 쓰지 않는다.
// - 키보드 목록은 전역 설정 AppleKeyboards. 바꾸면 곧바로 반영된다.

/// iOS 키보드(입력 언어) 하나. 식별자 예: ko_KR@sw=Korean;hw=Automatic
public struct InputKeyboard: Hashable, Sendable, Identifiable {
    public let identifier: String

    public init(_ identifier: String) { self.identifier = identifier }

    public var id: String { identifier }

    /// @ 앞부분(예: ko_KR, ja_JP-Romaji).
    public var mode: String { identifier.components(separatedBy: "@").first ?? identifier }

    /// 언어 코드(예: ko, en, ja).
    public var language: String { mode.components(separatedBy: CharacterSet(charactersIn: "_-")).first ?? mode }

    public var isEmoji: Bool { mode == "emoji" }

    /// 영문 자판(라틴 문자를 그대로 내는 키보드)인지. 한글 모드에서 영문을 치면 자모가 되므로 영문 입력 전에 확인한다.
    public var isLatinLike: Bool {
        !["ko", "ja", "zh", "ar", "he", "ru", "uk", "el", "th", "hi", "yue", "emoji"].contains(language)
    }

    public var label: String {
        KeyboardCatalog.all.first { $0.identifier == identifier }?.label
            ?? AppLocale.current.localizedString(forIdentifier: mode)
            ?? mode
    }
}

/// 자주 쓰는 iOS 키보드 목록(추가 메뉴용).
public enum KeyboardCatalog {
    public struct Entry: Hashable, Sendable, Identifiable {
        public let identifier: String
        public let label: String
        public var id: String { identifier }
    }

    public static let all: [Entry] = [
        Entry(identifier: "en_US@sw=QWERTY;hw=Automatic", label: String(localized: "영어(미국)")),
        Entry(identifier: "ko_KR@sw=Korean;hw=Automatic", label: String(localized: "한국어(두벌식)")),
        Entry(identifier: "ko_KR@sw=Korean10Key;hw=Automatic", label: String(localized: "한국어(10키)")),
        Entry(identifier: "ja_JP-Romaji@sw=QWERTY-Japanese;hw=Automatic", label: String(localized: "일본어(로마자)")),
        Entry(identifier: "ja_JP-Kana@sw=Kana;hw=Automatic", label: String(localized: "일본어(가나)")),
        Entry(identifier: "zh_Hans-Pinyin@sw=Pinyin10-Simplified;hw=Automatic", label: String(localized: "중국어 간체(병음)")),
        Entry(identifier: "zh_Hant-Zhuyin@sw=Zhuyin;hw=Automatic", label: String(localized: "중국어 번체(주음)")),
        Entry(identifier: "en_GB@sw=QWERTY;hw=Automatic", label: String(localized: "영어(영국)")),
        Entry(identifier: "fr_FR@sw=AZERTY;hw=Automatic", label: String(localized: "프랑스어")),
        Entry(identifier: "de_DE@sw=QWERTZ;hw=Automatic", label: String(localized: "독일어")),
        Entry(identifier: "es_ES@sw=QWERTY-Spanish;hw=Automatic", label: String(localized: "스페인어")),
        Entry(identifier: "vi_VN@sw=QWERTY-Vietnamese;hw=Automatic", label: String(localized: "베트남어")),
        Entry(identifier: "ar@sw=Arabic;hw=Automatic", label: String(localized: "아랍어")),
        Entry(identifier: "emoji@sw=Emoji", label: String(localized: "이모지")),
    ]
}

extension DeviceController {
    // MARK: 설정 읽기·쓰기(시뮬레이터 안 cfprefsd를 거친다)

    private func defaults(_ args: [String]) throws -> String {
        try command(["spawn", udid, "defaults"] + args, tool: Shell.simctl)
    }

    /// 기기 설정 파일을 디스크에서 바로 읽는다. 기기 안에서 defaults를 띄우면 한 번에 0.3초쯤 걸리지만
    /// 파일 읽기는 1ms 안쪽이다. 시뮬레이터의 cfprefsd는 값이 바뀌면 곧바로(수십 ms 안에) 파일에 쓴다.
    private func preferenceFile(_ domain: String) -> [String: Any]? {
        guard let data = session.dataPath else { return nil }
        let url = URL(fileURLWithPath: data).appendingPathComponent("Library/Preferences/\(domain).plist")
        guard let raw = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListSerialization.propertyList(from: raw, format: nil) as? [String: Any]
    }

    /// 기기에 추가된 키보드(입력 언어) 목록. 순서는 Ctrl+Space로 바뀌는 순서와 같다.
    public func keyboards() -> [InputKeyboard] {
        if let list = preferenceFile(".GlobalPreferences")?["AppleKeyboards"] as? [String], !list.isEmpty {
            return list.map(InputKeyboard.init)
        }
        guard let xml = try? defaults(["export", "-g", "-"]),
              let plist = try? PropertyListSerialization.propertyList(from: Data(xml.utf8), format: nil) as? [String: Any],
              let list = plist["AppleKeyboards"] as? [String] else { return [] }
        return list.map(InputKeyboard.init)
    }

    public func setKeyboards(_ keyboards: [InputKeyboard]) throws {
        guard !keyboards.isEmpty else { throw GestureHubError(String(localized: "키보드가 하나는 있어야 합니다")) }
        _ = try defaults(["write", "-g", "AppleKeyboards", "-array"] + keyboards.map(\.identifier))
        _ = try? command(["spawn", udid, "notifyutil", "-p", "AppleKeyboardsPreferencesChangedNotification"], tool: Shell.simctl)
    }

    public func addKeyboard(_ identifier: String) throws {
        var list = keyboards()
        guard !list.contains(where: { $0.identifier == identifier }) else { return }
        // 이모지는 맨 뒤에 둔다.
        let insertAt = list.firstIndex(where: \.isEmoji) ?? list.count
        list.insert(InputKeyboard(identifier), at: insertAt)
        try setKeyboards(list)
    }

    public func removeKeyboard(_ identifier: String) throws {
        let list = keyboards().filter { $0.identifier != identifier }
        try setKeyboards(list)
    }

    /// 기기 설정에 기록된 마지막 입력 언어(KeyboardLastUsed). 영문으로 바꾼 것은 늦게 기록되거나 빠지기도 한다.
    static let debugLog = ProcessInfo.processInfo.environment["GESTUREHUB_KB_DEBUG"] != nil
    func kbLog(_ s: @autoclosure () -> String) {
        guard Self.debugLog else { return }
        FileHandle.standardError.write(String(format: "[kb %.3f] ", Date().timeIntervalSince1970).appending(s() + "\n").data(using: .utf8)!)
    }
    /// 입력을 시작하기 전 언어를 정한 뒤 기다리는 시간(첫 요청부터 잰다).
    static var initialSwitchDelay: Double {
        Double(ProcessInfo.processInfo.environment["GESTUREHUB_LANG_START_DELAY"] ?? "") ?? 1.0
    }
    static var languageSwitchDelay: Double {
        Double(ProcessInfo.processInfo.environment["GESTUREHUB_LANG_DELAY"] ?? "") ?? 1.0
    }
    /// 언어를 바꾼 뒤 설정 변경 알림을 다시 보내기까지 기다리는 시간.
    static var languageRenotifyDelay: Double {
        Double(ProcessInfo.processInfo.environment["GESTUREHUB_LANG_RENOTIFY"] ?? "") ?? 0.3
    }
    func storedKeyboard() -> InputKeyboard? {
        if let prefs = preferenceFile("com.apple.keyboard.preferences") {
            guard let value = prefs["KeyboardLastUsed"] as? String, !value.isEmpty else { return nil }
            return InputKeyboard(value)
        }
        guard let value = try? defaults(["read", "com.apple.keyboard.preferences", "KeyboardLastUsed"])
            .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return InputKeyboard(value)
    }

    /// 기기 안 cfprefsd가 들고 있는 마지막 사용 키보드. 파일에는 늦게 기록되지만 이 값은 바꾼 즉시 맞다.
    /// 기기 안에서 defaults를 띄우므로 0.2~0.3초 걸린다. 화면을 그릴 때처럼 자주 부르는 곳에서는 쓰지 않는다.
    func liveKeyboard() -> InputKeyboard? {
        guard let value = try? defaults(["read", "com.apple.keyboard.preferences", "KeyboardLastUsed"])
            .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return InputKeyboard(value)
    }

    /// 지금 입력 언어. 이 프로세스가 바꾼 뒤 기기 설정이 그대로면 바꾼 값을, 아니면 기기 설정 값을 돌려준다. 모르면 nil.
    public func currentKeyboard() -> InputKeyboard? {
        let stored = storedKeyboard()
        return KeyboardStateCache.shared.current(udid: udid, preference: stored) ?? stored
    }

    // MARK: 하드웨어·화면 키보드

    /// connected = Mac 키보드를 하드웨어 키보드로 연결(화면 키보드 숨김). false면 화면 키보드로 입력.
    public func setHardwareKeyboard(connected: Bool, cancel: CancellationFlag? = nil) throws {
        if cancel?.isCancelled == true { return }
        try gate.check()
        // 도우미의 가상 키보드가 붙어 있으면 iOS는 하드웨어 키보드가 있다고 보고 화면 키보드를 띄우지 않는다. 먼저 뗀다.
        let dispatcher = buttonsViaHelper ? self.dispatcher : nil
        // 키보드 서비스가 빠진 기기(DeviceHub가 dtuhidd를 켠 뒤)인지는 떼기 전에 본다(뗀 동안에는 없는 게 정상이라 세지 않는다).
        let keyboardBroken = !connected && (dispatcher?.isServiceMissing(SimHIDDispatcher.externalKeyboardID) ?? false)
        // 묻는 동안(도우미를 띄우면 몇 초) 취소됐을 수 있다.
        if cancel?.isCancelled == true { return }
        if !connected { releaseAllForwardedKeys() }
        let delivered = try postKeyboardSetting {
            if !connected {
                dispatcher?.setKeyboardDetached(true)
                dispatcher?.releaseKeyboard()
            }
            try $0.setHardwareKeyboardConnected(connected)
            if connected { dispatcher?.setKeyboardDetached(false) }
            // 키보드 서비스가 빠지거나 다시 붙었으니 새로 확인한다.
            dispatcher?.invalidateQueries()
        }
        if connected, let dispatcher {
            // 다시 붙인 직후에는 서비스가 잠깐 보였다가 지워지기도 하므로(DeviceHub가 켠 dtuhidd 뒤) 조금 기다렸다가 묻는다.
            GestureRunner.sleep(for: 0.3, cancel: cancel)
            if delivered, cancel?.isCancelled != true { dispatcher.refreshServiceStatus() }
        }
        if !connected {
            // 연결을 끊어도 다음 키 입력 때에야 화면 키보드가 뜨므로 Shift를 한 번 눌렀다 뗀다.
            GestureRunner.sleep(for: 0.2, cancel: cancel)
            if cancel?.isCancelled == true { return }
            if keyboardBroken, let dispatcher, try pressShiftViaHelper() {
                // Indigo 키는 빠진 키보드 서비스로 가서 닿지 않는다. 가상 키보드로 누른 뒤 떼면
                // iOS가 키보드가 빠진 것을 보고 화면 키보드를 띄운다.
                let lifted = Result { try softwareKeyboardShift(down: false, viaHelper: true) }
                GestureRunner.sleep(for: 0.3, cancel: cancel)
                try? whileInputOpen { dispatcher.releaseKeyboard() }
                try lifted.get()
            } else {
                // 도우미로 보내면 가상 키보드가 다시 붙으므로 Indigo로 보낸다.
                try softwareKeyboardShift(down: true, viaHelper: false)
                try softwareKeyboardShift(down: false, viaHelper: false)
            }
        }
    }

    func pressShiftViaHelper() throws -> Bool {
        do {
            try softwareKeyboardShift(down: true, viaHelper: true)
            return true
        } catch let error as SimHIDDispatcher.Unanswered {
            // The recovery lift may have attached a virtual keyboard on a replacement helper.
            try? whileInputOpen { dispatcher.releaseKeyboard() }
            throw error
        } catch {
            return false
        }
    }

    /// 화면 키보드를 보이거나 숨긴다(Eject 키). 하드웨어 키보드가 연결돼 있어도 동작한다.
    public func toggleSoftwareKeyboard(cancel: CancellationFlag? = nil) throws {
        if cancel?.isCancelled == true { return }
        try keyboardUsage(page: 0x0C, usage: 0xB8, down: true)
        GestureRunner.sleep(for: 0.05, cancel: cancel)
        try keyboardUsage(page: 0x0C, usage: 0xB8, down: false)
    }

    // MARK: 입력 언어 전환

    /// Caps Lock이 영문↔비영문 전환 키로 설정돼 있는지(iOS 기본값 켬).
    public var capsLockSwitchesLanguage: Bool {
        if let prefs = preferenceFile("com.apple.keyboard.preferences") {
            guard let value = prefs["HWKeyboardCapsLockRomanSwitch"] else { return true }
            return (value as? Bool) ?? ((value as? NSNumber)?.boolValue ?? true)
        }
        let value = (try? defaults(["read", "com.apple.keyboard.preferences", "HWKeyboardCapsLockRomanSwitch"]))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value == nil || value == "1"
    }

    /// 기기 키보드 목록에서 다음 입력 언어로 바꾼다(이모지는 건너뛴다). 바꾼 언어를 돌려준다.
    @discardableResult
    public func nextInputLanguage(cancel: CancellationFlag? = nil) throws -> InputKeyboard {
        try cancel?.check()
        let list = keyboards().filter { !$0.isEmoji }
        guard !list.isEmpty else { throw GestureHubError(String(localized: "기기에 키보드가 없습니다")) }
        let index = currentKeyboard().flatMap { now in list.firstIndex { $0.identifier == now.identifier } } ?? -1
        let next = list[(index + 1) % list.count]
        try setInputLanguage(next.identifier, cancel: cancel)
        return next
    }

    /// 입력 언어를 맞춘다. target은 키보드 식별자, 모드(ko_KR) 또는 언어 코드(ko).
    /// 기기 키보드 목록에 있는 언어만 고른다(없으면 오류). CoreSimulator가 바로 바꾸므로 키를 보내 돌리지 않는다.
    @discardableResult
    public func setInputLanguage(_ target: String, cancel: CancellationFlag? = nil) throws -> Bool {
        try setInputLanguage(target, force: false, settle: Self.languageSwitchDelay, cancel: cancel)
    }

    /// force면 방금 같은 언어로 바꿨더라도 다시 보낸다. settle은 바꾼 뒤 기다리는 시간.
    @discardableResult
    func setInputLanguage(_ target: String, force: Bool, settle: Double, cancel: CancellationFlag?) throws -> Bool {
        try cancel?.check()
        let list = keyboards().filter { !$0.isEmoji }
        func matches(_ k: InputKeyboard) -> Bool {
            k.identifier == target || k.mode == target || k.language == target
        }
        guard let wanted = list.first(where: { $0.identifier == target }) ?? list.first(where: matches) else {
            throw GestureHubError(String(localized: "기기에 \(target) 키보드가 없습니다. 먼저 키보드를 추가하세요"))
        }
        // 지금 언어를 확실히 알 방법이 없으므로(기기 설정 값은 늦게 기록됨) 같은 언어라도 늘 다시 보낸다.
        _ = force
        kbLog("set \(wanted.mode)")
        let before = storedKeyboard()
        let start = Date()
        // 설정을 읽는 동안 취소됐을 수 있다.
        try cancel?.check()
        try postKeyboardSetting { try $0.setKeyboardLanguage(wanted.mode) }
        KeyboardStateCache.shared.remember(udid: udid, keyboard: wanted, preference: before)
        // 기기 안 CoreSimulatorBridge는 "마지막 사용 키보드"(KeyboardLastUsed)를 바꾸고
        // AppleKeyboardsSettingsChangedNotification을 보낸다. 앱은 이 알림에 설정을 다시 읽는데, 바뀐 값이
        // 앱 쪽 설정 캐시에 닿기 전이면 앞 값을 읽고 그대로 둔다(iOS 27.0에서 3번에 1번꼴로 언어가 안 바뀜).
        // 값이 퍼진 뒤 같은 알림을 한 번 더 보내 다시 읽게 한다. 이미 바뀌었으면 아무 일도 일어나지 않는다.
        GestureRunner.sleep(for: Self.languageRenotifyDelay, cancel: cancel)
        try cancel?.check()
        try? postNotification("AppleKeyboardsSettingsChangedNotification")
        // 앱에 반영되기까지 보통 0.5초 걸린다. 그 전에 키를 보내면 앞 언어로 들어간다.
        let rest = settle - Date().timeIntervalSince(start)
        if rest > 0 { GestureRunner.sleep(for: rest, cancel: cancel) }
        try cancel?.check()
        return true
    }

    // MARK: 글자 입력

    /// 글자를 입력한다.
    /// - auto(기본): 영문·숫자·기호는 키로(비밀번호 입력창도 되도록), 한글과 그 밖의 문자는 붙여넣기로 보낸다.
    ///   입력 언어는 처음에 한 번만 영문으로 맞추고 문장 중간에는 바꾸지 않으므로, 앱이 바빠도 결과가 정확하다.
    /// - keys: 한글도 두벌식 키로 친다(IME 조합을 시험할 때). 문장 중간의 영문↔한글은 Caps Lock으로 바꾸는데,
    ///   앱이 몹시 바쁘면 iOS가 Caps Lock을 대문자 고정으로 받아 틀릴 수 있다.
    /// 끝나면 처음 언어로 되돌린다(GestureHub가 정해 둔 언어를 알 때만).
    /// 취소되면 누른 키만 떼고 바로 돌아온다. 이때 입력 언어는 되돌리지 않는다(되돌리려면 0.3초 넘게 걸린다).
    package static func typingTime(_ text: String, mode: TextInputMode) -> Double {
        TextSegment.split(text, hangulAsKeys: mode == .keys).reduce(0.0) { total, segment in
            switch segment {
            case .keys(let strokes, _): total + Double(strokes.count) * (0.015 + 0.03)
            case .paste: total + 0.2 + 0.6
            }
        }
    }

    public func typeText(_ text: String, interval: Double = 0.02, mode: TextInputMode = .auto, cancel: CancellationFlag? = nil) throws {
        try endingQuietly(cancel) { try typeSegments(text, interval: interval, mode: mode, cancel: cancel) }
    }

    private func typeSegments(_ text: String, interval: Double, mode: TextInputMode, cancel: CancellationFlag?) throws {
        warmUpRoute(keyboard: true, cancel: cancel)
        try cancel?.check()
        let segments = TextSegment.split(text, hangulAsKeys: mode == .keys)
        // 키보드 목록이 없는 기기(Apple TV 등)는 언어를 바꾸지 않고 키를 그대로 보낸다.
        let list = keyboards().filter { !$0.isEmoji }
        // 처음 언어는 기기 안 cfprefsd 값으로 읽는다(설정 파일은 늦게 기록돼 엉뚱한 언어로 되돌릴 수 있다).
        let original: InputKeyboard? = list.isEmpty ? nil : liveKeyboard().flatMap { live in
            list.first { $0.identifier == live.identifier } ?? list.first { $0.mode == live.mode }
        }
        let latinKeyboard = list.first(where: \.isLatinLike)
        let koreanKeyboard = list.first(where: { $0.language == "ko" })
        // auto에서는 공백·기호도 영문 입력 언어에서 쳐야 일본어·중국어 입력 언어의 전각 기호로 바뀌지 않는다.
        let needsLatin = segments.contains {
            if case .keys(_, let script) = $0 { return script == .latin || (mode == .auto && script == .neutral) }
            return false
        }
        let needsKorean = segments.contains { if case .keys(_, .hangul) = $0 { return true }; return false }
        if needsKorean, !list.isEmpty, koreanKeyboard == nil {
            throw GestureHubError(String(localized: "기기에 한국어 키보드가 없습니다. 키보드를 추가하거나 붙여넣기를 쓰세요"))
        }
        if needsLatin, !list.isEmpty, latinKeyboard == nil { throw GestureHubError(String(localized: "기기에 영문 키보드가 없습니다")) }
        // 문장 중간의 영문↔한글 전환은 Caps Lock으로 한다. 키와 같은 경로로 가므로 앞뒤 키와 순서가 섞이지 않는다.
        // (setKeyboardLanguage는 키와 다른 경로라, 앱이 바쁘면 앞뒤 키와 순서가 바뀌거나 가끔 빠진다.)
        // Caps Lock은 영문과 "마지막 비영문" 사이를 오가므로, 한글이 있으면 먼저 한국어로 정해 둔다.
        let useCapsLock = needsLatin && needsKorean && capsLockSwitchesLanguage
        var latinNow: Bool?
        // Caps Lock으로 바꾸던 중에 끊기면 지금 언어가 기억한 값과 다를 수 있다.
        defer { if useCapsLock, cancel?.isCancelled == true { KeyboardStateCache.shared.forget(udid: udid) } }
        if !list.isEmpty, needsLatin || needsKorean {
            let first = segments.lazy.compactMap { seg -> Bool? in
                if case .keys(_, let script) = seg, script != .neutral { return script == .latin }
                return nil
            }.first ?? true
            let start = (useCapsLock || !first) ? koreanKeyboard : latinKeyboard
            if let start {
                try setInputLanguage(start.identifier, force: true, settle: Self.initialSwitchDelay, cancel: cancel)
                latinNow = start.isLatinLike
            }
        }
        func ensure(_ wantLatin: Bool) throws {
            guard !list.isEmpty, latinNow != wantLatin else { return }
            if useCapsLock {
                // 한글 조합 중이던 글자가 확정된 뒤에 누른다.
                GestureRunner.sleep(for: 0.05, cancel: cancel)
                try cancel?.check()
                // 길게 누르면 iOS가 대문자 고정으로 받으므로 아주 짧게 누른다(앱이 바쁘면 누름·뗌 간격이 벌어진다).
                try holding(0x39) { GestureRunner.sleep(for: 0.008, cancel: cancel) }
                GestureRunner.sleep(for: 0.08, cancel: cancel)
                try cancel?.check()
            } else if let target = wantLatin ? latinKeyboard : koreanKeyboard {
                try setInputLanguage(target.identifier, force: true, settle: Self.initialSwitchDelay, cancel: cancel)
            }
            latinNow = wantLatin
        }
        // 키보드 목록이 없으면 언어를 바꾸지 않으므로, 목록을 읽는 동안의 취소를 여기서 본다.
        try cancel?.check()
        for segment in segments {
            switch segment {
            case .keys(let strokes, let script):
                if script != .neutral { try ensure(script == .latin) } else if mode == .auto { try ensure(true) }
                for stroke in strokes {
                    // 누르자마자 떼면 iOS가 공백 키를 놓치는 때가 있다(한글 조합 확정·언어 전환 직후).
                    let tap = { try self.holding(stroke.usage) { GestureRunner.sleep(for: 0.015, cancel: cancel) } }
                    if stroke.shift { try holding(Keyboard.leftShift, tap) } else { try tap() }
                    GestureRunner.sleep(for: max(interval, 0.03), cancel: cancel)
                    try cancel?.check()
                }
            case .paste(let string):
                try paste(string, cancel: cancel)
                // ⌘V가 앱에 반영되기 전에 다음 키를 보내면 순서가 뒤섞인다(공백 두 번이 마침표로 바뀌기도 한다).
                GestureRunner.sleep(for: 0.6, cancel: cancel)
                try cancel?.check()
            }
        }
        // 처음 언어로 되돌린다(뒤에 보낼 키가 없으므로 기다리지 않는다).
        if let original, latinNow != nil {
            GestureRunner.sleep(for: 0.1, cancel: cancel)
            _ = try? setInputLanguage(original.identifier, force: true, settle: 0, cancel: cancel)
        } else if let latinNow, let final = latinNow ? latinKeyboard : koreanKeyboard {
            // 되돌릴 언어를 모르면 그대로 두고, 지금 언어(Caps Lock으로 바뀐 뒤)를 남긴다.
            KeyboardStateCache.shared.remember(udid: udid, keyboard: final, preference: storedKeyboard())
        }
    }
}

/// 글자 입력 방식.
public enum TextInputMode: String, Codable, CaseIterable, Sendable {
    /// 영문·숫자·기호는 키, 그 밖은 붙여넣기. 정확하고 빠르다.
    case auto
    /// 한글도 두벌식 키로 친다(IME 조합 시험용).
    case keys
}

/// 입력할 글자를 키로 보낼 수 있는 조각과 붙여넣을 조각으로 나눈다.
enum TextSegment: Equatable {
    enum Script: Equatable { case latin, hangul, neutral }
    case keys([Keyboard.Stroke], script: Script)
    case paste(String)

    /// hangulAsKeys가 false면 한글도 붙여넣기 조각으로 보낸다.
    static func split(_ text: String, hangulAsKeys: Bool = true) -> [TextSegment] {
        if !hangulAsKeys { return splitAuto(text) }
        return splitKeys(text, hangulAsKeys: true)
    }

    /// auto: 키로 칠 수 있는 영문·숫자·기호는 키로, 나머지는 붙여넣기로. 붙여넣을 글자 사이에 낀 공백·기호는
    /// 붙여넣기에 합쳐 왕복을 줄인다(예: "こんにちは 😀 끝"은 한 번에 붙여넣는다).
    static func splitAuto(_ text: String) -> [TextSegment] {
        enum Kind { case letter, neutral, paste }
        let chars = Array(text)
        var kinds: [Kind] = chars.map { ch in
            guard Hangul.strokes(for: ch) == nil, Keyboard.canType(String(ch)), !Keyboard.strokes(for: String(ch)).isEmpty else { return .paste }
            return ch.isLetter ? .letter : .neutral
        }
        // 붙여넣기 사이(또는 붙여넣기 뒤 끝까지)에 낀 공백·기호 묶음은 붙여넣기로 바꾼다.
        var i = 0
        while i < kinds.count {
            guard kinds[i] == .neutral else { i += 1; continue }
            var j = i
            while j < kinds.count, kinds[j] == .neutral { j += 1 }
            let before = i > 0 ? kinds[i - 1] : nil
            let after = j < kinds.count ? kinds[j] : nil
            if before == .paste && (after == .paste || after == nil) {
                for k in i..<j { kinds[k] = .paste }
            }
            i = j
        }
        var result: [TextSegment] = []
        var keys: [Keyboard.Stroke] = []
        var hasLetter = false
        var paste = ""
        func flushKeys() {
            if !keys.isEmpty { result.append(.keys(keys, script: hasLetter ? .latin : .neutral)) }
            keys = []; hasLetter = false
        }
        func flushPaste() {
            if !paste.isEmpty { result.append(.paste(paste)) }
            paste = ""
        }
        for (ch, kind) in zip(chars, kinds) {
            if kind == .paste {
                flushKeys()
                paste.append(ch)
            } else {
                flushPaste()
                keys += Keyboard.strokes(for: String(ch)).prefix(1)
                if kind == .letter { hasLetter = true }
            }
        }
        flushKeys()
        flushPaste()
        return result
    }

    static func splitKeys(_ text: String, hangulAsKeys: Bool) -> [TextSegment] {
        var result: [TextSegment] = []
        var keys: [Keyboard.Stroke] = []
        var script: Script = .neutral
        var pasteBuffer = ""
        func flushKeys() {
            if !keys.isEmpty { result.append(.keys(keys, script: script)); keys = [] }
            script = .neutral
        }
        func flushPaste() {
            if !pasteBuffer.isEmpty { result.append(.paste(pasteBuffer)); pasteBuffer = "" }
        }
        func append(_ strokes: [Keyboard.Stroke], as kind: Script) {
            flushPaste()
            if kind != .neutral {
                if script == .neutral { script = kind } // 앞의 공백·숫자·기호는 이 조각에 붙인다
                else if script != kind { flushKeys(); script = kind }
            }
            keys += strokes
        }
        for ch in text {
            if hangulAsKeys, let hangul = Hangul.strokes(for: ch) {
                append(hangul, as: .hangul)
            } else if Keyboard.canType(String(ch)), let stroke = Keyboard.strokes(for: String(ch)).first {
                // 공백·숫자·기호는 한글·영문 어느 입력 언어에서도 같은 글자가 나온다.
                append([stroke], as: ch.isLetter ? .latin : .neutral)
            } else {
                flushKeys()
                pasteBuffer.append(ch)
            }
        }
        flushKeys()
        flushPaste()
        return result
    }
}

/// 한글 음절·자모를 두벌식 자판 키로 바꾼다.
public enum Hangul {
    private static let initials = ["r", "R", "s", "e", "E", "f", "a", "q", "Q", "t", "T", "d", "w", "W", "c", "z", "x", "v", "g"]
    private static let vowels = ["k", "o", "i", "O", "j", "p", "u", "P", "h", "hk", "ho", "hl", "y", "n", "nj", "np", "nl", "b", "m", "ml", "l"]
    private static let finals = ["", "r", "R", "rt", "s", "sw", "sg", "e", "f", "fr", "fa", "fq", "ft", "fx", "fv", "fg", "a", "q", "qt", "t", "T", "d", "w", "c", "z", "x", "v", "g"]
    /// 호환 자모(ㄱ U+3131 ~ ㅣ U+3163).
    private static let compatibility: [Character: String] = {
        let jamo = Array("ㄱㄲㄳㄴㄵㄶㄷㄸㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅃㅄㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ")
        let keys = ["r", "R", "rt", "s", "sw", "sg", "e", "E", "f", "fr", "fa", "fq", "ft", "fx", "fv", "fg", "a", "q", "Q", "qt", "t", "T", "d", "w", "W", "c", "z", "x", "v", "g",
                    "k", "o", "i", "O", "j", "p", "u", "P", "h", "hk", "ho", "hl", "y", "n", "nj", "np", "nl", "b", "m", "ml", "l"]
        return Dictionary(uniqueKeysWithValues: zip(jamo, keys))
    }()

    /// 두벌식 키 문자열(예: "안" → "dks"). 한글이 아니면 nil.
    public static func keys(for ch: Character) -> String? {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return nil }
        let v = scalar.value
        if (0xAC00...0xD7A3).contains(v) {
            let index = Int(v - 0xAC00)
            let l = index / (21 * 28), m = (index % (21 * 28)) / 28, t = index % 28
            return initials[l] + vowels[m] + finals[t]
        }
        return compatibility[ch]
    }

    static func strokes(for ch: Character) -> [Keyboard.Stroke]? {
        guard let keys = keys(for: ch) else { return nil }
        return Keyboard.strokes(for: keys)
    }
}

/// GestureHub(앱·CLI·MCP)가 마지막으로 정한 입력 언어. 기기 설정(KeyboardLastUsed)은 늦게 기록되거나 빠지므로
/// 우리가 정한 값을 기기별로 파일에 남겨 프로세스끼리 함께 쓴다. 정한 뒤 기기 설정 값이 다른 언어로 바뀌었으면
/// (기기에서 직접 바꿈) 남긴 값을 버리고 설정을 따른다.
public final class KeyboardStateCache: @unchecked Sendable {
    public static let shared = KeyboardStateCache()
    private let lock = NSLock()

    private struct Entry: Codable {
        var keyboard: String
        var preference: String?
        var at: Date
    }

    private var url: URL { EngineEnvironment.shared.coordinationDirectory.appendingPathComponent("keyboard-state.json") }

    private func load() -> [String: Entry] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([String: Entry].self, from: data)) ?? [:]
    }

    private func save(_ entries: [String: Entry]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(entries).write(to: url, options: .atomic)
    }

    func remember(udid: String, keyboard: InputKeyboard, preference: InputKeyboard?) {
        lock.lock(); defer { lock.unlock() }
        var entries = load()
        entries[udid] = Entry(keyboard: keyboard.identifier, preference: preference?.identifier, at: Date())
        save(entries)
    }

    /// 기기에서 직접 언어를 바꿨을 수 있을 때(Mac의 Caps Lock·⌃Space를 기기로 보냄 등) 남긴 값을 버린다.
    public func forget(udid: String) {
        lock.lock(); defer { lock.unlock() }
        var entries = load()
        guard entries.removeValue(forKey: udid) != nil else { return }
        save(entries)
    }

    /// 몇 초 안에 우리가 정한 언어. 같은 언어로 또 바꾸는 것을 건너뛸 때만 쓴다.
    func recent(udid: String, within seconds: TimeInterval = 5) -> InputKeyboard? {
        lock.lock(); defer { lock.unlock() }
        guard let entry = load()[udid], Date().timeIntervalSince(entry.at) < seconds else { return nil }
        return InputKeyboard(entry.keyboard)
    }

    /// 우리가 정한 언어가 아직 유효하면 그 값. 기기 설정이 정한 뒤 다른 언어로 바뀌었으면 nil.
    func current(udid: String, preference: InputKeyboard?) -> InputKeyboard? {
        lock.lock(); defer { lock.unlock() }
        var entries = load()
        guard let entry = entries[udid] else { return nil }
        if preference?.identifier == entry.keyboard || preference?.identifier == entry.preference { return InputKeyboard(entry.keyboard) }
        entries[udid] = nil
        save(entries)
        return nil
    }
}
