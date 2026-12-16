import Foundation

/// What a search for an exercise offers: the owner's own, the ones they
/// use most first, and under them the standard movements they have not
/// taken yet.
public enum ExerciseSearch {
    /// How far back a session counts toward an exercise's rank.
    public static let window: TimeInterval = 90 * 24 * 3600

    /// A name folded for comparing: lower case, letters and digits only,
    /// so "Pull-Up", "pull up" and "Pullup" are one. The server folds
    /// names the same way.
    public static func nameKey(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// The words of a name or a query, lower case.
    public static func words(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    // MARK: The owner's exercises

    /// The owner's exercises that match, by name, muscle or equipment
    /// (every word must be found), in the order to offer them: the ones
    /// logged in the most sessions of the last 90 days first, then the
    /// most recently done, then by name. With a query, an exercise whose
    /// name starts with its first word goes before the others. Archived
    /// ones come last.
    public static func owned(
        _ query: String, in snapshot: TrainingSnapshot, archived: Bool = true, now: Date = Date()
    ) -> [Exercise] {
        let asked = query.lowercased().split(separator: " ")
        let first = asked.first.map(String.init)
        let use = use(in: snapshot, now: now)
        func leads(_ exercise: Exercise) -> Bool { first.map { exercise.name.lowercased().hasPrefix($0) } ?? false }
        return snapshot.exercises
            .filter { exercise in
                guard archived || !exercise.archived else { return false }
                let text = ([exercise.name, exercise.equipment.rawValue] + exercise.muscles).joined(separator: " ").lowercased()
                return asked.allSatisfy { text.contains($0) }
            }
            .sorted { a, b in
                if a.archived != b.archived { return b.archived }
                if leads(a) != leads(b) { return leads(a) }
                let (ua, ub) = (use[a.id] ?? Use(), use[b.id] ?? Use())
                if ua.sessions != ub.sessions { return ua.sessions > ub.sessions }
                if ua.last != ub.last { return ua.last > ub.last }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }

    struct Use: Equatable {
        /// Sessions of the last 90 days that logged the exercise.
        var sessions = 0
        /// The last session that logged it, however long ago.
        var last = Date.distantPast
    }

    static func use(in snapshot: TrainingSnapshot, now: Date) -> [String: Use] {
        let started = Dictionary(snapshot.sessions.map { ($0.id, $0.started) }, uniquingKeysWith: { a, _ in a })
        let cutoff = now.addingTimeInterval(-window)
        var seen: Set<String> = []
        var use: [String: Use] = [:]
        for set in snapshot.sets where set.counts {
            guard let at = started[set.sessionID], seen.insert("\(set.exerciseID)/\(set.sessionID)").inserted else { continue }
            var entry = use[set.exerciseID] ?? Use()
            if at >= cutoff { entry.sessions += 1 }
            entry.last = max(entry.last, at)
            use[set.exerciseID] = entry
        }
        return use
    }

    // MARK: Standard movements

    /// The catalog entries to offer under the owner's own. An entry the
    /// owner already has is left out: one with the id of an exercise of
    /// theirs, or with its name once both are folded.
    ///
    /// With a query: every entry whose name, or an alias, has each word
    /// of the query at the start of one of its words, entries found by
    /// name before those found by an alias, each in catalog order. With
    /// none: at most `limit`, one main muscle after another, the muscles
    /// in `covered` (what the session or routine already works) last.
    public static func standard(
        _ query: String, in snapshot: TrainingSnapshot, covered: Set<String> = [], limit: Int = 12
    ) -> [CatalogEntry] {
        guard !snapshot.catalog.isEmpty else { return [] }
        let ids = Set(snapshot.exercises.map(\.id))
        let names = Set(snapshot.exercises.map { nameKey($0.name) })
        let refs = Set(snapshot.exercises.compactMap(\.sourceRef))
        let offered = snapshot.catalog.filter { entry in
            !ids.contains(entry.id) && !names.contains(nameKey(entry.name))
                && !(entry.exercise.sourceRef.map(refs.contains) ?? false)
        }
        let asked = words(query)
        guard !asked.isEmpty else { return suggested(offered, covered: covered, limit: limit) }
        func holds(_ label: String) -> Bool {
            let have = words(label)
            return asked.allSatisfy { word in have.contains { $0.hasPrefix(word) } }
        }
        var byName: [CatalogEntry] = []
        var byAlias: [CatalogEntry] = []
        for entry in offered {
            if holds(entry.name) {
                byName.append(entry)
            } else if entry.aliases.contains(where: holds) {
                byAlias.append(entry)
            }
        }
        return byName + byAlias
    }

    /// The first entry of each main muscle not yet covered, in catalog
    /// order, then the second of each, and so on; the covered muscles
    /// only once the others have run out.
    private static func suggested(_ offered: [CatalogEntry], covered: Set<String>, limit: Int) -> [CatalogEntry] {
        var left = offered
        var out: [CatalogEntry] = []
        var skip = covered
        while out.count < limit, !left.isEmpty {
            var taken = skip
            var rest: [CatalogEntry] = []
            let before = out.count
            for entry in left {
                let muscle = entry.exercise.muscles.first ?? ""
                if out.count < limit, taken.insert(muscle).inserted {
                    out.append(entry)
                } else {
                    rest.append(entry)
                }
            }
            left = rest
            // Nothing left but the covered muscles: offer those too.
            if out.count == before { skip = [] }
        }
        return out
    }

    /// The main muscles of some exercises: what a session or a routine
    /// already works.
    public static func mainMuscles(of exerciseIDs: [String], in snapshot: TrainingSnapshot) -> Set<String> {
        Set(exerciseIDs.compactMap { snapshot.exercise($0)?.muscles.first })
    }

    /// The start weight the server suggests for an exercise, if any.
    public static func start(for exerciseID: String, in snapshot: TrainingSnapshot) -> StartWeight? {
        snapshot.starts.first { $0.catalogID == exerciseID && $0.weight > 0 }
    }
}
