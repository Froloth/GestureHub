import Darwin
import Foundation

/// 프로세스 생존 확인.
public enum ProcessLiveness {
    /// 프로세스 시작 시각(1970 기준 초). 없으면 nil.
    public static func startTime(of pid: Int32) -> Double? {
        guard pid > 0 else { return nil }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let tv = info.kp_proc.p_un.__p_starttime
        let value = Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000
        return value > 0 ? value : nil
    }

    public static func isAlive(pid: Int32, start: Double?) -> Bool {
        guard pid > 0 else { return true }
        if kill(pid, 0) != 0 && errno == ESRCH { return false }
        guard let start, let now = startTime(of: pid) else { return true }
        return abs(now - start) < 0.5
    }
}
