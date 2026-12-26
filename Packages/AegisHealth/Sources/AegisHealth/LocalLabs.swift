import AegisCore
import AegisFitness
import Foundation

extension LocalSurface {
    /// What saving a lab entry came to.
    public struct LabsSaved: Equatable, Sendable {
        public var saved: Int
        /// The first refusal, in the plugin's words.
        public var problem: String?
    }

    /// The native lab entry, without a gateway: each result of a known test
    /// goes to vitals' `labs_add` as the owner's tap. A result kept under
    /// the name as printed has no test id `labs_add` takes, and goes in
    /// one `ingest` instead, as the phone sends it to a gateway.
    public func addLabs(_ entry: LabEntry, calendar: Calendar = .current) async -> LabsSaved {
        let c = calendar.dateComponents([.year, .month, .day], from: entry.day)
        let day = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        var out = LabsSaved(saved: 0)
        let named = entry.filled.filter { $0.test == nil }
        for line in entry.filled {
            guard let test = line.test else { continue }
            var args: [String: JSONValue] = [
                "marker": .string(test.id), "value": .string(line.value), "unit": .string(line.unit), "day": .string(day),
            ]
            if !line.range.isEmpty { args["range"] = .string(line.range) }
            if !entry.lab.isEmpty { args["lab"] = .string(entry.lab) }
            if await call("vitals", "labs_add", args: args) != nil {
                out.saved += 1
            } else if out.problem == nil {
                out.problem = notice
            }
        }
        if !named.isEmpty {
            var rest = entry
            rest.lines = named
            if let body = try? JSONDecoder().decode([String: JSONValue].self, from: rest.body(calendar: calendar)),
               await call("vitals", "ingest", args: body, origin: "device") != nil {
                out.saved += named.count
            } else if out.problem == nil {
                out.problem = notice
            }
        }
        await changed("vitals", views: ["labs", "marker"])
        return out
    }

    /// Marks a panel as checked against the report (vitals' `labs_confirm`).
    @discardableResult
    public func confirmLabs(panel id: Int) async -> Bool {
        guard await call("vitals", "labs_confirm", args: ["id": .number(Double(id))]) != nil else { return false }
        await changed("vitals", views: ["labs", "marker"])
        return true
    }
}
