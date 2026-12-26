import Foundation
import GestureKit

/// What a window and the menu say when the simulators cannot be reached.
package enum SimulatorConnection {
    package static func problem(_ error: Error) -> String {
        guard error is DeveloperTools.Missing else {
            return String(localized: "CoreSimulator에 연결하지 못했습니다: \(error.localizedDescription)")
        }
        return String(localized: "시뮬레이터를 쓰려면 Xcode를 설치해 한 번 열거나, 이미 설치한 Xcode를 터미널에서 “sudo xcode-select -s /Applications/Xcode.app” 명령으로 선택하세요.")
    }
}
