import Foundation
import Darwin

/// Locates the `view-capture` helper directory and reports whether its resident image is built.
public struct ViewCaptureResources: Equatable {
    public static let directoryName = "view-capture"
    public static let entryPoint = "capture.py"
    public static let residentManifest = "resident-build.json"

    /// The directory that contains `capture.py`.
    public let directory: URL
    public init(directory: URL) { self.directory = directory }

    public var entryPointURL: URL { directory.appendingPathComponent(Self.entryPoint) }
    /// The resident helper image and its manifest exist. The helper verifies their hashes itself.
    public var isResidentBuilt: Bool {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(Self.residentManifest)),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let image = manifest["image"] as? String, !image.contains("/") else { return false }
        return FileManager.default.fileExists(atPath: directory.appendingPathComponent(image).path)
    }

    /// Candidate directories in lookup order: an explicit override, the main bundle's resources,
    /// a directory next to the executable, then this package's own resource bundle.
    public static func candidates(override: URL? = nil, mainBundle: Bundle = .main,
                                  executable: String = CommandLine.arguments[0]) -> [URL] {
        let exe = URL(fileURLWithPath: executable).resolvingSymlinksInPath().standardizedFileURL
        return [override,
                mainBundle.resourceURL?.appendingPathComponent(directoryName),
                exe.deletingLastPathComponent().appendingPathComponent(directoryName),
                Bundle.module.resourceURL?.appendingPathComponent(directoryName)].compactMap { $0 }
    }

    /// The first candidate that has `capture.py`. A candidate with a built resident image wins over one without.
    public static func locate(override: URL? = nil, mainBundle: Bundle = .main,
                              executable: String = CommandLine.arguments[0]) throws -> ViewCaptureResources {
        let found = candidates(override: override, mainBundle: mainBundle, executable: executable)
            .map(ViewCaptureResources.init(directory:))
            .filter { FileManager.default.fileExists(atPath: $0.entryPointURL.path) }
        guard let first = found.first(where: \.isResidentBuilt) ?? found.first else {
            throw ViewInspectorError("View capture resources are unavailable.")
        }
        return first
    }

    /// Builds and ad-hoc signs the arm64 Simulator resident image into a new directory, under the watchdog.
    /// `destination` must not exist. Nothing is launched, installed or booted. Call from a background thread.
    @discardableResult
    public func buildResident(into destination: URL, limits: ProcessWatchdog.Limits = .build) throws -> ViewCaptureResources {
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw ViewInspectorError("Resident build destination already exists.")
        }
        let outcome = try ProcessWatchdog.run(
            executable: "/usr/bin/xcrun",
            arguments: ["python3", "-I", "-B", directory.appendingPathComponent("build_resident.py").path, destination.path],
            environment: ViewCaptureSession.helperEnvironment(), limits: limits)
        let built = ViewCaptureResources(directory: destination)
        guard outcome.isClean, outcome.exitStatus == 0, built.isResidentBuilt else {
            throw ViewInspectorError("Resident helper build failed.")
        }
        return built
    }
}

/// Runs captures and edits through the bundled helper. Every call is synchronous, must run off the
/// main thread, starts exactly one supervised helper process and returns only after that process
/// and all of its children are gone.
///
/// Nothing in this type runs unless the caller invokes one of its methods: creating a session,
/// reading identities or building requests never attaches a debugger.
public struct ViewCaptureSession {
    /// One helper invocation. Tests replace it; the default runs the real helper under `ProcessWatchdog`.
    public typealias Launcher = (_ arguments: [String], _ folder: URL, _ cancellation: ViewCaptureCancellation) throws -> [String: Any]

    public var resources: () throws -> ViewCaptureResources
    public var limits: ProcessWatchdog.Limits
    /// Parent of the private per-operation directories (requests, results and failure evidence).
    public var scratchRoot: URL
    public var launcher: Launcher?

    public init(resources: @escaping () throws -> ViewCaptureResources = { try ViewCaptureResources.locate() },
                limits: ProcessWatchdog.Limits = .capture,
                scratchRoot: URL = FileManager.default.temporaryDirectory, launcher: Launcher? = nil) {
        self.resources = resources; self.limits = limits; self.scratchRoot = scratchRoot; self.launcher = launcher
    }

    /// Variables that could redirect the helper's interpreter, loader or roles are removed.
    static func helperEnvironment(_ base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        base.filter { !$0.key.hasPrefix("PYTHON") && !$0.key.hasPrefix("DYLD_") && !$0.key.hasPrefix("GESTUREHUB_VI_") }
    }

    // MARK: Identity

    /// Read-only identity probe. It does not attach, launch, stop or resume the app.
    public static func target(pid: Int32, deviceID: String) throws -> ViewCaptureTarget {
        do { return ViewCaptureTarget(try ViewTargetIdentity.read(pid: pid, deviceID: deviceID)) }
        catch { throw ViewInspectorError(String(describing: error)) }
    }

    // MARK: Operations

    /// Captures the UIKit hierarchy (and SwiftUI graph when a scope is given) and registers editable nodes.
    public func capture(_ request: ViewEditableCaptureRequest,
                        cancellation: ViewCaptureCancellation = .init()) throws -> ViewCaptureResult {
        let wire = try ViewCaptureWire.capture(request)
        var result = try runEditable(wire, cancellation: cancellation)
        if result["status"] as? String == "success" {
            do { result["snapshot"] = try ViewHierarchySnapshot.editable(result: result, target: request.target.json) }
            catch { result["status"] = "invalidResponse"; result["message"] = String(describing: error); result["needsRefresh"] = true }
        }
        return try ViewCaptureResult(result)
    }
    /// Writes `hidden` or `alpha` on one view in the running app's memory.
    public func edit(_ request: ViewEditRequest, cancellation: ViewCaptureCancellation = .init()) throws -> ViewMutationResult {
        try ViewMutationResult(runEditable(try ViewCaptureWire.edit(request), cancellation: cancellation), operationID: request.operationID)
    }
    /// Restores the value an earlier edit replaced. The helper refuses when the live value is not the applied one.
    public func revert(_ request: ViewRevertRequest, cancellation: ViewCaptureCancellation = .init()) throws -> ViewMutationResult {
        try ViewMutationResult(runEditable(try ViewCaptureWire.revert(request), cancellation: cancellation), operationID: request.operationID)
    }
    /// Gives up the edit authority of an inspection.
    public func release(_ request: ViewReleaseRequest, cancellation: ViewCaptureCancellation = .init()) throws -> ViewMutationResult {
        try ViewMutationResult(runEditable(try ViewCaptureWire.release(request), cancellation: cancellation), operationID: request.operationID)
    }
    /// Terminates the app and launches it again with SwiftUI view recording on. Call only for an
    /// explicit click, after the inspection was released and that release was verified.
    public func prepareSwiftUIRecording(target: ViewCaptureTarget, scope: ViewInspectionScope,
                                        cancellation: ViewCaptureCancellation) throws -> [String: Any] {
        let wire = try ViewCaptureWire.recordingPreparation(target: target, scope: scope)
        let folder = try makeFolder(), file = folder.appendingPathComponent("recording-request.json")
        try Self.writePrivate(file, contents: try JSONSerialization.data(withJSONObject: wire))
        var result = try launch(["--prepare-recording", file.path], folder, cancellation)
        if result["status"] as? String == "success" { try? FileManager.default.removeItem(at: folder) }
        else { result["evidenceDirectory"] = folder.path }
        return result
    }

    // MARK: Helper process

    private func runEditable(_ wire: [String: Any], cancellation: ViewCaptureCancellation) throws -> [String: Any] {
        guard !Thread.isMainThread else { throw ViewInspectorError("View capture and editing must run off the main thread.") }
        let folder = try makeFolder(), file = folder.appendingPathComponent("request.json")
        try Self.writePrivate(file, contents: try JSONSerialization.data(withJSONObject: wire))
        do {
            var result = try launch(["--capture", file.path], folder, cancellation)
            // Evidence is kept for every outcome that is not a verified success.
            if ["success", "noChange"].contains(result["status"] as? String ?? "") { try? FileManager.default.removeItem(at: folder) }
            else { result["evidenceDirectory"] = folder.path }
            return result
        } catch {
            return ViewCaptureWire.uncertainReceipt(for: wire, message: String(describing: error), evidence: folder.path)
        }
    }

    private func launch(_ arguments: [String], _ folder: URL, _ cancellation: ViewCaptureCancellation) throws -> [String: Any] {
        if let launcher { return try launcher(arguments, folder, cancellation) }
        return try runHelper(arguments: arguments, folder: folder, cancellation: cancellation)
    }

    private func runHelper(arguments: [String], folder: URL, cancellation: ViewCaptureCancellation) throws -> [String: Any] {
        let resource = try resources()
        guard FileManager.default.fileExists(atPath: resource.entryPointURL.path) else {
            throw ViewInspectorError("View capture resource is unavailable.")
        }
        let output = folder.appendingPathComponent("result.json")
        try Self.writePrivate(output, contents: nil)
        let descriptor = open(output.path, O_WRONLY | O_NOFOLLOW)
        guard descriptor >= 0 else { throw ViewInspectorError("Cannot open private capture result.") }
        defer { close(descriptor) }
        let cancelFile = folder.appendingPathComponent("cancel")
        let outcome = try ProcessWatchdog.run(
            executable: "/usr/bin/xcrun", arguments: ["python3", "-I", "-B", resource.entryPointURL.path] + arguments,
            environment: Self.helperEnvironment(), standardOutput: descriptor, limits: limits,
            isCancelled: { cancellation.isCancelled },
            // Cooperative: the helper sees this file, detaches and reaps its own children first.
            onCancel: { try? Self.writePrivate(cancelFile, contents: Data()) })
        guard outcome.reason == .completed, !outcome.forced else {
            throw ViewInspectorError("Capture supervisor exceeded its deadline; recovery is unverified. Evidence: \(folder.path)")
        }
        guard outcome.survivors.isEmpty else {
            throw ViewInspectorError("Capture helper children could not be terminated. Evidence: \(folder.path)")
        }
        let size = (try FileManager.default.attributesOfItem(atPath: output.path)[.size] as? NSNumber)?.intValue ?? 0
        guard size <= 32 * 1024 * 1024, var value = try JSONSerialization.jsonObject(with: Data(contentsOf: output)) as? [String: Any],
              value["status"] is String else { throw ViewInspectorError("Invalid view capture helper response.") }
        if !outcome.reapedStragglers.isEmpty {
            // The helper ended while its debugger children were alive. They are gone now, but the app's state is unknown.
            value["status"] = "cleanupFailed"; value["needsRefresh"] = true
            value["hostReapedChildren"] = outcome.reapedStragglers.map { Int($0) }
            value["message"] = "Helper children outlived the supervisor and were terminated by the host watchdog."
            value.removeValue(forKey: "editing"); value.removeValue(forKey: "editableNodes")
        }
        return value
    }

    private func makeFolder() throws -> URL {
        guard let real = realpath(scratchRoot.path, nil) else { throw ViewInspectorError("Cannot resolve private capture directory.") }
        defer { free(real) }
        let folder = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("gesturehub-views-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return folder
    }
    static func writePrivate(_ url: URL, contents: Data?) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: contents, attributes: [.posixPermissions: 0o600]) else {
            throw ViewInspectorError("Cannot create private capture file.")
        }
    }
}
