import AppKit
import GestureKit

/// `--reconnect-selftest`로 실행하면 GESTUREHUB_UDID 기기를 실제로 재부팅해 자동 재연결을 검증한다.
///   1. 재부팅 전 탭이 GestureLab에 들어가는지
///   2. 재부팅하면 끊김을 알아채고 재연결 대기 상태가 되는지
///   3. 끊긴 세션으로 보낸 입력의 오류가 끊김 오류로 분류되는지
///   4. 부팅이 끝나면 저절로 다시 연결되고, 화면과 탭이 다시 동작하는지
/// 기기를 재부팅하므로 GESTUREHUB_UDID로 명시한 시험용 기기에서만 돈다.
@MainActor
enum ReconnectSelfTest {
    static func runIfRequested(model: AppModel) {
        guard ProcessInfo.processInfo.arguments.contains("--reconnect-selftest") else { return }
        Task { @MainActor in
            let ok = await run(model: model)
            exit(ok ? 0 : 1)
        }
    }

    private static var failures = 0

    private static func check(_ name: String, _ condition: Bool, _ detail: String = "") {
        if !condition { failures += 1 }
        print("RECONNECT-SELFTEST \(condition ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  (\(detail))")")
    }

    private static func wait(seconds: Double, until condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return condition()
    }

    private static func tap(_ controller: DeviceController) async throws {
        try await Task.detached { try sendTap(controller) }.value
    }

    nonisolated private static func sendTap(_ controller: DeviceController) throws {
        try controller.send(TouchSample(t: 0, phase: .began, points: [NPoint(0.5, 0.6)]))
        Thread.sleep(forTimeInterval: 0.06)
        try controller.send(TouchSample(t: 0.06, phase: .ended, points: [NPoint(0.5, 0.6)]))
    }

    private static func expectTap(_ name: String, model: AppModel, udid: String) async {
        guard let controller = model.controller, let log = try? GestureLabLog(udid: udid) else {
            check(name, false, "연결 또는 GestureLab 없음")
            return
        }
        await Task.detached { log.relaunchAndWait(udid: udid) }.value
        let offset = log.size
        do { try await tap(controller) } catch {
            check(name, false, error.localizedDescription)
            return
        }
        try? await Task.sleep(for: .milliseconds(800))
        let events = log.events(since: offset)
        let expectation = LabExpectation(kind: "tap", fingers: 1, taps: 1)
        check(name, events.contains(where: expectation.matches),
              events.map(GestureLabLog.describe).joined(separator: " | "))
    }

    static func run(model: AppModel) async -> Bool {
        guard let udid = ProcessInfo.processInfo.environment["GESTUREHUB_UDID"] else {
            print("RECONNECT-SELFTEST GESTUREHUB_UDID로 시험용 기기를 지정해야 합니다(재부팅합니다)")
            return false
        }
        guard await wait(seconds: 10, until: { model.controller?.udid == udid }), let old = model.controller else {
            print("RECONNECT-SELFTEST \(udid)에 연결하지 못했습니다")
            return false
        }

        await expectTap("재부팅 전 탭", model: model, udid: udid)

        // 재부팅(종료 후 부팅). 부팅 완료는 기다리지 않는다. 앱이 스스로 기다려야 한다.
        let started = Date()
        await Task.detached {
            _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "shutdown", udid])
            _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "boot", udid])
        }.value
        check("재부팅하면 끊김을 알아채고 재연결 대기",
              await wait(seconds: 20, until: { model.controller == nil && model.reconnectingName != nil }) || model.controller !== old,
              "controller=\(model.controller == nil ? "nil" : "있음"), reconnecting=\(model.reconnectingName ?? "nil")")

        // 끊긴 세션으로 보낸 입력은 끊김 오류로 분류돼야 한다.
        var staleError: Error?
        do { try await tap(old) } catch { staleError = error }
        check("끊긴 세션 입력 → 끊김 오류로 분류",
              staleError.map(DeviceController.isDisconnect) ?? false,
              staleError.map { "\(($0 as NSError).domain)/\(($0 as NSError).code): \($0.localizedDescription)" } ?? "오류 없음")

        let reconnected = await wait(seconds: 180) {
            model.controller != nil && model.controller !== old && model.reconnectingName == nil
        }
        check("부팅이 끝나면 자동으로 다시 연결", reconnected,
              String(format: "%.1f초", Date().timeIntervalSince(started)))
        check("다시 연결한 뒤 화면 버퍼 읽기", model.controller?.copySurface() != nil)
        await expectTap("다시 연결한 뒤 탭", model: model, udid: udid)

        print("RECONNECT-SELFTEST 결과: \(failures == 0 ? "통과" : "실패 \(failures)건")")
        return failures == 0
    }
}
