import AppKit
import Darwin
import GestureKit
import GestureStageKit

/// `--view-inspector-selftest`로 실행하면 GESTUREHUB_UDID(또는 고른) 부팅 기기에서 3D 뷰 검사 창을
/// 메뉴와 같은 경로(`openViewInspector`)로 열고, 여는 것만으로는 아무 도우미도 시작하지 않는지 확인한다.
///   1. 창이 열리고 단계가 `idle`이며 대기 중인 작업이 없다
///   2. 3초 뒤에도 GestureHub 아래에 캡처 도우미(capture.py를 도는 python, lldb, debugserver)가 0개다
///   3. 앞 앱이 멈추지 않았다(디버거가 붙어 있지 않다)
///   4. 닫으면 창과 모델의 참조가 사라진다
/// 캡처는 하지 않는다. 기기를 조작하지 않는다.
@MainActor
enum ViewInspectorSelfTest {
    static func runIfRequested(model: AppModel) {
        guard ProcessInfo.processInfo.arguments.contains("--view-inspector-selftest") else { return }
        Task { @MainActor in
            let ok = await run(model: model)
            exit(ok ? 0 : 1)
        }
    }

    private static var failures = 0

    private static func check(_ name: String, _ condition: Bool, _ detail: String = "") {
        if !condition { failures += 1 }
        print("VIEW-INSPECTOR-SELFTEST \(condition ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  (\(detail))")")
        fflush(stdout)
    }

    private static func run(model: AppModel) async -> Bool {
        let deadline = Date().addingTimeInterval(30)
        while model.controller == nil, Date() < deadline { try? await Task.sleep(for: .milliseconds(200)) }
        guard let controller = model.controller else {
            check("기기 연결", false, "부팅된 기기 없음")
            return false
        }
        check("기기 연결", model.canOpenViewInspector, "\(controller.udid) family=\(model.family.rawValue)")
        let front = await Task.detached { try? controller.axInspect(maxDepth: 0, maxCount: 1).frontmostPID }.value

        model.openViewInspector()
        guard let inspector = model.viewInspector?.controller else {
            check("창 열기", false, "viewInspector 없음")
            return false
        }
        check("창 열기", inspector.isOpen)
        check("열기만으로 캡처하지 않음", inspector.phase == .idle && inspector.isSettled,
              "phase=\(String(describing: inspector.phase)) settled=\(inspector.isSettled)")
        try? await Task.sleep(for: .seconds(3))
        let children = inspectorHelpers()
        check("도우미·디버거 프로세스 0개", children.isEmpty,
              children.isEmpty ? "lldb/debugserver/python=0, 그 밖의 자식: \(childProcesses().joined(separator: ", "))"
                               : children.joined(separator: ", "))
        check("3초 뒤에도 idle", inspector.phase == .idle && inspector.isSettled)
        if let front {
            let state = processState(front)
            check("앞 앱이 멈추지 않음", state.map { !$0.traced && !$0.stopped } ?? false,
                  "pid=\(front) \(state.map { "traced=\($0.traced) stopped=\($0.stopped)" } ?? "unreadable")")
        } else {
            check("앞 앱 확인", false, "frontmost PID 없음")
        }
        model.closeViewInspector()
        check("닫기", !inspector.isOpen && model.viewInspector == nil)
        try? await Task.sleep(for: .milliseconds(500))
        check("닫은 뒤 도우미·디버거 프로세스 0개", inspectorHelpers().isEmpty)
        print("VIEW-INSPECTOR-SELFTEST \(failures == 0 ? "OK" : "FAILED (\(failures))")")
        return failures == 0
    }

    /// 캡처 도우미가 띄우는 프로세스(capture.py를 도는 python, lldb, debugserver)만 고른다.
    /// GestureHub는 기기 연결에 simctl 같은 자식을 원래 쓰므로, 자식 전체가 아니라 이 이름만 센다.
    private static func inspectorHelpers() -> [String] {
        childProcesses().filter { name in
            let lower = name.lowercased()
            return ["lldb", "debugserver", "python"].contains { lower.hasPrefix($0) }
        }
    }

    /// GestureHub가 띄운 자식 프로세스 이름(직계와 그 아래). 도우미는 새 프로세스 그룹으로 뜨지만 부모는 이 앱이다.
    private static func childProcesses() -> [String] {
        var found: [String] = []
        var queue = [getpid()]
        while let parent = queue.popLast() {
            let needed = proc_listchildpids(parent, nil, 0)
            guard needed > 0 else { continue }
            var pids = [Int32](repeating: 0, count: Int(needed) + 16)
            let n = proc_listchildpids(parent, &pids, Int32(pids.count * MemoryLayout<Int32>.size))
            for pid in pids.prefix(Int(max(0, n))) where pid > 0 {
                var name = [CChar](repeating: 0, count: 256)
                _ = proc_name(pid, &name, 256)
                found.append("\(String(cString: name))[\(pid)]")
                queue.append(pid)
            }
        }
        return found
    }

    private static func processState(_ pid: Int32) -> (traced: Bool, stopped: Bool)? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return ((info.pbi_flags & UInt32(P_TRACED)) != 0, info.pbi_status == 4 /* SSTOP */)
    }
}
