import Foundation

/// Account percentages are snapshots, not a per-request charge. Compare only readings
/// from the task's main thread and the same reset period. Never add child snapshots.
struct TaskLimitReadings: Equatable, Sendable {
    struct Window: Equatable, Sendable {
        let reset: Int
        let first: Double
        var last: Double?
        var restarted = false
        var change: Double? { last.map { $0 - first } }
    }
    private(set) var windows: [Int: Window] = [:]
    mutating func observe(_ limits: [String: Any]) {
        guard limits["limit_id"] == nil || limits["limit_id"] as? String == "codex" else { return }
        for key in ["primary", "secondary"] {
            guard let row = limits[key] as? [String: Any],
                  let minutes = row["window_minutes"] as? Int, minutes == 300 || minutes == 10_080,
                  let reset = row["resets_at"] as? Int, reset > 1,
                  let value = row["used_percent"] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                  (0...100).contains(value.doubleValue) else { continue }
            let used = value.doubleValue
            // The server rounds reset timestamps to seconds. Adjacent readings can
            // alternate by one second. Compare to the original anchor to avoid drift.
            if var current = windows[minutes], abs(current.reset - reset) <= 1, used >= (current.last ?? current.first) {
                current.last = used
                windows[minutes] = current
            } else {
                windows[minutes] = Window(reset: reset, first: used, restarted: windows[minutes] != nil)
            }
        }
    }
}
