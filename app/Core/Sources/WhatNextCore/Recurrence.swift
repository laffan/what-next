import Foundation

/// How a to-do repeats. Mirrors Recurrence.php; both are checked against shared/fixtures/recurrence.json.
public struct RepeatRule: Hashable, Sendable, Codable {
    public enum Unit: String, Codable, Sendable, CaseIterable { case day, week, month, year }
    public enum Mode: String, Codable, Sendable { case schedule, completion }

    public var unit: Unit
    public var every: Int
    /// Fixed dates, or counted from the day it was completed
    public var mode: Mode
    /// For weekly rules: 1 is Monday, 7 is Sunday
    public var weekdays: [Int]
    /// The intended day of the month, so a rule for the 31st recovers after February
    public var day: Int?

    public init(unit: Unit, every: Int = 1, mode: Mode = .schedule, weekdays: [Int] = [], day: Int? = nil) {
        self.unit = unit
        self.every = max(1, every)
        self.mode = mode
        self.weekdays = weekdays
        self.day = day
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            unit: try c.decode(Unit.self, forKey: .unit),
            every: try c.decodeIfPresent(Int.self, forKey: .every) ?? 1,
            mode: try c.decodeIfPresent(Mode.self, forKey: .mode) ?? .schedule,
            weekdays: try c.decodeIfPresent([Int].self, forKey: .weekdays) ?? [],
            day: try c.decodeIfPresent(Int.self, forKey: .day)
        )
    }

    init?(json: JSONValue) {
        guard case .object(let o) = json, let unit = o["unit"]?.string.flatMap(Unit.init) else { return nil }
        var weekdays: [Int] = []
        if case .array(let days)? = o["weekdays"] { weekdays = days.compactMap(\.int).filter { (1...7).contains($0) } }
        self.init(unit: unit, every: o["every"]?.int ?? 1, mode: o["mode"]?.string.flatMap(Mode.init) ?? .schedule,
                  weekdays: weekdays, day: o["day"]?.int)
    }

    var json: JSONValue {
        var o: [String: JSONValue] = ["unit": .string(unit.rawValue), "every": .int(every), "mode": .string(mode.rawValue)]
        if !weekdays.isEmpty { o["weekdays"] = .array(weekdays.map(JSONValue.int)) }
        if let day { o["day"] = .int(day) }
        return .object(o)
    }

    /// - Parameters:
    ///   - anchor: the date this occurrence was for
    ///   - completed: the date it was completed
    public func next(after anchor: Day, completed: Day) -> Day {
        if mode == .completion { return step(every, from: completed, day: nil) }
        if unit == .week, !weekdays.isEmpty {
            let monday = anchor + (1 - anchor.weekday)
            var date = max(anchor + 1, completed)
            while !(weekdays.contains(date.weekday) && ((date - monday) / 7) % every == 0) { date = date + 1 }
            return date
        }
        var n = 1
        if unit == .day || unit == .week {
            n = max(1, max(0, completed - anchor) / (every * (unit == .week ? 7 : 1)))
        }
        while true {
            let date = step(every * n, from: anchor, day: day)
            if date > anchor, date >= completed { return date }
            n += 1
        }
    }

    private func step(_ count: Int, from: Day, day: Int?) -> Day {
        switch unit {
        case .day: return from + count
        case .week: return from + count * 7
        case .month: return from.adding(months: count, day: day)
        case .year: return from.adding(months: count * 12, day: day)
        }
    }

    public var summary: String {
        let name = unit.rawValue
        var text = every == 1 ? "Every \(name)" : "Every \(every) \(name)s"
        if unit == .week, !weekdays.isEmpty {
            let names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
            text += " on " + weekdays.sorted().map { names[$0 - 1] }.joined(separator: ", ")
        }
        return mode == .completion ? text + " after completion" : text
    }
}
