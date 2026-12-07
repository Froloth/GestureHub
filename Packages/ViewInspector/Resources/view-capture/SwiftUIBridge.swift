import Foundation
import SwiftUI
import UIKit

@MainActor protocol ExternalDebugSource { func externalDebugBytes() -> Data? }
extension _UIHostingView: ExternalDebugSource {
    func externalDebugBytes() -> Data? { _ViewDebug.serializedData(_viewDebugData()) }
}
@MainActor @objc(GHViewInspectorSwiftUIBridge)
public final class GHViewInspectorSwiftUIBridge: NSObject {
    @objc public static func accepts(_ view: UIView) -> Bool { view is any ExternalDebugSource }
    @objc public static func graph(_ view: UIView) -> NSData? { (view as? any ExternalDebugSource)?.externalDebugBytes() as NSData? }
}
