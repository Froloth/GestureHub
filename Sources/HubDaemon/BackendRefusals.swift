internal import ABCore
internal import BrowserKit
internal import Foundation

/// What the backends chromium and webkit refuse for the arguments alone, before a session or a browser exists.
package enum BackendRefusals {
    package static func check(_ args: [String: Any]) throws {
        let action = args["action"] as? String ?? "", kind = args["backend"] as? String
        _ = try BackendArguments.session(args)
        if action == "click" || action == "fill", let ref = args["ref"] as? String {
            let backend: BackendKind = kind == "webkit" ? .webkit : .chromium
            try BackendArguments.checkRef(ref, backend: backend, generation: nil, document: nil, args: args)
        }
        _ = try BackendArguments.profile(args)
        _ = try BackendArguments.presentation(args)
        try BackendArguments.value { () throws(ABError) in
            if action == "open" || action == "navigate", let url = args["url"] as? String {
                _ = try PageURL(parsing: url)
            }
            // The tabs of webkit have no fixed form.
            if kind == "chromium", action == "select_tab" || action == "close_tab", let tab = args["tab"] as? String {
                _ = try TabID(parsing: tab)
            }
        }
    }
}
