import Foundation

/// Understands what people type into the When and Deadline fields: "tom", "fri", "in 3 days", "aug 14", "2027-01-31".
public enum DateParser {
    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    private static let weekdays = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]

    public static func parse(_ input: String, today: Day) -> Day? {
        let text = input.lowercased().trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        if let day = Day(text) { return day }
        if text.count >= 3 {
            if "today".hasPrefix(text) { return today }
            if "tomorrow".hasPrefix(text) { return today + 1 }
        }
        var words = text.split(whereSeparator: { " ,/.".contains($0) }).map(String.init)
        if words.first == "in" { words.removeFirst() }
        if words.first == "next", words.count == 2 {
            switch words[1] {
            case "week": return today + (8 - today.weekday)
            case "month": return today.adding(months: 1, day: 1)
            case "year": return Day(year: today.components.year + 1, month: 1, day: 1)
            default:
                guard let weekday = index(words[1], in: weekdays) else { return nil }
                return today + (7 - today.weekday) + weekday + 1
            }
        }
        if words.count == 1, let weekday = index(words[0], in: weekdays) {
            return today + ((weekday + 1 - today.weekday + 6) % 7 + 1)
        }
        if words.count == 2, let count = Int(words[0]) ?? (words[0] == "a" ? 1 : nil), (0...3650).contains(count) {
            switch words[1] {
            case "d", "day", "days": return today + count
            case "w", "week", "weeks": return today + count * 7
            case "month", "months": return today.adding(months: count)
            case "year", "years": return today.adding(months: count * 12)
            default: break
            }
        }
        guard (2...3).contains(words.count) else { return nil }
        let year = words.count == 3 ? Int(words[2]) : nil
        if words.count == 3, year == nil || year! < 2000 || year! > 9999 { return nil }
        let number = { (word: String) in Int(word.trimmingCharacters(in: .letters)) }
        if let month = index(words[0], in: months), let day = number(words[1]) { return date(month + 1, day, year, today) }
        if let month = index(words[1], in: months), let day = number(words[0]) { return date(month + 1, day, year, today) }
        return nil
    }

    private static func index(_ word: String, in names: [String]) -> Int? {
        word.count >= 3 ? names.firstIndex { $0.hasPrefix(word) } : nil
    }

    private static func date(_ month: Int, _ day: Int, _ year: Int?, _ today: Day) -> Day? {
        let y = year ?? today.components.year
        guard day >= 1 else { return nil }
        // Without a year, the next time that date comes around.
        for candidate in year == nil ? Array(y...(y + 4)) : [y] where day <= Day.length(ofMonth: month, year: candidate) {
            let result = Day(year: candidate, month: month, day: day)
            if year != nil || result >= today { return result }
        }
        return nil
    }
}
