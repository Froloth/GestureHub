import ABCore
import Darwin
import Foundation

/// Shared by offline clients and a single generation of the app's browser service.
package struct BrowserSettings: Sendable {
    private struct File: Decodable {
        let home: String?
        let pin: String?
        let language: String?
        let sessionIdleSeconds: Int?
    }

    package let home: BrowserHome
    package let defaultHome: BrowserHome
    package let isolated: Bool
    package let environment: [String: String]

    package init(state: URL, isolated: Bool, override: String? = nil) throws {
        self.isolated = isolated
        let file = try Self.read(state.appendingPathComponent("browser.json"))
        let standard = isolated ? state.appendingPathComponent("BrowserHub")
            : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/BrowserHub")
        let path = [override, file?.home].compactMap { $0 }.first { !$0.isEmpty } ?? standard.path
        guard path.hasPrefix("/") else { throw ABError(.invalidArguments, "Browser home must be absolute: \(path)") }
        home = BrowserHome(folder: URL(fileURLWithPath: path))
        defaultHome = BrowserHome(folder: standard)
        if isolated {
            let root = Self.real(state)
            for folder in [home.folder, standard] {
                guard Self.real(folder).hasPrefix(root + "/") else {
                    throw ABError(.invalidArguments, "Browser home \(folder.path) must be inside \(root)")
                }
                for name in ["daemon.lock", "browsers", "browsers/current.json", "chrome-sockets"] {
                    let child = folder.appendingPathComponent(name)
                    guard Self.real(child).hasPrefix(root + "/") else {
                        throw ABError(.invalidArguments, "\(child.path) escapes \(root)")
                    }
                }
            }
        }
        var values = [AppPaths.homeEnvironmentKey: path]
        values["BROWSERHUB_AUTOMATED_CHROME"] = file?.pin
        values["BROWSERHUB_LANG"] = file?.language
        values["BROWSERHUB_SESSION_IDLE_SECONDS"] = file?.sessionIdleSeconds.map(String.init)
        environment = values
    }

    /// The resolved production default is the only home allowed to import the retired profiles.
    package var importsRetiredProfiles: Bool {
        !isolated && Self.real(home.folder) == Self.real(defaultHome.folder)
    }

    package func check(home expected: String) throws {
        guard !expected.isEmpty else { return }
        let actual = Self.real(home.folder)
        guard expected.hasPrefix("/"), Self.real(URL(fileURLWithPath: expected)) == actual else {
            throw ABError(.invalidArguments, "Browser home \(expected) differs from GestureHub's \(actual)")
        }
    }

    /// URL.resolvingSymlinksInPath can leave a symlinked parent unresolved when the leaf is absent.
    package static func real(_ url: URL) -> String {
        var parent = url.standardizedFileURL
        var tail: [String] = []
        while parent.path != "/", !FileManager.default.fileExists(atPath: parent.path) {
            tail.append(parent.lastPathComponent)
            parent.deleteLastPathComponent()
        }
        return tail.reversed().reduce(parent.resolvingSymlinksInPath()) { $0.appendingPathComponent($1) }.path
    }

    private static func read(_ url: URL) throws -> File? {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0, errno == ENOENT { return nil }
        guard fd >= 0 else { throw ABError(.invalidArguments, "Cannot open \(url.path)") }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_mode & 0o077 == 0, info.st_size <= 65536 else {
            throw ABError(.invalidArguments, "\(url.path) must be an owner-only settings file (chmod 600)")
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        do {
            let data = try handle.read(upToCount: 65537) ?? Data()
            return try JSONDecoder().decode(File.self, from: data)
        } catch {
            throw ABError(.invalidArguments, "Invalid \(url.path): \(error)")
        }
    }
}
