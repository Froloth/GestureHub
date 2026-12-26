public import ABCore
internal import Foundation

/// Turns a `DevToolsEndpoint` into the browser's WebSocket URL, asking the DevTools HTTP server
/// (`GET /json/version`) when the endpoint is not a WebSocket URL already.
public enum DevToolsEndpointResolver {
    /// A `/json/version` body larger than this is refused.
    static let maxBodyLength = 1024 * 1024

    public static func resolve(
        _ endpoint: DevToolsEndpoint
    ) async throws(ABError) -> WebSocketURL {
        switch endpoint {
        case .webSocket(let url):
            return url
        case let .discovery(host, port):
            let body = try await fetchVersion(host: host, port: port)
            return try webSocketURL(fromVersionBody: body)
        }
    }

    /// Reads `webSocketDebuggerUrl` from a `/json/version` body. It must be a loopback `ws://` URL too.
    public static func webSocketURL(fromVersionBody body: [UInt8]) throws(ABError) -> WebSocketURL {
        guard let version = try? JSONCoding.decode(JSONValue.self, from: body),
            let raw = version["webSocketDebuggerUrl"]?.stringValue
        else {
            throw ABError(
                .engineError, "the DevTools endpoint's /json/version has no webSocketDebuggerUrl",
                hint: "check that the port belongs to a Chromium browser started with --remote-debugging-port")
        }
        guard case .webSocket(let url) = try DevToolsEndpoint.parse(raw) else {
            throw ABError(.engineError, "the DevTools endpoint reported a webSocketDebuggerUrl that is not ws://")
        }
        return url
    }

    static func versionRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("close", forHTTPHeaderField: "Connection")
        return request
    }

    private static func fetchVersion(
        host: String,
        port: Int
    ) async throws(ABError) -> [UInt8] {
        let authority = WebSocketURL(host: host, port: port, path: "/").authority
        do {
            guard DevToolsEndpoint.loopbackHosts.contains(host),
                let url = URL(string: "http://\(authority)/json/version") else { throw URLError(.badURL) }
            let configuration = URLSessionConfiguration.ephemeral
            configuration.connectionProxyDictionary = [:]
            configuration.httpCookieStorage = nil
            configuration.urlCredentialStorage = nil
            let session = URLSession(configuration: configuration)
            defer { session.invalidateAndCancel() }
            let request = versionRequest(url)
            let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirect())
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            var body: [UInt8] = []
            for try await byte in bytes {
                guard body.count < maxBodyLength else {
                    throw ABError(.engineError, "the DevTools endpoint's /json/version is over \(maxBodyLength) bytes")
                }
                body.append(byte)
            }
            guard status == 200 else {
                throw ABError(.engineError, "GET http://\(authority)/json/version answered HTTP \(status)")
            }
            return body
        } catch let error as ABError {
            throw error
        } catch {
            throw ABError(
                .engineError, "cannot reach the DevTools endpoint at \(authority): \(error.localizedDescription)",
                hint: "start the browser with --remote-debugging-port=\(port), or check the port", retryable: true)
        }
    }
}

/// A discovery response must never redirect to a non-loopback or TLS endpoint.
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        session.delegateQueue.addOperation { completionHandler(nil) }
    }
}
