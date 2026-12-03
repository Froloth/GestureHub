import Foundation
import GestureKit
import SimBridge

// Apple Vision Pro 시선·손·머리 명령. 좌표는 화면 대비 0~1 비율(왼쪽 위 원점).

let visionUsage = """
Apple Vision Pro (시선·손·머리)
  vision tap <x> <y> [--hold 초]                   그곳을 보고 집기(0.5초 이상이면 길게 누르기)
  vision drag <x1> <y1> <x2> <y2> [--duration 초] [--scroll]
                                                   보고 집은 채 끌기. 기본은 창·물체가 커서를 따라오고,
                                                   --scroll은 목록 스크롤이 커서를 따라온다
  vision zoom <x> <y> <배율> [각도] [--duration 초] 양손으로 집어 확대·축소, 회전(양수 = 시계 방향)
  vision hover <x> <y>                             시선만 옮기기
  vision camera                                    지금 머리(시점) 자세
  vision camera reset                              시점을 처음으로
  vision camera set <x> <y> <z> [좌우°] [위아래°]   시점 지정(미터·도. 좌우 양수 = 왼쪽으로 돈다)
  vision camera move <오른쪽> <위> <앞>            머리 기준으로 옮기기(미터)
  vision camera turn <좌우°> [위아래°]             제자리에서 고개 돌리기
  vision camera orbit <좌우°> [위아래°] [--distance 1.5]   앞쪽 지점을 중심으로 돌기
"""

/// vision 명령을 실행한다. args에는 vision 다음 인자들이 남아 있다.
func runVisionCommand(_ controller: DeviceController, duration: Double?, hold: Double?, distance: Double?, dump: Bool) throws {
    let input = try VisionInput(controller: controller)

    func number(_ i: Int, _ what: String) throws -> Double {
        let s = try positional(i, what)
        guard let v = Double(s) else { throw CLIError(description: "\(what)은(는) 숫자여야 합니다: \(s)") }
        return v
    }
    func optionalNumber(_ i: Int) -> Double? { i < args.count ? Double(args[i]) : nil }

    let sub = try positional(0, "vision 하위 명령(tap, drag, zoom, hover, camera)")
    switch sub {
    case "tap":
        let p = NPoint(try number(1, "x"), try number(2, "y"))
        try input.tap(at: p, hold: hold ?? 0.1)
        print("보고 집기: \(p)")

    case "drag":
        let a = NPoint(try number(1, "x1"), try number(2, "y1"))
        let b = NPoint(try number(3, "x2"), try number(4, "y2"))
        input.dragStyle = takeFlag("--scroll") ? .scroll : .follow
        try input.drag(from: a, to: b, duration: duration ?? 0.5)
        print("집어서 끌기(\(input.dragStyle.label)): \(a) → \(b)")

    case "zoom":
        let p = NPoint(try number(1, "x"), try number(2, "y"))
        let scale = try number(3, "배율")
        let rotation = optionalNumber(4) ?? 0
        try input.zoom(at: p, scale: scale, rotation: rotation, duration: duration ?? 0.6)
        print(String(format: "양손 핀치: %.2f배, %.0f°", scale, rotation))

    case "hover":
        let p = NPoint(try number(1, "x"), try number(2, "y"))
        try input.hover(at: p)
        print("시선: \(p)")

    case "camera":
        let action = args.count > 1 ? args[1] : "show"
        switch action {
        case "show":
            print(input.cameraState.summary)
            return
        case "reset":
            try input.resetCamera()
        case "set":
            try input.setCamera(VisionCamera(x: try number(2, "x"), y: try number(3, "y"), z: try number(4, "z"),
                                             yaw: optionalNumber(5) ?? 0, pitch: optionalNumber(6) ?? 0))
        case "move":
            try input.moveCamera(right: try number(2, "오른쪽"), up: optionalNumber(3) ?? 0, forward: optionalNumber(4) ?? 0)
        case "turn":
            try input.rotateCamera(yaw: try number(2, "좌우 각도"), pitch: optionalNumber(3) ?? 0)
        case "orbit":
            try input.orbitCamera(yaw: try number(2, "좌우 각도"), pitch: optionalNumber(3) ?? 0, distance: distance ?? 1.5)
        default:
            throw CLIError(description: "알 수 없는 camera 동작: \(action)\n\n\(visionUsage)")
        }
        print("시점: " + input.cameraState.summary)

    default:
        throw CLIError(description: "알 수 없는 vision 명령: \(sub)\n\n\(visionUsage)")
    }

    if dump, let data = controller.session.lastVisionMessage {
        print("마지막 Vision 메시지 \(data.count)바이트")
        let bytes = [UInt8](data)
        stride(from: 0, to: bytes.count, by: 16).forEach { off in
            let line = bytes[off..<min(off + 16, bytes.count)].map { String(format: "%02x", $0) }.joined(separator: " ")
            print(String(format: "  %04x  %@", off, line))
        }
    }
}
