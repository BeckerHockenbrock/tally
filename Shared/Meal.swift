import Foundation

enum Meal: String, CaseIterable, Identifiable, Codable, Sendable {
    case breakfast, lunch, dinner, snacks
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var icon: String {
        switch self {
        case .breakfast: "sunrise"
        case .lunch: "sun.max"
        case .dinner: "moon.stars"
        case .snacks: "carrot"
        }
    }

    /// A sensible default for "what am I logging right now".
    static func current(at date: Date = .now, calendar: Calendar = .current) -> Meal {
        switch calendar.component(.hour, from: date) {
        case 4..<11: .breakfast
        case 11..<16: .lunch
        case 16..<22: .dinner
        default: .snacks
        }
    }

    /// The hours `current` switches meals at.
    static let startHours = [4, 11, 16, 22]

    /// The next time after `date` that `current` changes, for widget timelines.
    static func nextChange(after date: Date, calendar: Calendar = .current) -> Date {
        let day = calendar.startOfDay(for: date)
        let candidates = (0...1).flatMap { offset in
            startHours.compactMap { hour in
                calendar.date(byAdding: .day, value: offset, to: day)
                    .flatMap { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: $0) }
            }
        }
        return candidates.first { $0 > date } ?? date.addingTimeInterval(3600)
    }
}
