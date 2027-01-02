import Darwin
public import Foundation

/// Resolve on the calling side, including symlinks that leave an otherwise ordinary project.
public struct HostPaths: Sendable {
    public let directory: URL
    public let home: URL

    public init(directory: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.directory = directory
        self.home = home
    }

    package static func removable(flags: UInt32, homeVolume: Bool) -> Bool {
        !homeVolume && flags & UInt32(MNT_REMOVABLE) != 0
    }

    public func requiresClient(_ file: URL) -> Bool {
        let resolved = file.resolvingSymlinksInPath().standardizedFileURL
        for folder in ["Desktop", "Documents", "Downloads", "Library/Mobile Documents", "Library/CloudStorage"] {
            let root = home.appendingPathComponent(folder).standardizedFileURL.path.lowercased()
            let paths = [file.path.lowercased(), resolved.path.lowercased()]
            for path in paths where path == root || path.hasPrefix(root + "/") {
                return true
            }
        }
        var parent = resolved
        while !FileManager.default.fileExists(atPath: parent.path), parent.path != "/" {
            parent.deleteLastPathComponent()
        }
        var volumeInfo = statfs()
        var homeInfo = statfs()
        guard statfs(parent.path, &volumeInfo) == 0 else { return true }
        let same = statfs(home.path, &homeInfo) == 0 && homeInfo.f_fsid.val == volumeInfo.f_fsid.val
        if Self.removable(flags: volumeInfo.f_flags, homeVolume: same) { return true }
        let keys: Set<URLResourceKey> = [.volumeIsLocalKey, .volumeIsRemovableKey, .volumeIsEjectableKey]
        guard let volume = try? parent.resourceValues(forKeys: keys) else { return true }
        let external = volume.volumeIsRemovable == true || volume.volumeIsEjectable == true
        return volume.volumeIsLocal != true || (!same && external)
    }

    public func resolve(_ message: inout [String: Any], expandHome: Bool = true) -> Bool {
        guard message["method"] as? String == "tools/call",
              var params = message["params"] as? [String: Any],
              let name = params["name"] as? String,
              var args = params["arguments"] as? [String: Any] else { return false }
        func expanded(_ path: String) -> String {
            guard expandHome, path.hasPrefix("~/") else { return path }
            return home.appendingPathComponent(String(path.dropFirst(2))).path
        }
        if name == "browser" {
            resolveBrowserPaths(&args, expandHome: expandHome)
            params["arguments"] = args
            message["params"] = params
            return false
        }
        guard ["app", "inspect", "physical", "run_scenario", "install_app"].contains(name) else { return false }
        var local = false
        func absolute(_ path: String) -> String {
            let file = URL(fileURLWithPath: expanded(path), relativeTo: directory).absoluteURL
            if requiresClient(file) { local = true }
            return file.path
        }
        for key in ["path", "baseline_path"] {
            if let path = args[key] as? String, !path.isEmpty { args[key] = absolute(path) }
        }
        if let paths = args["paths"] as? [String] { args["paths"] = paths.map(absolute) }
        if let timeline = args["timeline"] as? String, !timeline.isEmpty,
           let first = timeline.trimmingCharacters(in: .whitespacesAndNewlines).first, first != "{", first != "[" {
            args["timeline"] = absolute(timeline)
        }
        params["arguments"] = args
        message["params"] = params
        return local
    }

    private func resolveBrowserPaths(_ args: inout [String: Any], expandHome: Bool) {
        // Keep parent components for the daemon's path checks. Cookie paths belong to the site.
        func file(_ raw: String) -> String {
            let path = expandHome && raw.hasPrefix("~/")
                ? home.appendingPathComponent(String(raw.dropFirst(2))).path : raw
            return path.isEmpty || path.hasPrefix("/") ? path : directory.appendingPathComponent(path).path
        }
        if args["action"] as? String == "command",
           let command = args["command"] as? String, var options = args["options"] as? [String: Any] {
            let keys = command == "cookie delete" ? ["output", "save_as"] : ["output", "save_as", "path"]
            for key in keys {
                if let path = options[key] as? String { options[key] = file(path) }
            }
            if let paths = options["files"] as? [String] { options["files"] = paths.map(file) }
            args["options"] = options
            return
        }
        let keys = (args["action"] as? String) == "cookies"
            ? ["output", "save_as"] : ["output", "output_dir", "save_as", "path"]
        for key in keys {
            if let path = args[key] as? String { args[key] = file(path) }
        }
        if let paths = args["files"] as? [String] { args["files"] = paths.map(file) }
    }
}
