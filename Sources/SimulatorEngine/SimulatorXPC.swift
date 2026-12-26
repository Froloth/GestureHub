import Foundation
import GestureCore
import IOKit
import ObjectiveC
import XPC
import SimBridge

/// CoreDevice features that a booted simulator (Xcode 27+) exposes as XPC endpoints through `SimDevice lookup:error:`.
///
/// The hinge angle and the foldable orientation picker are not reachable through Indigo or `devicectl`, so this
/// bridge talks to the simulator's CoreDevice services directly (sim2host XPC).
public enum SimulatorXPC {
    static let digitizerFeature = "com.apple.coredevice.feature.remote.hid.digitizer"
    static let vendorFeature = "com.apple.coredevice.feature.remote.hid.vendordefined"
    static let motionFeature = "com.apple.coredevice.feature.monitormotion"
    static let hingeAngleAction = "com.apple.coredevice.action.streamhingeangle"

    // MARK: - Public API

    /// Reads the live hinge angle (0 closed ... 180 open flat, degrees) from the simulator's motion service.
    public static func readLiveHingeAngle(session: GHDeviceSession, udid: String, timeout: TimeInterval = 5,
                                          cancel: CancellationFlag? = nil) throws -> Double {
        let conn = try connection(session: session, service: motionFeature)
        let sample = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var angle: Double?
        var failure = ""
        var completed = false
        xpc_connection_set_event_handler(conn) { event in
            let type = xpc_get_type(event)
            lock.lock(); defer { lock.unlock() }
            guard !completed else { return }
            if type == XPC_TYPE_ERROR {
                if let desc = xpc_dictionary_get_string(event, XPC_ERROR_KEY_DESCRIPTION) {
                    failure = String(cString: desc)
                } else {
                    failure = "XPC connection error"
                }
                completed = true
                sample.signal()
                return
            }
            guard type == XPC_TYPE_DICTIONARY else { return }
            if let err = xpc_dictionary_get_dictionary(event, "CoreDevice.error") {
                if let info = xpc_dictionary_get_dictionary(err, "userInfo"),
                   let text = xpc_dictionary_get_string(info, "NSDebugDescription") ?? xpc_dictionary_get_string(info, "NSLocalizedDescription") {
                    failure = String(cString: text)
                } else {
                    failure = "CoreDevice error"
                }
                completed = true
                sample.signal()
                return
            }
            guard let status = xpc_dictionary_get_dictionary(event, "CoreDevice.XPCMessageKey.sideChannelStatus"),
                  let pushing = xpc_dictionary_get_dictionary(status, "pushing"),
                  let elements = xpc_dictionary_get_array(pushing, "elements"), xpc_array_get_count(elements) > 0,
                  let first = xpc_array_get_dictionary(elements, 0),
                  let value = xpc_dictionary_get_dictionary(first, "angle") else { return }
            let parsed = xpc_dictionary_get_double(value, "value")
            guard parsed.isFinite else { return }
            angle = parsed
            completed = true
            sample.signal()
        }
        xpc_connection_resume(conn)
        defer { xpc_connection_cancel(conn) }

        let version = coreDeviceVersion()
        var sideChannel = UUID().uuid
        let proxy = dictionary()
        withUnsafeBytes(of: &sideChannel) { xpc_dictionary_set_uuid(proxy, "sideChannel", $0.bindMemory(to: UInt8.self).baseAddress!) }
        xpc_connection_send_message(conn, dictionary([
            "CoreDevice.featureIdentifier": motionFeature,
            "CoreDevice.actionIdentifier": hingeAngleAction,
            "CoreDevice.deviceIdentifier": udid,
            "CoreDevice.invocationIdentifier": UUID().uuidString,
            "CoreDevice.coreDeviceVersion": [
                "components": array((version.components + Array(repeating: 0, count: max(3 - version.components.count, 0))).map(xpc_uint64_create)),
                "originalComponentsCount": Int64(version.components.count),
                "stringValue": version.string,
            ] as [String: Any],
            "CoreDevice.CoreDeviceDDIProtocolVersion": Int64(0),
            "CoreDevice.input": [
                "streamProxy": proxy,
                "actualInput": [
                    "updateInterval": array([xpc_int64_create(0), xpc_uint64_create(100_000_000_000_000_000)]),
                    "changeThreshold": ["value": 0.5, "unit": ["symbol": "°", "converter": ["coefficient": 1.0, "constant": 0.0]]],
                ] as [String: Any],
            ] as [String: Any],
        ]))

        let deadline = DispatchTime.now() + max(0.1, timeout)
        var answered = false
        while !answered, DispatchTime.now() < deadline {
            try cancel?.check()
            answered = sample.wait(timeout: min(deadline, .now() + 0.02)) == .success
        }
        guard answered else {
            throw GestureHubError("The simulator did not report its hinge angle within \(timeout) s.")
        }
        lock.lock(); defer { lock.unlock() }
        if let angle { return angle }
        throw GestureHubError("The simulator did not report its hinge angle\(failure.isEmpty ? "" : ": \(failure)").")
    }

    /// Sends one Virtualization device control (for example `orientation-picker-control` / `enum` / `"portrait"`,
    /// or `hinge-slider-control` / `range` / `90.0`) as a vendor-defined HID report.
    ///
    /// The event wakes `dtuhidd` in the guest. On iOS 27 that can detach the SimulatorHID built-in button and keyboard
    /// services (see `SimHIDDispatcher`), so after a successful send the dispatcher's service cache is dropped and refreshed.
    public static func sendVendorDeviceControl(session: GHDeviceSession, udid: String, source: String, type: String, value: Any) throws {
        try sendVendorDeviceControl(session: session, dispatcher: SimHIDDispatcher(udid: udid, gate: SpawnGate(name: session.name)),
                                    source: source, type: type, value: value)
    }

    static func sendVendorDeviceControl(session: GHDeviceSession, dispatcher: SimHIDDispatcher, source: String, type: String,
                                        value: Any) throws {
        let udid = dispatcher.udid
        let report: [String: Any] = ["provider": "com.apple.Virtualization.VirtualMachines", "source": source, "type": type, "value": value]
        guard let serialized = IOCFSerialize(report as CFDictionary, CFOptionFlags(kIOCFSerializeToBinary)) else {
            throw GestureHubError("The device control \(source) could not be serialized.")
        }
        let payload = dictionary([
            "usagePage": UInt64(0xFF61), "usage": UInt64(0x5B), "version": UInt64(0),
            "data": serialized as Data,
        ])
        // Vendor-defined events travel on the digitizer HID endpoint, routed by featureIdentifier. The connection is
        // kept per device (see `VendorChannels`); a broken one is replaced once.
        let message = dictionary([
            "messageType": "IndigoVendorDefinedEvent", "isBarrier": false,
            "featureIdentifier": vendorFeature, "payload": payload,
        ])
        var lastError = ""
        for _ in 0..<2 {
            let channel = try VendorChannels.channel(session: session, udid: udid)
            xpc_connection_send_message(channel.connection, message)
            let done = DispatchSemaphore(value: 0)
            xpc_connection_send_barrier(channel.connection) { done.signal() }
            guard done.wait(timeout: .now() + 2) == .success else {
                VendorChannels.discard(udid: udid, channel)
                throw GestureHubError("The device control \(source) was not delivered. Read the device state before retrying.")
            }
            guard let failure = channel.failure else { lastError = ""; break }
            lastError = failure
            VendorChannels.discard(udid: udid, channel)
        }
        if !lastError.isEmpty {
            throw GestureHubError("The device control \(source) failed: \(lastError).")
        }
        dispatcher.invalidateQueries()
        dispatcher.refreshServiceStatus()
    }

    // MARK: - Connection

    /// One digitizer connection per device, reused for every vendor report.
    ///
    /// The guest honors vendor reports only on the first digitizer connection a host process opens: a report sent on
    /// a later connection of the same process is dropped without an error (iPhone Duo, iOS 27.2: a second
    /// `orientation-picker-control` or `hinge-slider-control` report in one MCP session had no effect). Keeping the
    /// connection open makes every report land. A connection that reported an XPC error is discarded and reopened.
    final class VendorChannel: @unchecked Sendable {
        let connection: xpc_connection_t
        let device: ObjectIdentifier
        private let lock = NSLock()
        private var error: String?

        init(connection: xpc_connection_t, device: ObjectIdentifier) {
            self.connection = connection
            self.device = device
        }
        var failure: String? { lock.withLock { error } }
        func fail(_ text: String) { lock.withLock { if error == nil { error = text } } }
    }

    enum VendorChannels {
        private static let lock = NSLock()
        nonisolated(unsafe) private static var channels: [String: VendorChannel] = [:]

        /// The open channel for this device's current CoreSimulator session, or a new one.
        static func channel(session: GHDeviceSession, udid: String) throws -> VendorChannel {
            let device = ObjectIdentifier(try simDevice(of: session))
            return try lock.withLock {
                if let open = channels[udid], open.device == device, open.failure == nil { return open }
                if let stale = channels.removeValue(forKey: udid) { xpc_connection_cancel(stale.connection) }
                let conn = try connection(session: session, service: digitizerFeature)
                let channel = VendorChannel(connection: conn, device: device)
                xpc_connection_set_event_handler(conn) { [weak channel] event in
                    guard xpc_get_type(event) == XPC_TYPE_ERROR else { return }
                    channel?.fail(xpc_dictionary_get_string(event, XPC_ERROR_KEY_DESCRIPTION).map { String(cString: $0) } ?? "XPC connection error")
                }
                xpc_connection_resume(conn)
                channels[udid] = channel
                return channel
            }
        }

        /// Closes the channel if it is still the open one for the device.
        static func discard(udid: String, _ channel: VendorChannel) {
            lock.withLock {
                guard channels[udid] === channel else { return }
                channels.removeValue(forKey: udid)
                xpc_connection_cancel(channel.connection)
            }
        }
    }

    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
    private static let endpointCreateFn: (@convention(c) (mach_port_t, UInt64, UInt64) -> UnsafeMutableRawPointer?)? = {
        dlsym(rtldDefault, "xpc_endpoint_create_mach_port_4sim").map {
            unsafeBitCast($0, to: (@convention(c) (mach_port_t, UInt64, UInt64) -> UnsafeMutableRawPointer?).self)
        }
    }()
    private static let enableSim2HostFn: (@convention(c) (xpc_connection_t) -> Void)? = {
        dlsym(rtldDefault, "xpc_connection_enable_sim2host_4sim").map {
            unsafeBitCast($0, to: (@convention(c) (xpc_connection_t) -> Void).self)
        }
    }()

    /// The CoreSimulator `SimDevice` behind a session.
    static func simDevice(of session: GHDeviceSession) throws -> NSObject {
        guard let device = session.rawDevice as? NSObject else {
            throw GestureHubError("The session has no CoreSimulator device.")
        }
        return device
    }

    static func connection(session: GHDeviceSession, service: String) throws -> xpc_connection_t {
        let device = try simDevice(of: session)
        typealias LookupFn = @convention(c) (AnyObject, Selector, NSString, AutoreleasingUnsafeMutablePointer<NSError?>?) -> UInt32
        let selector = NSSelectorFromString("lookup:error:")
        guard device.responds(to: selector), let imp = class_getMethodImplementation(object_getClass(device), selector) else {
            throw GestureHubError("This CoreSimulator has no lookup:error:.")
        }
        var error: NSError?
        let port = unsafeBitCast(imp, to: LookupFn.self)(device, selector, service as NSString, &error)
        guard port != 0 else {
            throw GestureHubError("The simulator has no \(service) (it needs Xcode 27 or later and a fully booted simulator): \(error?.localizedDescription ?? "no reason").")
        }
        guard let createEndpoint = endpointCreateFn,
              let enableSim2Host = enableSim2HostFn,
              let rawEndpoint = createEndpoint(port, 0, 0) else {
            mach_port_deallocate(mach_task_self_, port)
            throw GestureHubError("macOS has no XPC connection to simulator ports.")
        }
        guard let endpoint = Unmanaged<AnyObject>.fromOpaque(rawEndpoint).takeRetainedValue() as? xpc_object_t else {
            throw GestureHubError("macOS has no XPC connection to simulator ports.")
        }
        let conn = xpc_connection_create_from_endpoint(endpoint)
        enableSim2Host(conn)
        return conn
    }

    static func coreDeviceVersion() -> (string: String, components: [UInt64]) {
        let string = Bundle(path: "/Library/Developer/PrivateFrameworks/CoreDevice.framework")?
            .infoDictionary?["CFBundleShortVersionString"] as? String ?? "651.31"
        return (string, string.split(separator: ".").compactMap { UInt64($0) })
    }

    // MARK: - XPC values

    static func dictionary(_ entries: [String: Any] = [:]) -> xpc_object_t {
        let d = xpc_dictionary_create(nil, nil, 0)
        for (key, value) in entries {
            switch value {
            case let s as String: xpc_dictionary_set_string(d, key, s)
            case let b as Bool: xpc_dictionary_set_bool(d, key, b)
            case let u as UInt64: xpc_dictionary_set_uint64(d, key, u)
            case let i as Int64: xpc_dictionary_set_int64(d, key, i)
            case let f as Double: xpc_dictionary_set_double(d, key, f)
            case let data as Data: data.withUnsafeBytes { xpc_dictionary_set_data(d, key, $0.baseAddress, $0.count) }
            case let sub as [String: Any]: xpc_dictionary_set_value(d, key, dictionary(sub))
            case let object as xpc_object_t: xpc_dictionary_set_value(d, key, object)
            default: break
            }
        }
        return d
    }

    static func array(_ items: [xpc_object_t]) -> xpc_object_t {
        let a = xpc_array_create(nil, 0)
        items.forEach { xpc_array_append_value(a, $0) }
        return a
    }
}
