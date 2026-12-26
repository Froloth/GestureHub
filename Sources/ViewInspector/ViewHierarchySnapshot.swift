import Foundation
import CoreFoundation

/// Normalizes helper output into the snapshot dictionary the inspector model parses.
///
/// Two inputs exist. The DebugHierarchy response (address-keyed UIKit objects with optional
/// `snapshotImage` textures) is converted by `debugHierarchy`. The editable capture (token-keyed
/// nodes from the helper's own registry, joined with those textures and the SwiftUI section) is
/// converted by `editable`. Both reject malformed, duplicate, cyclic or over-budget data.
public enum ViewHierarchySnapshot {
    /// Converts a DebugHierarchy response, not an accessibility tree. Addresses are scoped to this capture.
    public static func debugHierarchy(groups: [String: Any], pid: Int32, captureID: String, capturedAt: String,
                                      geometry: [String: Any]? = nil) throws -> [String: Any] {
        try vhDebugHierarchySnapshot(groups: groups, pid: pid, captureID: captureID, capturedAt: capturedAt, geometry: geometry)
    }
    /// Converts an editable capture. Node identity comes only from the helper's owned registry
    /// traversal, never from an address join, and tokens are granted only after verified cleanup.
    public static func editable(result: [String: Any], target: [String: Any]) throws -> [String: Any] {
        try vhEditableSnapshot(result: result, target: target)
    }
    /// A plain-text outline of the same hierarchy with frames and active constraints, for command-line use.
    public static func text(groups: [String: Any], pid: Int32, query: String, seconds: Int, maxLines: Int = 400) -> String {
        vhText(groups: groups, pid: pid, query: query, seconds: seconds, maxLines: maxLines)
    }
}

private let vhNodeLimit = 20_000, vhDepthLimit = 512, vhMaxEnc = 4 * 1024 * 1024, vhMaxTotEnc = 16 * 1024 * 1024, vhMaxDec = 128 * 1024 * 1024
private let vhB64 = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8)
private let vhDepths: [Int: [Int]] = [0: [1, 2, 4, 8, 16], 2: [8, 16], 3: [1, 2, 4, 8], 4: [8, 16], 6: [8, 16]]
private struct TextureRejection: Error { let reason: String }

private func vhNum(_ v: Any?) -> NSNumber? { (v as? NSNumber).flatMap { CFGetTypeID($0) != CFBooleanGetTypeID() ? $0 : nil } }
private func vhIsBool(_ v: Any?) -> Bool { (v as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false }
private func vhUUID(_ v: Any?) -> String? { (v as? String).flatMap { UUID(uuidString: $0) != nil ? $0 : nil } }
private func vhInt(_ v: Any?, max: Double) -> NSNumber? { vhNum(v).flatMap { (0...max).contains($0.doubleValue) && $0.doubleValue.rounded() == $0.doubleValue ? $0 : nil } }
private func vhFinite(_ v: Any?) -> Double? { ((v as? String).flatMap(Double.init) ?? (v as? NSNumber)?.doubleValue).flatMap { $0.isFinite ? $0 : nil } }
private func vhNull(_ v: Any?) -> Any { v ?? NSNull() }

/// Validates base64 and decodes only the PNG signature + IHDR + CRC (never full pixels).
private func vhDecodePNG(data: String, pw: Double, ph: Double, captureID: String, nodeID: String) throws -> (asset: [String: Any], w: Int, h: Int) {
    let bytes = data.utf8, pad = bytes.reversed().prefix { $0 == 61 }.count, tail = String(data.suffix(4))
    guard bytes.count >= 44, bytes.count % 4 == 0, pad <= 2, bytes.dropLast(pad).allSatisfy(vhB64.contains),
          let tailBytes = Data(base64Encoded: tail), tailBytes.base64EncodedString() == tail,
          let hdr = Data(base64Encoded: String(data.prefix(44))), hdr.count == 33,
          hdr.prefix(16).elementsEqual([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82]) else {
        throw TextureRejection(reason: "Invalid base64 or PNG IHDR.")
    }
    func u32(_ o: Int) -> Int { hdr[o..<(o + 4)].reduce(0) { ($0 << 8) | Int($1) } }
    let crc = hdr[12..<29].reduce(UInt32(0xffffffff)) { acc, b in
        (0..<8).reduce(acc ^ UInt32(b)) { c, _ in (c >> 1) ^ ((c & 1) == 1 ? 0xedb88320 : 0) }
    } ^ 0xffffffff
    guard UInt32(u32(29)) == crc, vhDepths[Int(hdr[25])]?.contains(Int(hdr[24])) == true,
          hdr[26] == 0, hdr[27] == 0, hdr[28] <= 1 else { throw TextureRejection(reason: "Invalid PNG IHDR fields or checksum.") }
    let w = u32(16), h = u32(20)
    guard (1...4096).contains(w), (1...4096).contains(h) else { throw TextureRejection(reason: "PNG dimensions exceed the texture budget.") }
    return (["format": "png", "encoding": "base64", "data": data, "pixelWidth": w, "pixelHeight": h, "pointWidth": pw, "pointHeight": ph,
             "sourceProperty": "snapshotImage", "descendantContent": "unknown", "captureID": captureID, "nodeID": nodeID], w, h)
}

private func vhDebugHierarchySnapshot(groups: [String: Any], pid: Int32, captureID: String,
                                    capturedAt: String, geometry: [String: Any]? = nil) throws -> [String: Any] {
    guard pid > 0, !captureID.isEmpty, !capturedAt.isEmpty,
          let windows = (groups["com.apple.UIKit.UIWindow"] as? [String: Any])?["debugHierarchyObjects"] as? [Any] else {
        throw ViewInspectorError("View hierarchy response has no recognizable window group.")
    }
    let geomNodes = geometry?["nodes"] as? [String: Any] ?? [:]
    var candidates: [(String, [String: Any])] = [], ids = Set<String>()
    func parse(_ raw: Any, parent: String?, order: Int, depth: Int) throws -> [String: Any] {
        guard depth <= vhDepthLimit, ids.count < vhNodeLimit, let obj = raw as? [String: Any],
              let id = obj["objectID"] as? String, !id.isEmpty, ids.insert(id).inserted,
              let name = obj["className"] as? String, !name.isEmpty else {
            throw ViewInspectorError("View hierarchy response contains invalid or duplicate nodes.")
        }
        let props = obj["properties"] as? [[String: Any]] ?? []
        let imgs = props.filter { $0["propertyName"] as? String == "snapshotImage" }
        guard imgs.count <= 1 else { throw ViewInspectorError("Duplicate snapshotImage property.") }
        if let img = imgs.first { candidates.append((id, img)) }
        func prop(_ k: String) -> Any? { props.first { $0["propertyName"] as? String == k }?["propertyValue"] }
        let rf = prop("frame") as? [Any] ?? [], frame = rf.count == 4 ? rf.compactMap(vhFinite) : []
        let hidden = vhFinite(prop("hidden")).flatMap { $0 == 0 || $0 == 1 ? $0 == 1 : nil }
        var children: [[String: Any]]?
        if let group = obj["childGroup"] {
            guard let list = (group as? [String: Any])?["debugHierarchyObjects"] as? [Any] else {
                throw ViewInspectorError("View hierarchy response contains an invalid child group.")
            }
            children = try list.enumerated().map { try parse($0.element, parent: id, order: $0.offset, depth: depth + 1) }
        }
        let safeProps = props.map { p -> [String: Any] in
            guard p["propertyName"] as? String == "snapshotImage" else { return p }
            var copy = p, img = p["propertyValue"] as? [String: Any]
            img?.removeValue(forKey: "imageData"); copy["propertyValue"] = vhNull(img); return copy
        }
        return ["id": id, "className": name, "parentID": vhNull(parent), "siblingIndex": order, "properties": safeProps,
                "assetID": NSNull(), "textureUnavailableReason": "No captured snapshotImage.", "editToken": NSNull(),
                "editableProperties": [String](), "geometry": vhNull(geomNodes[id]), "frame": vhNull(frame.count == 4 ? frame : nil),
                "frameCoordinateSpace": "superview points", "hidden": vhNull(hidden), "alpha": vhNull(vhFinite(prop("alpha"))),
                "accessibilityIdentifier": vhNull(prop("accessibilityIdentifier") as? String),
                "accessibilityLabel": vhNull(prop("accessibilityLabel") as? String), "children": vhNull(children)]
    }
    var roots = try windows.enumerated().map { try parse($0.element, parent: nil, order: $0.offset, depth: 0) }
    var totalEnc = 0, budgetsOK = candidates.count <= 64
    for (_, p) in candidates {
        guard let len = ((p["propertyValue"] as? [String: Any])?["imageData"] as? String)?.utf8.count else { continue }
        if len > vhMaxEnc || totalEnc + len > vhMaxTotEnc { budgetsOK = false } else { totalEnc += len }
    }
    var assets: [String: [String: Any]] = [:], nodeAssets: [String: String] = [:], reasons: [String: String] = [:], decoded = 0
    for (id, prop) in candidates {
        guard budgetsOK else { reasons[id] = "Texture wire budget exceeded."; continue }
        guard prop["propertyFormat"] as? String == "image", prop["propertyRuntimeType"] as? String == "UIImage",
              vhNum(prop["fetchStatus"])?.doubleValue == 4, let val = prop["propertyValue"] as? [String: Any],
              let data = val["imageData"] as? String, let meta = val["metadata"] as? [String: Any],
              let pw = vhNum(meta["width"])?.doubleValue, let ph = vhNum(meta["height"])?.doubleValue,
              pw.isFinite, ph.isFinite, pw > 0, ph > 0 else {
            reasons[id] = "Image property or point dimensions unavailable."; continue
        }
        do {
            let (asset, w, h) = try vhDecodePNG(data: data, pw: pw, ph: ph, captureID: captureID, nodeID: id)
            guard decoded + w * h * 4 <= vhMaxDec else { throw TextureRejection(reason: "Decoded texture budget exceeded.") }
            decoded += w * h * 4; let aid = UUID().uuidString; assets[aid] = asset; nodeAssets[id] = aid
        } catch let rej as TextureRejection { reasons[id] = rej.reason }
    }
    if !candidates.isEmpty {
        func attach(_ node: [String: Any]) -> [String: Any] {
            var n = node; let id = node["id"] as! String
            if let aid = nodeAssets[id] { n["assetID"] = aid; n["textureUnavailableReason"] = NSNull() }
            else if let reason = reasons[id] { n["textureUnavailableReason"] = reason }
            if let kids = node["children"] as? [[String: Any]] { n["children"] = kids.map(attach) }
            return n
        }
        roots = roots.map(attach)
    }
    return ["captureID": captureID, "capturedAt": capturedAt, "pid": pid, "roots": roots,
            "identityScope": "capture and process lifetime only", "processLifetime": NSNull(), "appIdentity": NSNull(),
            "screenGeometry": NSNull(), "screenshot": NSNull(), "assets": assets, "editing": NSNull(),
            "capabilities": ["textures": !assets.isEmpty, "editableProperties": [String](), "reasons": ["Editing is not qualified."]],
            "coordinateLimit": "Frame is in superview points; transforms and screen conversion are unavailable."]
}

private func vhNormalizeSwiftUI(_ rawSection: Any, result: [String: Any], captureID: String, target: [String: Any],
                                nodes: [String: [String: Any]], assets: inout [String: [String: Any]],
                                nodeAssets: inout [String: String]) throws -> [String: Any] {
    guard var section = rawSection as? [String: Any], section["schemaVersion"] as? Int == 1,
          section["captureID"] as? String == captureID, let scope = section["inspectionScope"] as? [String: Any],
          let retScope = result["inspectionScope"] as? [String: Any], scope["deviceID"] as? String == target["deviceID"] as? String,
          var hosts = section["hosts"] as? [[String: Any]], hosts.count <= 64 else {
        throw ViewInspectorError("Invalid SwiftUI capture or inspection scope.")
    }
    guard try ViewInspectionScope(wire: scope) == ViewInspectionScope(wire: retScope) else { throw ViewInspectorError("Inspection scope differs.") }
    let validStatus = ["available", "empty", "unavailable", "error", "overbudget"]
    var hostIDs = Set<String>(), graphIDs = Set<String>(), graphCount = 0
    for i in hosts.indices {
        var host = hosts[i]
        guard let tok = host["hostingNodeID"] as? String, let node = nodes[tok], hostIDs.insert(tok).inserted,
              host["sceneID"] as? String == node["sceneID"] as? String, let graph = host["nodes"] as? [[String: Any]],
              let status = host["status"] as? String, validStatus.contains(status), (status == "available") == !graph.isEmpty,
              var ren = host["rendering"] as? [String: Any], ren["representation"] as? String == "hostingSubtreeComposite" else {
            throw ViewInspectorError("Invalid SwiftUI hosting association or outcome.")
        }
        graphCount += graph.count; guard graphCount <= 4096 else { throw ViewInspectorError("SwiftUI node budget exceeded.") }
        var localIDs = Set<String>()
        for (ord, item) in graph.enumerated() {
            guard let id = item["id"] as? String, id == "swiftui:\(captureID):\(tok):\(ord)", graphIDs.insert(id).inserted,
                  item["editToken"] == nil, item["editableProperties"] == nil,
                  let props = item["properties"] as? [[String: Any]], props.count <= 64,
                  let child = item["childOrdinal"] as? Int, child >= 0,
                  item["parentID"] is NSNull || (item["parentID"] as? String).map(localIDs.contains) == true else {
                throw ViewInspectorError("Invalid SwiftUI topology or authority.")
            }
            var propIDs = Set<UInt32>()
            for p in props {
                guard let n = vhInt(p["id"], max: Double(UInt32.max)), propIDs.insert(n.uint32Value).inserted,
                      p["attribute"] is [String: Any] else { throw ViewInspectorError("Invalid SwiftUI property ID or attribute.") }
            }
            localIDs.insert(id)
        }
        if ren["status"] as? String == "available" {
            guard ren["drawHierarchyReturned"] as? Bool == true, let data = ren["data"] as? String,
                  let pw = ren["pointWidth"] as? Double, let ph = ren["pointHeight"] as? Double else {
                throw ViewInspectorError("SwiftUI composite lacks a successful draw receipt.")
            }
            guard let pid = (target["pid"] as? NSNumber)?.int32Value, pid > 0, data.utf8.count <= vhMaxEnc,
                  pw.isFinite, ph.isFinite, pw > 0, ph > 0,
                  var asset = (try? vhDecodePNG(data: data, pw: pw, ph: ph, captureID: captureID, nodeID: tok))?.asset else {
                throw ViewInspectorError("SwiftUI composite PNG rejected.")
            }
            var cand = assets; if let old = nodeAssets[tok] { cand.removeValue(forKey: old) }
            let aid = UUID().uuidString
            asset["representation"] = "hostingSubtreeComposite"; asset["descendantContent"] = "all"
            asset["sourceProperty"] = "drawHierarchy(afterScreenUpdates:false)"; cand[aid] = asset
            let enc = cand.values.reduce(0) { $0 + (($1["data"] as? String)?.utf8.count ?? 0) }
            let pix = cand.values.reduce(0) { $0 + ($1["pixelWidth"] as? Int ?? 0) * ($1["pixelHeight"] as? Int ?? 0) * 4 }
            if cand.count <= 64 && enc <= vhMaxTotEnc && pix <= vhMaxDec { assets = cand; nodeAssets[tok] = aid; ren["assetID"] = aid }
            else { ren["status"] = "overbudget"; ren["reason"] = "Shared texture budget exceeded." }
        }
        ["data", "pointWidth", "pointHeight"].forEach { ren.removeValue(forKey: $0) }
        host["rendering"] = ren; hosts[i] = host
    }
    section["hosts"] = hosts; return section
}

private func vhEditableSnapshot(result: [String: Any], target: [String: Any]) throws -> [String: Any] {
    guard result["status"] as? String == "success", let captureID = vhUUID(result["captureID"]), let capturedAt = result["captureTime"] as? String,
          let retTgt = result["target"] as? [String: Any], NSDictionary(dictionary: retTgt).isEqual(to: target),
          var editing = result["editing"] as? [String: Any], editing["registryState"] as? String == "active",
          let expires = vhNum(editing["expiresAt"]), expires.doubleValue.isFinite,
          let raw = result["editableNodes"] as? [[String: Any]], !raw.isEmpty, raw.count <= vhNodeLimit,
          let cleanup = result["cleanup"] as? [String: Any], cleanup["childrenReaped"] as? Bool == true,
          cleanup["detach"] as? String == "success", (cleanup["recovery"] as? [String: Any])?["verified"] as? Bool == true else {
        throw ViewInspectorError("Editable capture lacks owned identity or verified cleanup.")
    }
    guard ["inspectionID", "ownerID", "targetEpoch"].allSatisfy({ vhUUID(editing[$0]) != nil && editing[$0] as? String == result[$0] as? String }) else {
        throw ViewInspectorError("Editable capture context differs.")
    }
    var nodes: [String: [String: Any]] = [:], children: [String: [String]] = [:], roots: [String] = []
    for node in raw {
        guard let id = vhUUID(node["editToken"]), node["id"] as? String == id, nodes[id] == nil,
              let name = node["className"] as? String, !name.isEmpty, name.utf8.count <= 512,
              vhUUID(node["windowToken"]) != nil, vhIsBool(node["hidden"]),
              let alpha = vhNum(node["alpha"])?.doubleValue, (0...1).contains(alpha),
              vhInt(node["siblingIndex"], max: Double(vhNodeLimit)) != nil else {
            throw ViewInspectorError("Invalid editable node identity or value.")
        }
        nodes[id] = node
        if node["parentToken"] is NSNull { roots.append(id) }
        else if let p = vhUUID(node["parentToken"]) { children[p, default: []].append(id) }
        else { throw ViewInspectorError("Invalid editable node parent.") }
    }
    guard nodes.values.allSatisfy({ n in
        (n["windowToken"] as? String).flatMap({ nodes[$0] }) != nil &&
        (n["parentToken"] is NSNull || (n["parentToken"] as? String).flatMap({ nodes[$0] }) != nil)
    }) else { throw ViewInspectorError("Editable node graph is incomplete.") }
    var assets: [String: [String: Any]] = [:], nodeAssets: [String: String] = [:], reasons: [String: String] = [:]
    let texState = result["textureCapture"] as? [String: Any]
    var texReason = texState?["reason"] as? String ?? "No matching texture was returned by the collector."
    if let groups = (result["hierarchy"] as? [String: Any])?["topLevelGroups"] as? [String: Any],
       let joins = result["textureJoins"] as? [String: [String: Any]], joins.count <= vhNodeLimit,
       case let tokens = joins.values.compactMap({ $0["nodeToken"] as? String }),
       tokens.count == joins.count, Set(tokens).count == joins.count,
       texState?["sameOperationIdentity"] as? Bool == true, let pid = target["pid"] as? NSNumber {
        do {
            let tex = try vhDebugHierarchySnapshot(groups: groups, pid: pid.int32Value, captureID: captureID, capturedAt: capturedAt)
            let decoded = tex["assets"] as? [String: [String: Any]] ?? [:]; var seen = Set<String>()
            func join(_ raw: [String: Any]) {
                if let addr = raw["id"] as? String, let b = joins[addr], let tok = b["nodeToken"] as? String,
                   let node = nodes[tok], node["className"] as? String == b["className"] as? String,
                   raw["className"] as? String == b["className"] as? String,
                   (raw["parentID"] as? String) == (b["parentAddress"] as? String), seen.insert(tok).inserted {
                    let jp = (b["parentAddress"] as? String).flatMap { joins[$0]?["nodeToken"] as? String }
                    if (node["parentToken"] as? String) != jp { reasons[tok] = "Texture parent identity does not match the editable node." }
                    else if let aid = raw["assetID"] as? String, var asset = decoded[aid] {
                        asset["nodeID"] = tok; asset["identityJoin"] = "same operation; retained live view and verified class/parent graph"
                        assets[aid] = asset; nodeAssets[tok] = aid
                    } else { reasons[tok] = raw["textureUnavailableReason"] as? String }
                }
                for child in raw["children"] as? [[String: Any]] ?? [] { join(child) }
            }
            for root in tex["roots"] as? [[String: Any]] ?? [] { join(root) }
        } catch { texReason = "Texture hierarchy was rejected: \(error)" }
    }
    var swiftUI: [String: Any]?
    if let rawSec = result["swiftUI"] {
        swiftUI = try vhNormalizeSwiftUI(rawSec, result: result, captureID: captureID, target: target, nodes: nodes, assets: &assets, nodeAssets: &nodeAssets)
    } else if result["swiftUIRaw"] != nil || result["inspectionScope"] != nil { throw ViewInspectorError("SwiftUI section was not normalized.") }
    var visited = Set<String>()
    func order(_ id: String) -> Int { nodes[id]?["siblingIndex"] as? Int ?? 0 }
    func build(_ id: String, window: String, depth: Int) throws -> [String: Any] {
        guard depth <= vhDepthLimit, visited.insert(id).inserted, var node = nodes[id],
              node["windowToken"] as? String == window else { throw ViewInspectorError("Editable graph has a cycle, depth overflow, or changed window.") }
        node["parentID"] = node.removeValue(forKey: "parentToken")
        node["children"] = try (children[id] ?? []).sorted { order($0) < order($1) }.map { try build($0, window: window, depth: depth + 1) }
        node["editableProperties"] = ["hidden", "alpha"]
        node["properties"] = [["propertyName": "hidden", "propertyValue": node["hidden"]!], ["propertyName": "alpha", "propertyValue": node["alpha"]!]]
        node["assetID"] = vhNull(nodeAssets[id])
        node["textureUnavailableReason"] = nodeAssets[id] == nil ? (reasons[id] ?? texReason) : NSNull()
        node["frameCoordinateSpace"] = "superview points"; node["accessibilityIdentifier"] = NSNull(); node["accessibilityLabel"] = NSNull()
        return node
    }
    let tree = try roots.sorted { order($0) < order($1) }.map { try build($0, window: $0, depth: 0) }
    guard visited.count == nodes.count else { throw ViewInspectorError("Editable capture has unreachable nodes.") }
    let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    editing["expiresAt"] = iso.string(from: Date(timeIntervalSince1970: expires.doubleValue))
    let hasHost = nodes.values.contains { let n = $0["className"] as? String ?? ""; return n.hasPrefix("_TtGC7SwiftUI14_UIHostingView") || n.hasPrefix("SwiftUI._UIHostingView<") }
    let limits = hasHost && swiftUI == nil ? [String(localized: "SwiftUI 텍스트·도형이 텍스처에서 누락될 수 있습니다. 트리는 UIKit 뷰 계층입니다.")] : []
    var snap: [String: Any] = ["captureID": captureID, "capturedAt": capturedAt, "processLifetime": target, "roots": tree, "assets": assets,
                               "editing": editing, "screenGeometry": NSNull(), "verified": false, "overlayEnabled": false,
                               "capabilities": ["textures": !assets.isEmpty, "editableProperties": ["hidden", "alpha"],
                                                "renderingLimitations": limits, "reasons": limits + (assets.isEmpty ? [texReason] : [])]]
    if let swiftUI { snap["swiftUI"] = swiftUI; snap["inspectionScope"] = swiftUI["inspectionScope"] }
    return snap
}

private func vhText(groups: [String: Any], pid: Int32, query: String, seconds: Int, maxLines: Int = 400) -> String {
    let attrs = ("left right top bottom leading trailing width height centerX centerY lastBaseline firstBaseline "
        + "leftMargin rightMargin topMargin bottomMargin leadingMargin trailingMargin centerXWithinMargins centerYWithinMargins")
        .split(separator: " ")
    func val(_ o: [String: Any], _ k: String) -> Any? {
        (o["properties"] as? [[String: Any]])?.first { $0["propertyName"] as? String == k }?["propertyValue"]
    }
    func num(_ a: Any?) -> Double? { (a as? String).flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } }
    func short(_ n: Double) -> String { String(format: n == n.rounded() ? "%.0f" : "%.1f", n) }
    func objs(_ c: Any?) -> [[String: Any]] {
        ((c as? [String: Any])?["debugHierarchyObjects"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
    }
    var constraints: [String: [String]] = [:], ids = Set<String>(), lines: [String] = []
    func collect(_ any: Any?) {
        if let list = any as? [Any] { list.forEach(collect); return }
        guard let o = any as? [String: Any] else { return }
        if let id = o["objectID"] as? String, o["className"] is String { ids.insert(id) }
        o.values.forEach { if $0 is [Any] || $0 is [String: Any] { collect($0) } }
    }
    collect(groups)
    for c in objs(groups["com.apple.UIKit.NSLayoutConstraint"]) {
        guard val(c, "active") as? String != "0", let first = val(c, "firstItem") as? [String: Any],
              let firstAddr = first["memoryAddress"] as? String else { continue }
        let attr: (String) -> String = {
            let n = Int(val(c, $0) as? String ?? "") ?? 0
            return (1...attrs.count).contains(n) ? String(attrs[n - 1]) : "attribute(\(n))"
        }
        var line = "\(attr("firstAttribute")) \([-1: "<=", 0: "=", 1: ">="][Int(val(c, "relation") as? String ?? "0") ?? 0] ?? "?") "
        if let sec = val(c, "secondItem") as? [String: Any], let addr = sec["memoryAddress"] as? String {
            let other = addr == firstAddr ? "self" : "\((sec["className"] as? String ?? "?").split(separator: ".").last ?? "")(\(addr))"
            line += "\(other).\(attr("secondAttribute"))"
            if let m = num(val(c, "multiplier")), m != 1 { line += " × \(short(m))" }
            if let k = num(val(c, "constant")), k != 0 { line += k > 0 ? " + \(short(k))" : " − \(short(-k))" }
        } else { line += short(num(val(c, "constant")) ?? 0) }
        if let p = num(val(c, "priority")), p != 1000 { line += " @\(short(p))" }
        if let id = val(c, "identifier") as? String, !id.isEmpty { line += " id=\(id)" }
        constraints[firstAddr, default: []].append(line)
    }
    let wanted = query.lowercased()
    func describe(_ v: [String: Any], depth: Int, inMatch: Bool) {
        let id = v["objectID"] as? String ?? "?", cls = v["className"] as? String ?? "?"
        let ident = val(v, "accessibilityIdentifier") as? String ?? "", label = val(v, "accessibilityLabel") as? String ?? ""
        let matches = inMatch || wanted.isEmpty || [cls, ident, label].contains { $0.lowercased().contains(wanted) }
        if matches {
            guard lines.count < maxLines else { return }
            var line = String(repeating: "  ", count: depth) + "\(cls) (\(id))"
            if let f = (val(v, "frame") as? [Any])?.compactMap(num), f.count == 4 {
                line += " \(short(f[0])),\(short(f[1])) \(short(f[2]))×\(short(f[3]))"
            }
            if val(v, "hidden") as? String == "1" { line += " hidden" }
            if let a = num(val(v, "alpha")), a < 1 { line += " alpha=\(short(a))" }
            if !ident.isEmpty { line += " id=\(ident)" }
            if !label.isEmpty { line += " \"\(label.prefix(60))\"" }
            if let t = val(v, "text") as? String, !t.isEmpty { line += " text=\"\(t.prefix(60))\"" }
            lines.append(line)
            for c in constraints[id] ?? [] where lines.count < maxLines { lines.append(String(repeating: "  ", count: depth + 1) + "| " + c) }
        }
        objs(v["childGroup"]).forEach { describe($0, depth: matches ? depth + 1 : depth, inMatch: matches && !wanted.isEmpty) }
    }
    objs(groups["com.apple.UIKit.UIWindow"]).forEach { describe($0, depth: 0, inMatch: false) }
    let header = "Views of pid \(pid) (\(ids.count) objects; capture session \(seconds) s; screen alignment unverified). "
        + "Each line: class (address) x,y width×height in its superview, then hidden, alpha, id, label, text. "
        + "Lines with | are the view's active constraints (first item is the view; self is the view)."
    if lines.isEmpty { return header + "\n" + (wanted.isEmpty ? "No window." : "No view matches \"\(query)\".") }
    return header + "\n" + lines.joined(separator: "\n") + (lines.count >= maxLines ? "\n… more views: use query to narrow." : "")
}
