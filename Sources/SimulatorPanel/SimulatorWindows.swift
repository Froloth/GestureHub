import GestureKit
import SwiftUI

/// 시뮬레이터 창을 여닫고 세는 앱 쪽. 패널은 다른 창을 모른다.
@MainActor
package protocol SimulatorWindows: AnyObject {
    var hub: SimulatorHub? { get }
    var budget: SimulatorBudgetMonitor { get }
    var realDevices: RealDevicesModel { get }
    func start()
    func use(_ openWindow: OpenWindowAction)
    func openSimulatorWindow(udid: String?, activate: Bool)
    func preferredInitialUDID(requested: String?) -> String?
    func modelSelectionChanged()
    func isWindowVisible(for model: AppModel) -> Bool
    func isKeyWindow(for model: AppModel) -> Bool
    func refreshCoordination(allowAutoOpen: Bool)
}
