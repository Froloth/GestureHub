import Foundation
import CoreFoundation
import simd

// Immutable capture values. Raw dictionaries are consumed only at this boundary.
public indirect enum ViewInspectorValue: Equatable {
    case null, bool(Bool), number(Double), integer(String), string(String), array([ViewInspectorValue]), object([String: ViewInspectorValue])
    public init(_ raw: Any) throws {
        switch raw {
        case is NSNull: self = .null
        case let n as NSNumber where n.isJSONBool: self = .bool(n.boolValue)
        case let n as NSNumber where !n.isJSONFloat: self = .integer(n.stringValue)
        case let n as NSNumber: try require(n.doubleValue.isFinite, "Nonfinite property"); self = .number(n.doubleValue)
        case let s as String: self = .string(s)
        case let a as [Any]: self = .array(try a.map(Self.init))
        case let d as [String: Any]: self = .object(try d.mapValues(Self.init))
        default: throw ViewInspectorError("Invalid property type")
        }
    }
    public var text: String { displayText(limit: .max) }
    public func displayText(limit: Int = 2000) -> String {
        var out = "", rem = max(0, limit)
        func put(_ s: String) { let p = s.prefix(rem); out += p; rem -= p.count }
        func visit(_ v: ViewInspectorValue) {
            guard rem > 0 else { return }
            switch v {
            case .null: put("Unavailable")
            case .bool(let b): put("\(b)")
            case .number(let n): put("\(n)")
            case .integer(let s), .string(let s): put(s)
            case .array(let a):
                for (i, x) in a.enumerated() where rem > 0 { if i > 0 { put(", ") }; visit(x) }
            case .object(let d):
                for (i, k) in d.keys.sorted().enumerated() where rem > 0 { if i > 0 { put("; ") }; put("\(k): "); visit(d[k]!) }
            }
        }
        visit(self); return rem == 0 ? out + "…" : out
    }
}

// SwiftUI IDs have no membership in the UIKit registry or geometry map.
public enum ViewNodeKind { case uiKit, swiftUI }
public struct SwiftUIGraphProperty { public let id: UInt32; public let attribute, original: ViewInspectorValue }
public struct SwiftUIGraphNode {
    public let id, parentID, hostingNodeID: String, childOrdinal, depth: Int, properties: [SwiftUIGraphProperty]; public internal(set) var children: [String]
    public var typeName: String {
        for p in properties where p.id == 0 {
            if case .object(let a) = p.attribute,
               let t = ["type", "readableType"].compactMap({ if case .string(let s) = a[$0] { s } else { nil } }).first { return t }
        }
        return String(localized: "타입 정보 없음")
    }
}
public struct SwiftUIGraphHost {
    public let hostingNodeID, sceneID, status: String, reason: String?, graphStatus, rendering: ViewInspectorValue, roots: [String], compositeAssetID: String?
    private static let labels = ["available": String(localized: "선언형 계층 수집됨"), "empty": String(localized: "기록된 계층 없음 · 실행 중인 앱의 SwiftUI 기록 준비 필요"),
                                 "overbudget": String(localized: "계층 한도 초과"), "error": String(localized: "계층 수집 실패")]
    public var message: String {
        "SwiftUI: " + (Self.labels[status] ?? String(localized: "계층 사용 불가 · 앱의 SwiftUI 기록 준비 상태 확인 필요")) + (reason.map { " · \($0.prefix(1000))" } ?? "")
    }
}
public struct SwiftUIGraph {
    public let scope, processLifetime: ViewInspectorValue, nodes: [String: SwiftUIGraphNode], hosts: [String: SwiftUIGraphHost], order: [String]
    public static func integer(_ raw: Any?) -> Int? {
        guard let n = raw as? NSNumber, !n.isJSONBool, !n.isJSONFloat, n.doubleValue >= 0, n.doubleValue < Double(Int.max) else { return nil }
        return n.intValue
    }
    public static func parse(_ raw: Any, snapshot: [String: Any], capture: String, context: ViewInspectorContext,
                      uiKit: [String: ViewNode], assets: [String: ViewTextureAsset]) throws -> Self {
        func fail(_ r: String) -> ViewInspectorError { ViewInspectorError("SwiftUI: " + r) }
        func verify(_ ok: Bool, _ r: String) throws { try require(ok, "SwiftUI: " + r) }
        // Validate JSON costs iteratively before recursive typed decoding.
        var stack: [(Any, Int)] = [(raw, 0)], count = 0, strings = 0
        while let (v, depth) = stack.popLast() {
            count += 1; try verify(count <= 200_000 && depth <= 128, "metadata budget exceeded")
            if let s = v as? String {
                strings += s.utf8.count
                try verify(s.utf8.count <= 256 * 1024 && strings <= 8 * 1024 * 1024, "string budget exceeded")
            } else if let d = v as? [String: Any] {
                try verify(d.count <= 8192, "object budget exceeded")
                for (k, val) in d { stack.append((k, depth + 1)); stack.append((val, depth + 1)) }
            } else if let a = v as? [Any] {
                try verify(a.count <= 8192, "array budget exceeded")
                for val in a { stack.append((val, depth + 1)) }
            }
        }
        guard let d = raw as? [String: Any], integer(d["schemaVersion"]) == 1, d.val("captureID") == capture,
              let scope: [String: Any] = snapshot.val("inspectionScope"), let joined: [String: Any] = d.val("inspectionScope"),
              NSDictionary(dictionary: scope).isEqual(to: joined), scope.val("deviceID") == context.deviceID,
              scope.val("displayID") == context.displayID, integer(scope["generation"]) != nil,
              ["bootIdentity", "presentation", "runtime"].allSatisfy({ (scope[$0] as? String)?.isEmpty == false }),
              let lifetime: [String: Any] = snapshot.val("processLifetime"), !lifetime.isEmpty,
              let rawHosts: [[String: Any]] = d.val("hosts"), rawHosts.count <= 64 else { throw fail("capture/scope/lifetime mismatch") }
        var nodes: [String: SwiftUIGraphNode] = [:], hosts: [String: SwiftUIGraphHost] = [:], order: [String] = [], attrs = 0
        let states: Set = ["available", "empty", "unavailable", "error", "overbudget"]
        func checkAttr(_ raw: [String: Any], depth: Int = 0) throws {
            attrs += 1
            try verify(attrs <= 32768 && depth <= 64 && ["type", "readableType", "name"].allSatisfy { raw[$0] == nil || raw[$0] is String }
                       && (raw["flags"].map { integer($0).map { $0 <= Int(UInt32.max) } ?? false } ?? true), "invalid attribute")
            if let sub = raw["subattributes"] {
                guard let list = sub as? [[String: Any]] else { throw fail("invalid subattributes") }
                for c in list { try checkAttr(c, depth: depth + 1) }
            }
        }
        for h in rawHosts {
            guard let host: String = h.val("hostingNodeID"), let ui = uiKit[host], hosts[host] == nil,
                  let scene: String = h.val("sceneID"), !scene.isEmpty, ui.sceneID == scene,
                  let status: String = h.val("status"), states.contains(status), h["graphStatus"] != nil, h.isOptionalString("reason"),
                  let rawNodes: [[String: Any]] = h.val("nodes"), rawNodes.count + nodes.count <= 4096, (status == "available") != rawNodes.isEmpty,
                  let rendering: [String: Any] = h.val("rendering"), let rStat: String = rendering.val("status"),
                  rStat != "empty", states.contains(rStat), rendering.val("representation") == "hostingSubtreeComposite",
                  rendering.isOptionalString("reason") else { throw fail("invalid host/status") }
            var roots: [String] = [], kids: [String: [String]] = [:], active: [String] = []
            for (idx, n) in rawNodes.enumerated() {
                guard let id: String = n.val("id"), id == "swiftui:\(capture):\(host):\(idx)", uiKit[id] == nil, nodes[id] == nil,
                      let ord = integer(n["childOrdinal"]), let propsRaw: [[String: Any]] = n.val("properties"),
                      propsRaw.count <= 64 else { throw fail("invalid node identity/properties") }
                let parent: String, depth: Int
                if n["parentID"] is NSNull {
                    active = []; parent = host; depth = ui.depth + 1; try verify(ord == roots.count, "root ordinal"); roots.append(id)
                } else if let p: String = n.val("parentID"), let prior = nodes[p], prior.hostingNodeID == host {
                    guard let anc = active.firstIndex(of: p) else { throw fail("non-preorder serialized children") }
                    active = Array(active.prefix(anc + 1)); parent = p; depth = prior.depth + 1
                    try verify(ord == kids[p, default: []].count, "child ordinal"); kids[p, default: []].append(id)
                } else { throw fail("parent outside graph or forward/cyclic edge") }
                try verify(depth - ui.depth - 1 <= 64, "graph depth exceeded")
                var ids = Set<UInt32>(), props: [SwiftUIGraphProperty] = []
                for p in propsRaw {
                    guard let num = integer(p["id"]), num <= Int(UInt32.max), ids.insert(UInt32(num)).inserted,
                          let a: [String: Any] = p.val("attribute") else { throw fail("invalid property ID/attribute") }
                    try checkAttr(a); props.append(.init(id: UInt32(num), attribute: try ViewInspectorValue(a), original: try ViewInspectorValue(p)))
                }
                nodes[id] = .init(id: id, parentID: parent, hostingNodeID: host, childOrdinal: ord, depth: depth, properties: props, children: [])
                active.append(id); order.append(id)
            }
            for (id, k) in kids { nodes[id]?.children = k }
            let drawn = rendering["drawHierarchyReturned"], asset: String? = rendering.val("assetID")
            try verify(rendering.isOptionalString("assetID") && (drawn is NSNull || (drawn as? NSNumber)?.isJSONBool == true), "invalid rendering metadata")
            if rStat == "available" {
                guard let asset, ui.assetID == asset, let a = assets[asset], a.nodeID == host,
                      a.representation == .hostingSubtreeComposite, (drawn as? NSNumber)?.boolValue == true else { throw fail("invalid composite asset join") }
            } else { try verify(rendering["assetID"] is NSNull, "failed rendering has asset") }
            hosts[host] = .init(hostingNodeID: host, sceneID: scene, status: status, reason: h.val("reason"),
                                graphStatus: try ViewInspectorValue(h["graphStatus"]!), rendering: try ViewInspectorValue(rendering), roots: roots, compositeAssetID: asset)
        }
        let joinedAssets = Set(hosts.values.compactMap(\.compositeAssetID))
        try verify(assets.values.allSatisfy { $0.representation != .hostingSubtreeComposite || joinedAssets.contains($0.id) }, "unjoined composite")
        return .init(scope: try ViewInspectorValue(scope), processLifetime: try ViewInspectorValue(lifetime), nodes: nodes, hosts: hosts, order: order)
    }
}

/// What an inspector window currently shows: one device display and, after a capture, one bound app process.
public struct ViewInspectorContext: Equatable {
    public let deviceID, displayID: String
    /// Empty before the first capture. Afterwards `pid:seconds.microseconds:path` of the captured process.
    public let targetID: String
    public let targetLabel: String
    /// Advanced by the host whenever the display, presentation or front app may have changed.
    public let presentationRevision: UInt64
    public init(deviceID: String, displayID: String, targetID: String, targetLabel: String, presentationRevision: UInt64) {
        self.deviceID = deviceID; self.displayID = displayID; self.targetID = targetID
        self.targetLabel = targetLabel; self.presentationRevision = presentationRevision
    }
    /// The `targetID` of a process lifetime (PID and start time first).
    public static func targetID(for target: ViewCaptureTarget) -> String {
        "\(target.pid):\(target.start.map { String($0) }.joined(separator: ".")):\(target.path)"
    }
}
/// The host binds the current app only after an explicit capture request and lifetime preflight.
public struct ViewInspectorCapture {
    public let context: ViewInspectorContext, payload: [String: Any]
    public init(context: ViewInspectorContext, payload: [String: Any]) { self.context = context; self.payload = payload }
}
public struct ViewNodeProperty { public let name: String, value, fetchStatus: ViewInspectorValue, format: String? }
public enum ViewTextureRepresentation { case uiKitSelf, hostingSubtreeComposite }
public struct ViewTextureAsset {
    public let representation: ViewTextureRepresentation, id, nodeID, provenance: String, data: Data, width, height: Int
    public static let maxEncoded = 4 * 1024 * 1024
    public static func parse(_ id: String, _ d: [String: Any], captureID: String) throws -> ViewTextureAsset {
        let hdr: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82]
        guard d.val("format") == "png", d.val("encoding") == "base64", d.val("captureID") == captureID,
              let node: String = d.val("nodeID"), let text: String = d.val("data"), text.utf8.count <= ((maxEncoded + 2) / 3) * 4,
              let bytes = Data(base64Encoded: text), bytes.count <= maxEncoded, bytes.count >= 33, bytes.starts(with: hdr) else {
            throw ViewInspectorError("Invalid PNG envelope: \(id)")
        }
        func u32(_ i: Int) -> Int { bytes[i..<(i + 4)].reduce(0) { ($0 << 8) | Int($1) } }
        let w = u32(16), h = u32(20)
        try require((1...4096).contains(w) && (1...4096).contains(h) && d.val("pixelWidth") == w && d.val("pixelHeight") == h
                    && bytes[24] == 8 && [0, 2, 3, 4, 6].contains(bytes[25]) && bytes[26] == 0 && bytes[27] == 0 && bytes[28] <= 1,
                    "Unsupported PNG dimensions/format: \(id)")
        let rep: ViewTextureRepresentation = try (d.val("representation") as String?).map {
            try require($0 == "hostingSubtreeComposite" && d.val("descendantContent") == "all", "Unknown texture representation")
            return .hostingSubtreeComposite
        } ?? .uiKitSelf
        let prov = "\(d.val("sourceProperty") ?? "unknown") · descendants: \(d.val("descendantContent") ?? "unknown") · clipping unverified"
        return .init(representation: rep, id: id, nodeID: node, provenance: prov, data: bytes, width: w, height: h)
    }
}
public struct ViewNode {
    public let id, className: String, parentID: String?, label: String, sceneID: String?, depth, siblingIndex: Int
    public let children: [String], corners: [SIMD2<Float>], windowID, screenID: String?, properties: [ViewNodeProperty]
    public let hidden: Bool?, alpha: Double?, assetID, unavailableReason, editToken: String?, editable: Set<String>
}
/// The edit authority a capture carries. It expires, and any refresh or release revokes it.
public struct ViewEditingGrant: Equatable { public let inspectionID, ownerID, targetEpoch, registryState: String, expiresAt: Date }

public struct ViewInspectorSnapshot {
    public let swiftUI: SwiftUIGraph?, captureID, capturedAt: String, context: ViewInspectorContext
    public let nodes: [String: ViewNode], roots, order: [String], assets: [String: ViewTextureAsset]
    public let editable: Set<String>, editing: ViewEditingGrant?, renderingLimitations: [String]
    public var orderedNodes: [ViewNode] { order.compactMap { nodes[$0] } }
    public static func date(_ text: String) -> Date? {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
    public static func parse(_ envelope: [String: Any], context: ViewInspectorContext) throws -> Self {
        let s: [String: Any] = envelope.val("content").flatMap { ($0 as [String: Any]).val("snapshot") } ?? envelope.val("snapshot") ?? envelope
        guard let capture: String = s.val("captureID"), !capture.isEmpty, let time: String = s.val("capturedAt"),
              let rawRoots: [[String: Any]] = s.val("roots") else { throw ViewInspectorError("Missing capture identity/roots") }
        var nodes: [String: ViewNode] = [:], order: [String] = [], seen = Set<String>()
        func parseNode(_ raw: [String: Any], parent: String?, depth: Int) throws -> String {
            guard depth <= 128, order.count < 10000, let id: String = raw.val("id"), !id.isEmpty, !id.hasPrefix("swiftui:"),
                  seen.insert(id).inserted, let name: String = raw.val("className"), raw.val("parentID") == parent else {
                throw ViewInspectorError("Duplicate, cyclic, invalid or excessive hierarchy")
            }
            order.append(id)
            let geom: [String: Any]? = raw.val("geometry")
            var corners: [SIMD2<Float>] = []
            if let g = geom, let rc: [[Double]] = g.val("corners"), !rc.isEmpty {
                try require(g.val("coordinateSpace") == "UIScreen.fixedCoordinateSpace points" && rc.count == 4
                            && rc.allSatisfy { $0.count == 2 && $0.allSatisfy { $0.isFinite && abs($0) < 10_000_000 } }, "Invalid fixed-space corners")
                corners = rc.map { SIMD2(Float($0[0]), Float($0[1])) }
            }
            try require(raw["children"] == nil || raw["children"] is NSNull || raw["children"] is [[String: Any]], "Invalid children")
            let kids = try (raw.val("children") ?? [[String: Any]]()).map { try parseNode($0, parent: id, depth: depth + 1) }
            let props = try (raw.val("properties") ?? [[String: Any]]()).map { p in
                ViewNodeProperty(name: p.val("propertyName") ?? "Unknown", value: try ViewInspectorValue(p["propertyValue"] ?? NSNull()),
                                  fetchStatus: try ViewInspectorValue(p["fetchStatus"] ?? NSNull()), format: p.val("propertyFormat"))
            }
            let alpha = (raw["alpha"] as? NSNumber)?.doubleValue
            try require(alpha == nil || (alpha!.isFinite && (0...1).contains(alpha!)), "Invalid alpha")
            let hidden = (raw["hidden"] as? NSNumber).flatMap { $0.isJSONBool ? $0.boolValue : nil }
            let screen: [String: Any]? = geom?.val("screen")
            nodes[id] = .init(id: id, className: name, parentID: parent, label: raw.val("accessibilityIdentifier") ?? raw.val("accessibilityLabel") ?? "",
                              sceneID: raw.val("sceneID"), depth: depth, siblingIndex: raw.val("siblingIndex") ?? 0, children: kids, corners: corners,
                              windowID: geom?.val("windowID"), screenID: screen?.val("id"), properties: props, hidden: hidden, alpha: alpha,
                              assetID: raw.val("assetID"), unavailableReason: raw.val("textureUnavailableReason"), editToken: raw.val("editToken"),
                              editable: Set(raw.val("editableProperties") ?? [String]()))
            return id
        }
        let roots = try rawRoots.map { try parseNode($0, parent: nil, depth: 0) }
        let rawAssets: [String: [String: Any]] = s.val("assets") ?? [:]
        try require(rawAssets.count <= 64, "Too many textures")
        var assets: [String: ViewTextureAsset] = [:], encoded = 0, decoded = 0
        for (id, raw) in rawAssets {
            let a = try ViewTextureAsset.parse(id, raw, captureID: capture)
            try require(nodes[a.nodeID]?.assetID == id, "Unknown or mismatched asset node")
            encoded += a.data.count; decoded += a.width * a.height * 4
            try require(encoded <= 16 * 1024 * 1024 && decoded <= 128 * 1024 * 1024, "Texture aggregate budget exceeded")
            assets[id] = a
        }
        try require(nodes.values.allSatisfy { $0.assetID == nil || assets[$0.assetID!]?.nodeID == $0.id }, "Missing asset join")
        let editing: ViewEditingGrant? = (s.val("editing") as [String: Any]?).flatMap { e in
            guard let id: String = e.val("inspectionID"), let own: String = e.val("ownerID"), let ep: String = e.val("targetEpoch"),
                  let st: String = e.val("registryState"), let exp = (e.val("expiresAt") as String?).flatMap(date),
                  !id.isEmpty, !own.isEmpty, !ep.isEmpty else { return nil }
            return .init(inspectionID: id, ownerID: own, targetEpoch: ep, registryState: st, expiresAt: exp)
        }
        let swiftUI = try s["swiftUI"].map { try SwiftUIGraph.parse($0, snapshot: s, capture: capture, context: context, uiKit: nodes, assets: assets) }
        try require(swiftUI != nil || assets.values.allSatisfy { $0.representation == .uiKitSelf }, "Composite requires SwiftUI host join")
        let caps: [String: Any] = s.val("capabilities") ?? [:]
        return .init(swiftUI: swiftUI, captureID: capture, capturedAt: time, context: context, nodes: nodes, roots: roots, order: order,
                     assets: assets, editable: Set(caps.val("editableProperties") ?? [String]()), editing: editing,
                     renderingLimitations: caps.val("renderingLimitations") ?? [])
    }
    public func kind(_ id: String) -> ViewNodeKind? { nodes[id] != nil ? .uiKit : swiftUI?.nodes[id] != nil ? .swiftUI : nil }
    public func children(_ id: String) -> [String] { nodes[id].map { $0.children + (swiftUI?.hosts[id]?.roots ?? []) } ?? swiftUI?.nodes[id]?.children ?? [] }
    public func parent(_ id: String) -> String? { nodes[id]?.parentID ?? swiftUI?.nodes[id]?.parentID }
    public func title(_ id: String) -> String { nodes[id].map { "UIKit · \($0.className) \($0.label)" } ?? "SwiftUI · \((swiftUI?.nodes[id]?.typeName ?? "").prefix(500))" }
    // Ancestor composites include nested hosts and representables. Geometry stays available for selection.
    public func paintsTexture(_ id: String) -> Bool {
        var next = nodes[id]?.parentID
        while let p = next { if swiftUI?.hosts[p]?.compositeAssetID != nil { return false }; next = nodes[p]?.parentID }
        return nodes[id] != nil
    }
    public func visibleIDs(query: String) -> Set<String> {
        guard !query.isEmpty else { return Set(order + (swiftUI?.order ?? [])) }
        var ids = Set<String>()
        func include(_ id: String) { var n: String? = id; while let cur = n { ids.insert(cur); n = parent(cur) } }
        func contains(_ v: ViewInspectorValue) -> Bool {
            switch v {
            case .array(let a): a.contains(where: contains)
            case .object(let d): d.contains { $0.key.localizedCaseInsensitiveContains(query) || contains($0.value) }
            default: v.text.localizedCaseInsensitiveContains(query)
            }
        }
        for n in nodes.values where "\(n.className) \(n.label) \(n.id)".localizedCaseInsensitiveContains(query) { include(n.id) }
        for n in (swiftUI?.nodes ?? [:]).values where n.id.localizedCaseInsensitiveContains(query) || n.properties.contains(where: { contains($0.original) }) { include(n.id) }
        return ids
    }
}

public struct ViewEditCommand {
    public let operationID: UUID, captureID: String, inspection: ViewEditingGrant, editToken, property: String, expected, requested: ViewEditableValue
    public var envelope: [String: Any] {
        ["operationID": operationID.uuidString, "captureID": captureID, "inspectionID": inspection.inspectionID, "ownerID": inspection.ownerID,
         "targetEpoch": inspection.targetEpoch, "editToken": editToken, "property": property, "expected": expected.json, "value": requested.json]
    }
}
public struct ViewEditReceipt {
    public let operationID, status, outcome: String, cleanup, before, requested, observed: ViewInspectorValue, undoToken: String?, needsRefresh: Bool
    public init(_ d: [String: Any]) throws {
        guard let op: String = d.val("operationID"), let status: String = d.val("status") else { throw ViewInspectorError("Missing mutation receipt") }
        operationID = op; self.status = status; outcome = d.val("mutationOutcome") ?? "uncertain"
        cleanup = try ViewInspectorValue(d["cleanup"] ?? NSNull()); before = try ViewInspectorValue(d["before"] ?? NSNull())
        requested = try ViewInspectorValue(d["requested"] ?? NSNull()); observed = try ViewInspectorValue(d["observed"] ?? NSNull())
        undoToken = d.val("undoToken"); needsRefresh = d.val("needsRefresh") ?? true
    }
}
