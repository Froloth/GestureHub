import Foundation
import GestureCore
import SimBridge

// 기기 프로필 카탈로그. 기기군·기기 종류마다 다른 조작(크라운, 사이드·동작·카메라 버튼의 HID usage, 리모컨, 힌지 등)을
// 코드 대신 JSON으로 적는다. 앱에 든 기본 카탈로그(DeviceCatalog.builtin)가 있고, 원격 저장소에서 받은
// 카탈로그가 더 새로우면 그것을 쓴다(DeviceCatalogStore). 카탈로그에 없는 새 기기도 productFamily로
// 기기군을 정해 기본 조작을 바로 쓸 수 있다.

/// HID 버튼 하나(page/usage).
public struct HIDUsage: Codable, Hashable, Sendable {
    public var page: UInt32
    public var usage: UInt32

    public init(page: UInt32, usage: UInt32) {
        self.page = page
        self.usage = usage
    }
}

/// 디지털 크라운 종류. crown은 Apple Watch 크라운, dial은 Vision Pro 다이얼, none은 없음.
public enum CrownKind: String, Codable, Sendable {
    case crown, dial, none
}

public struct CrownSpec: Codable, Hashable, Sendable {
    public var kind: CrownKind
    /// 누르기를 HID usage로 보낼 때의 값. dial은 전용 메시지를 쓰므로 비워 둔다.
    public var press: HIDUsage?

    public init(kind: CrownKind, press: HIDUsage? = nil) {
        self.kind = kind
        self.press = press
    }
}

/// 화면 구성 힌트.
public struct DisplayHints: Codable, Hashable, Sendable {
    /// 기기에 붙은 화면 수(접는 기기 2).
    public var count: Int?
    /// 켜진 화면을 따라 미러링 대상을 옮길지(접는 기기).
    public var followLit: Bool?

    public init(count: Int? = nil, followLit: Bool? = nil) {
        self.count = count
        self.followLit = followLit
    }
}

/// 기기 능력. 모든 값은 선택이며, 앞 단계(기기군 기본값, 앞선 프로필)의 값을 덮어쓴다.
public struct DeviceCapabilities: Codable, Hashable, Sendable {
    /// 화면 터치 입력.
    public var touch: Bool?
    /// 여러 손가락 제스처.
    public var multiTouch: Bool?
    /// Mac 키보드를 하드웨어 키보드로 연결할 수 있는지.
    public var hardwareKeyboard: Bool?
    /// 힌지(접는 기기). 비우면 화면 수(2개 이상)로 정한다. false면 화면이 둘이어도 쓰지 않는다.
    public var hinge: Bool?
    /// Apple TV 리모컨.
    public var remote: Bool?
    public var crown: CrownSpec?
    /// 이름 붙은 HID 버튼. 코드가 아는 이름: side(사이드), action(동작), camera(카메라 제어).
    public var buttons: [String: HIDUsage]?
    /// 앞 단계에서 물려받은 버튼 중 뺄 것.
    public var removeButtons: [String]?
    public var displays: DisplayHints?

    public init(touch: Bool? = nil, multiTouch: Bool? = nil, hardwareKeyboard: Bool? = nil, hinge: Bool? = nil,
                remote: Bool? = nil, crown: CrownSpec? = nil, buttons: [String: HIDUsage]? = nil,
                removeButtons: [String]? = nil, displays: DisplayHints? = nil) {
        self.touch = touch
        self.multiTouch = multiTouch
        self.hardwareKeyboard = hardwareKeyboard
        self.hinge = hinge
        self.remote = remote
        self.crown = crown
        self.buttons = buttons
        self.removeButtons = removeButtons
        self.displays = displays
    }

    /// self의 값이 있으면 그것을, 없으면 base의 값을 쓴다. 버튼은 합친 뒤 removeButtons를 뺀다.
    public func merged(over base: DeviceCapabilities) -> DeviceCapabilities {
        var out = base
        if let touch { out.touch = touch }
        if let multiTouch { out.multiTouch = multiTouch }
        if let hardwareKeyboard { out.hardwareKeyboard = hardwareKeyboard }
        if let hinge { out.hinge = hinge }
        if let remote { out.remote = remote }
        if let crown { out.crown = crown }
        var buttons = base.buttons ?? [:]
        for (key, value) in self.buttons ?? [:] { buttons[key] = value }
        for key in removeButtons ?? [] { buttons[key] = nil }
        out.buttons = buttons
        out.removeButtons = nil
        if let displays {
            out.displays = DisplayHints(count: displays.count ?? base.displays?.count,
                                        followLit: displays.followLit ?? base.displays?.followLit)
        }
        return out
    }
}

/// 카탈로그 규칙이 보는 기기 정보.
public struct DeviceDescriptor: Hashable, Sendable {
    public var productFamily: String
    public var deviceTypeIdentifier: String
    public var deviceTypeName: String
    public var modelIdentifier: String
    public var runtimeIdentifier: String

    public init(productFamily: String, deviceTypeIdentifier: String = "", deviceTypeName: String = "",
                modelIdentifier: String = "", runtimeIdentifier: String = "") {
        self.productFamily = productFamily
        self.deviceTypeIdentifier = deviceTypeIdentifier
        self.deviceTypeName = deviceTypeName
        self.modelIdentifier = modelIdentifier
        self.runtimeIdentifier = runtimeIdentifier
    }

    public init(device: GHSimDeviceInfo) {
        self.init(productFamily: device.productFamily, deviceTypeIdentifier: device.deviceTypeIdentifier,
                  deviceTypeName: device.deviceTypeName, modelIdentifier: device.modelIdentifier,
                  runtimeIdentifier: device.runtimeIdentifier)
    }

    public init(session: GHDeviceSession) {
        self.init(productFamily: session.productFamily, deviceTypeIdentifier: session.deviceTypeIdentifier,
                  deviceTypeName: session.deviceTypeName, modelIdentifier: session.modelIdentifier,
                  runtimeIdentifier: session.runtimeIdentifier)
    }

    public init(type: GHSimDeviceTypeInfo, runtimeIdentifier: String = "") {
        self.init(productFamily: type.productFamily, deviceTypeIdentifier: type.identifier, deviceTypeName: type.name,
                  modelIdentifier: type.modelIdentifier, runtimeIdentifier: runtimeIdentifier)
    }

    /// 런타임 식별자에서 읽은 버전(예: ...SimRuntime.iOS-27-0 → "27.0"). 모르면 nil.
    public var runtimeVersion: String? { DeviceDescriptor.version(fromRuntimeIdentifier: runtimeIdentifier) }

    static func version(fromRuntimeIdentifier identifier: String) -> String? {
        guard let last = identifier.split(separator: ".").last else { return nil }
        let numbers = last.split(separator: "-").dropFirst().filter { Int($0) != nil }
        return numbers.isEmpty ? nil : numbers.joined(separator: ".")
    }
}

/// 규칙이 맞는 기기. 적힌 항목은 모두 맞아야 하고(그리고), 한 항목 안의 값은 하나만 맞으면 된다(또는).
public struct DeviceMatch: Codable, Hashable, Sendable {
    /// productFamily와 같음(대소문자 무시). 예: "iPhone", "Apple Watch".
    public var productFamily: [String]?
    /// 기기 종류 식별자. *를 쓸 수 있다. 예: "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo*".
    public var deviceType: [String]?
    /// 모델 식별자 앞부분. 예: "iPhone19,".
    public var model: [String]?
    /// 기기 종류 이름에 든 글자. 예: "Ultra".
    public var name: [String]?
    /// 런타임 식별자. *를 쓸 수 있다. 예: "com.apple.CoreSimulator.SimRuntime.iOS-*".
    public var runtime: [String]?
    /// 런타임 버전 하한·상한(포함). 예: "27.0".
    public var minRuntime: String?
    public var maxRuntime: String?

    public init(productFamily: [String]? = nil, deviceType: [String]? = nil, model: [String]? = nil, name: [String]? = nil,
                runtime: [String]? = nil, minRuntime: String? = nil, maxRuntime: String? = nil) {
        self.productFamily = productFamily
        self.deviceType = deviceType
        self.model = model
        self.name = name
        self.runtime = runtime
        self.minRuntime = minRuntime
        self.maxRuntime = maxRuntime
    }

    /// 아무 조건도 없는지(이런 규칙은 아무 기기에도 맞지 않는 것으로 본다).
    public var isEmpty: Bool {
        [productFamily, deviceType, model, name, runtime].allSatisfy { ($0 ?? []).isEmpty } && minRuntime == nil && maxRuntime == nil
    }

    public func matches(_ d: DeviceDescriptor) -> Bool {
        guard !isEmpty else { return false }
        if let list = productFamily, !list.isEmpty,
           !list.contains(where: { $0.caseInsensitiveCompare(d.productFamily) == .orderedSame }) { return false }
        if let list = deviceType, !list.isEmpty, !list.contains(where: { Self.glob($0, d.deviceTypeIdentifier) }) { return false }
        if let list = model, !list.isEmpty, d.modelIdentifier.isEmpty || !list.contains(where: { d.modelIdentifier.hasPrefix($0) }) { return false }
        if let list = name, !list.isEmpty,
           !list.contains(where: { d.deviceTypeName.range(of: $0, options: .caseInsensitive) != nil }) { return false }
        if let list = runtime, !list.isEmpty, !list.contains(where: { Self.glob($0, d.runtimeIdentifier) }) { return false }
        if minRuntime != nil || maxRuntime != nil {
            guard let version = d.runtimeVersion else { return false }
            if let minRuntime, version.compare(minRuntime, options: .numeric) == .orderedAscending { return false }
            if let maxRuntime, version.compare(maxRuntime, options: .numeric) == .orderedDescending { return false }
        }
        return true
    }

    /// *(여러 글자)와 ?(한 글자)를 쓰는 대소문자 무시 비교.
    static func glob(_ pattern: String, _ text: String) -> Bool {
        let p = Array(pattern.lowercased()), t = Array(text.lowercased())
        var pi = 0, ti = 0, star = -1, mark = 0
        while ti < t.count {
            if pi < p.count, p[pi] == "*" {
                star = pi; mark = ti; pi += 1
            } else if pi < p.count, p[pi] == "?" || p[pi] == t[ti] {
                pi += 1; ti += 1
            } else if star >= 0 {
                pi = star + 1; mark += 1; ti = mark
            } else {
                return false
            }
        }
        while pi < p.count, p[pi] == "*" { pi += 1 }
        return pi == p.count
    }
}

/// 기기군 규칙. 처음 맞는 규칙이 기기군과 기본 능력을 정한다.
public struct DeviceFamilyRule: Codable, Hashable, Sendable {
    /// phone, pad, watch, tv, vision. 모르는 값은 unknown으로 읽는다.
    public var family: String
    public var label: String?
    public var match: DeviceMatch
    public var capabilities: DeviceCapabilities

    public init(family: String, label: String? = nil, match: DeviceMatch, capabilities: DeviceCapabilities) {
        self.family = family
        self.label = label
        self.match = match
        self.capabilities = capabilities
    }

    public var deviceFamily: DeviceFamily { DeviceFamily(rawValue: family) ?? .unknown }
}

/// 기기 종류별 프로필. 맞는 프로필을 모두 차례로 겹쳐 쓴다(뒤에 있는 것이 이긴다).
public struct DeviceProfile: Codable, Hashable, Sendable {
    public var id: String
    public var label: String?
    public var note: String?
    /// 기기군을 바꿀 때만 적는다.
    public var family: String?
    public var match: DeviceMatch
    public var capabilities: DeviceCapabilities

    public init(id: String, label: String? = nil, note: String? = nil, family: String? = nil,
                match: DeviceMatch, capabilities: DeviceCapabilities = DeviceCapabilities()) {
        self.id = id
        self.label = label
        self.note = note
        self.family = family
        self.match = match
        self.capabilities = capabilities
    }

    private enum CodingKeys: String, CodingKey { case id, label, note, family, match, capabilities }

    /// capabilities는 비워도 된다(설명만 붙이는 프로필).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        family = try c.decodeIfPresent(String.self, forKey: .family)
        match = try c.decode(DeviceMatch.self, forKey: .match)
        capabilities = try c.decodeIfPresent(DeviceCapabilities.self, forKey: .capabilities) ?? DeviceCapabilities()
    }
}

/// 규칙을 모두 적용한 결과.
public struct ResolvedDeviceProfile: Hashable, Sendable {
    public var family: DeviceFamily
    /// 기기군 이름(카탈로그의 label, 없으면 기본 이름).
    public var familyLabel: String
    /// 맞은 프로필 id(적용 순서).
    public var profileIDs: [String]
    /// 카탈로그 규칙이 기기군을 정했는지(false면 이름으로 짐작했다).
    public var matchedFamilyRule: Bool
    public var capabilities: DeviceCapabilities

    public var touch: Bool { capabilities.touch ?? true }
    public var multiTouch: Bool { capabilities.multiTouch ?? touch }
    public var hardwareKeyboard: Bool { capabilities.hardwareKeyboard ?? true }
    public var remote: Bool { capabilities.remote ?? false }
    /// nil이면 화면 수로 정한다.
    public var hinge: Bool? { capabilities.hinge }
    public var crown: CrownSpec? {
        guard let crown = capabilities.crown, crown.kind != .none else { return nil }
        return crown
    }
    public var buttons: [String: HIDUsage] { capabilities.buttons ?? [:] }
    public func button(_ name: String) -> HIDUsage? { buttons[name] }
    public var displayCount: Int? { capabilities.displays?.count }
    public var followLitDisplay: Bool { capabilities.displays?.followLit ?? false }

    /// 사람이 읽는 능력 목록(예: ["터치", "크라운", "동작 버튼"]).
    public var featureLabels: [String] {
        var out: [String] = []
        if touch { out.append(multiTouch ? String(localized: "멀티 터치") : String(localized: "터치")) }
        if hinge == true || (displayCount ?? 1) >= 2 { out.append(String(localized: "힌지")) }
        if let crown { out.append(crown.kind == .dial ? String(localized: "다이얼") : String(localized: "디지털 크라운")) }
        let names: [(String, String)] = [("side", String(localized: "사이드 버튼")), ("action", String(localized: "동작 버튼")),
                                          ("camera", String(localized: "카메라 제어"))]
        for (key, label) in names where buttons[key] != nil { out.append(label) }
        for key in buttons.keys.sorted() where !names.contains(where: { $0.0 == key }) { out.append(key) }
        if remote { out.append(String(localized: "리모컨")) }
        if hardwareKeyboard { out.append(String(localized: "키보드")) }
        return out
    }
}

/// 기기 프로필 카탈로그(JSON 한 파일).
public struct DeviceCatalog: Codable, Hashable, Sendable {
    /// 이 앱이 읽을 수 있는 가장 높은 형식 버전.
    public static let supportedSchemaVersion = 1

    public var schemaVersion: Int
    /// 내용이 바뀔 때마다 올리는 번호. 큰 쪽을 쓴다.
    public var revision: Int
    public var updated: String?
    public var families: [DeviceFamilyRule]
    public var profiles: [DeviceProfile]

    public init(schemaVersion: Int = DeviceCatalog.supportedSchemaVersion, revision: Int, updated: String? = nil,
                families: [DeviceFamilyRule], profiles: [DeviceProfile]) {
        self.schemaVersion = schemaVersion
        self.revision = revision
        self.updated = updated
        self.families = families
        self.profiles = profiles
    }

    /// 앱에 든 기본 카탈로그.
    public static let builtin: DeviceCatalog = {
        do {
            return try DeviceCatalog.decode(Data(DeviceCatalog.builtinJSON.utf8))
        } catch {
            // 기본 카탈로그는 시험(DeviceCatalogTests)으로 확인한다. 그래도 깨지면 규칙 없이 이름으로 짐작한다.
            return DeviceCatalog(revision: 0, families: [], profiles: [])
        }
    }()

    /// JSON을 읽고 검사한다.
    public static func decode(_ data: Data) throws -> DeviceCatalog {
        let catalog: DeviceCatalog
        do {
            catalog = try JSONDecoder().decode(DeviceCatalog.self, from: data)
        } catch {
            throw GestureHubError(String(localized: "기기 카탈로그를 읽지 못했습니다: \(Self.describe(error))"))
        }
        try catalog.validate()
        return catalog
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// 형식 버전, 중복 id, 빈 조건, 버튼 이름 등을 검사한다.
    public func validate() throws {
        guard schemaVersion >= 1 else { throw GestureHubError(String(localized: "schemaVersion이 잘못됐습니다: \(schemaVersion)")) }
        guard schemaVersion <= Self.supportedSchemaVersion else {
            throw GestureHubError(String(localized: "이 앱보다 새 형식의 카탈로그입니다(schemaVersion \(schemaVersion)). 앱을 업데이트하세요"))
        }
        var seen = Set<String>()
        for profile in profiles {
            guard !profile.id.isEmpty else { throw GestureHubError(String(localized: "id가 빈 프로필이 있습니다")) }
            guard seen.insert(profile.id).inserted else { throw GestureHubError(String(localized: "프로필 id가 겹칩니다: \(profile.id)")) }
            guard !profile.match.isEmpty else { throw GestureHubError(String(localized: "\(profile.id): match 조건이 비었습니다")) }
        }
        for rule in families where rule.match.isEmpty {
            throw GestureHubError(String(localized: "기기군 \(rule.family): match 조건이 비었습니다"))
        }
    }

    /// 기기에 맞는 기기군·능력을 정한다.
    public func resolve(_ d: DeviceDescriptor) -> ResolvedDeviceProfile {
        var family: DeviceFamily
        var label: String?
        var capabilities = DeviceCapabilities()
        var matchedRule = false
        if let rule = families.first(where: { $0.match.matches(d) }) {
            family = rule.deviceFamily
            label = rule.label
            capabilities = rule.capabilities
            matchedRule = true
        } else {
            // 카탈로그에 없는 기기군: 이름으로 짐작하고 그 기기군의 기본값을 쓴다.
            family = DeviceFamily(productFamily: d.productFamily, typeName: d.deviceTypeName)
            if let rule = families.first(where: { $0.deviceFamily == family }) {
                label = rule.label
                capabilities = rule.capabilities
            }
        }
        var ids: [String] = []
        for profile in profiles where profile.match.matches(d) {
            if let raw = profile.family, let changed = DeviceFamily(rawValue: raw), changed != family {
                family = changed
                let rule = families.first { $0.deviceFamily == changed }
                label = rule?.label
                capabilities = rule?.capabilities ?? DeviceCapabilities()
            }
            capabilities = profile.capabilities.merged(over: capabilities)
            ids.append(profile.id)
        }
        capabilities.removeButtons = nil
        return ResolvedDeviceProfile(family: family, familyLabel: label ?? family.label, profileIDs: ids,
                                     matchedFamilyRule: matchedRule, capabilities: capabilities)
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case DecodingError.keyNotFound(let key, let context):
            return String(localized: "\(path(context.codingPath + [key])) 항목이 없습니다")
        case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context):
            return String(localized: "\(path(context.codingPath)) 값의 형식이 맞지 않습니다")
        case DecodingError.dataCorrupted(let context):
            return context.codingPath.isEmpty ? String(localized: "JSON 형식이 아닙니다")
                : String(localized: "\(path(context.codingPath)) 값이 잘못됐습니다")
        default:
            return error.localizedDescription
        }
    }

    private static func path(_ keys: [CodingKey]) -> String {
        keys.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
}
