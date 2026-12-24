#if canImport(AegisPlugins)
import AegisPlugins
import Darwin
import Foundation

/// The spike's measurements of the plugins in the app, run when the app is
/// launched with `--plugin-selftest` (and never otherwise): time to the
/// first frame, memory with the plugins idle, then a vitals view, a fuel
/// search and a health upload the size of a background delivery, each
/// timed, with memory after. Each line is printed with the prefix
/// "PLUGIN-SELFTEST" for `devicectl ... --console`. The stores are made
/// in a temporary folder of their own, removed before and after: nothing of
/// the owner's is read, and no sync goes through the plugins.
enum PluginSelfTest {
    static let flag = "--plugin-selftest"

    static func runIfAsked() async {
        guard ProcessInfo.processInfo.arguments.contains(flag) else { return }
        say("first frame \(String(format: "%.0f", sinceLaunch() * 1000)) ms after the process started")
        say("idle footprint \(footprintMB()) MB (plugins not opened)")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("plugin-selftest", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        let host = LocalPluginHost.shared
        let clock = ContinuousClock()
        do {
            let opened = try await clock.measure {
                try await host.open(dataRoot: root, foodsDB: LocalPlugins.foodsDB)
            }
            say("open \(ms(opened)), footprint \(footprintMB()) MB, foods.db \(LocalPlugins.foodsDB == nil ? "not bundled" : "bundled")")
            var answer = Data()
            let drew = try await clock.measure {
                let req = try JSONSerialization.data(withJSONObject: [
                    "protocol": 1, "supports": ["surface.sheet.v1", "surface.rich.v1", "surface.bars.v1"]])
                answer = try await host.view("vitals", "body", request: req)
            }
            say("vitals body view \(ms(drew)): \(ok(answer)), footprint \(footprintMB()) MB")
            let searched = try await clock.measure {
                let args = try JSONSerialization.data(withJSONObject: ["op": "search", "q": "banana", "limit": 10])
                answer = try await host.call("fuel", "query", context: ["origin": "device", "principal": "owner"], args: args)
            }
            let hits = ((try? JSONSerialization.jsonObject(with: answer)) as? [String: Any])
                .flatMap { $0["data"] as? [String: Any] }.flatMap { $0["hits"] as? [Any] }?.count ?? 0
            say("fuel search \(ms(searched)): \(ok(answer)), \(hits) hits, footprint \(footprintMB()) MB")
            let batch = try uploadBatch(days: 30)
            let uploaded = try await clock.measure {
                answer = try await host.call("vitals", "ingest", context: ["origin": "device", "principal": "owner", "client": "selftest"], args: batch)
            }
            say("vitals upload of \(batch.count / 1024) KB \(ms(uploaded)): \(ok(answer)), footprint \(footprintMB()) MB, peak \(peakMB()) MB")
            let after = try await clock.measure {
                let req = try JSONSerialization.data(withJSONObject: ["protocol": 1, "supports": ["surface.sheet.v1", "surface.rich.v1", "surface.bars.v1"]])
                answer = try await host.view("vitals", "today", request: req)
            }
            say("vitals today view \(ms(after)): \(ok(answer))")
        } catch {
            say("failed: \(error)")
        }
        await host.close()
        try? FileManager.default.removeItem(at: root)
        say("done")
    }

    /// One batch as the phone sends it: hourly steps, energy and heart rate
    /// for `days` days, invented.
    private static func uploadBatch(days: Int) throws -> Data {
        var hourly: [[String: Any]] = []
        let now = Date()
        let start = Calendar.current.startOfDay(for: now).addingTimeInterval(Double(-days) * 86_400)
        let iso = ISO8601DateFormatter()
        for h in 0..<(days * 24) {
            let at = start.addingTimeInterval(Double(h) * 3600)
            let stamp = iso.string(from: at)
            let wave = Double((h * 37) % 100)
            hourly.append(["type": "steps", "start": stamp, "offset_min": 0, "sum": 200 + wave * 5, "n": 4])
            hourly.append(["type": "active_energy", "start": stamp, "offset_min": 0, "sum": 10 + wave * 0.3, "n": 4])
            hourly.append(["type": "heart_rate", "start": stamp, "offset_min": 0, "min": 55, "avg": 60 + wave * 0.2, "max": 90, "n": 12])
        }
        return try JSONSerialization.data(withJSONObject: [
            "v": 1, "batch_id": "selftest-\(Int(now.timeIntervalSince1970))", "device": "selftest", "hourly": hourly])
    }

    private static func ok(_ answer: Data) -> String {
        guard let o = (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any] else { return "not JSON" }
        if o["ok"] as? Bool == true { return "ok" }
        return "failed (\(o["error"] as? String ?? "?"))"
    }

    private static func say(_ line: String) {
        print("PLUGIN-SELFTEST \(line)")
        fflush(stdout)
        NSLog("PLUGIN-SELFTEST %@", line)
    }

    private static func ms(_ d: Duration) -> String {
        let c = d.components
        return String(format: "%.1f ms", Double(c.seconds) * 1000 + Double(c.attoseconds) / 1e15)
    }

    /// Seconds since this process started.
    private static func sinceLaunch() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return -1 }
        let tv = info.kp_proc.p_starttime
        let started = Double(tv.tv_sec) + Double(tv.tv_usec) / 1e6
        return Date().timeIntervalSince1970 - started
    }

    private static func vmInfo() -> task_vm_info_data_t? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? info : nil
    }

    private static func footprintMB() -> String {
        String(format: "%.1f", Double(vmInfo()?.phys_footprint ?? 0) / 1_048_576)
    }

    private static func peakMB() -> String {
        String(format: "%.1f", Double(vmInfo()?.ledger_phys_footprint_peak ?? 0) / 1_048_576)
    }
}
#endif
