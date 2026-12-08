import Foundation

/// A row in a meal on Today: one food, or a saved meal logged as a whole (shown by its name).
enum DiaryRow: Identifiable {
    case entry(LogEntry)
    case group(LoggedMeal)

    var id: UUID {
        switch self {
        case .entry(let e): e.id
        case .group(let g): g.id
        }
    }

    /// Every entry behind the row.
    var entries: [LogEntry] {
        switch self {
        case .entry(let e): [e]
        case .group(let g): g.entries
        }
    }

    /// `entries` (in time order) as rows: foods of the same logged saved meal become one row, where its first food was.
    static func rows(_ entries: [LogEntry]) -> [DiaryRow] {
        var groups: [UUID: [LogEntry]] = [:]
        for e in entries { if let g = e.groupID { groups[g, default: []].append(e) } }
        var seen = Set<UUID>()
        return entries.compactMap { e in
            guard let g = e.groupID, let members = groups[g] else { return .entry(e) }
            guard seen.insert(g).inserted else { return nil }
            return .group(LoggedMeal(id: g, name: e.groupName ?? "Meal", entries: members))
        }
    }
}

/// A saved meal as logged on a day.
struct LoggedMeal: Identifiable {
    let id: UUID
    let name: String
    let entries: [LogEntry]

    var total: Nutrition { entries.reduce(.zero) { $0 + $1.nutrition } }
}
