import Foundation

public enum ListKind: String, CaseIterable, Codable, Sendable {
    case inbox, today, upcoming, anytime, someday, logbook, trash
}

/// The live library at one moment, and what belongs in each list.
/// Mirrors the rules in Tasks.php; both are checked against shared/fixtures/lists.json.
public struct Snapshot: Sendable {
    public private(set) var items: [String: Item]
    public var today: Day

    public init(_ items: [Item] = [], today: Day = .today) {
        self.items = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        self.today = today
    }

    public subscript(id: String?) -> Item? { id.flatMap { items[$0] } }

    /// Keep the snapshot to open, untrashed items, as the database's live set does.
    /// - Parameter lingering: completed items to keep on screen for now
    public mutating func apply(_ changed: [Item], lingering: Set<String> = []) {
        for item in changed {
            let gone = item.deleted || item.trashed || (!item.isOpen && !lingering.contains(item.id))
            items[item.id] = gone ? nil : item
        }
    }

    public mutating func remove(_ ids: some Sequence<String>) {
        for id in ids { items[id] = nil }
    }

    // MARK: Lists

    public func list(_ list: ListKind) -> [Item] {
        switch list {
        case .inbox: return sorted { isInbox($0) }
        case .today: return todayMain + evening
        case .upcoming:
            return items.values.compactMap { item in upcomingDate(item).map { (item, $0) } }
                .sorted { ($0.1, $0.0.position, $0.0.id) < ($1.1, $1.0.position, $1.0.id) }
                .map(\.0)
        case .anytime: return sorted { isAnytime($0) }
        case .someday: return sorted { isSomeday($0) }
        case .logbook, .trash: return [] // Not part of the live set. Library reads them from disk.
        }
    }

    public var todayMain: [Item] { todaySorted { isToday($0) && !isEvening($0) } }
    public var evening: [Item] { todaySorted { isToday($0) && isEvening($0) } }

    /// The first in Today that is not done. One without a title is still being written.
    public var next: Item? { (todayMain + evening).first { $0.isOpen && !$0.title.isEmpty } }

    /// A to-do is held back while its project is gone, in Someday, or scheduled for later.
    private func isHeld(_ item: Item) -> Bool {
        guard let id = item.project else { return false }
        guard let project = items[id] else { return true }
        return project.start == .someday || (project.startDate.map { $0 > today } ?? false)
    }

    private func isOrphan(_ item: Item) -> Bool { item.project.map { items[$0] == nil } ?? false }

    public func isInbox(_ i: Item) -> Bool { i.kind == .todo && i.start == .inbox && i.project == nil && i.area == nil }

    public func isToday(_ i: Item) -> Bool {
        i.isTask && !isHeld(i) && ((i.startDate.map { $0 <= today } ?? false) || (i.deadline.map { $0 <= today } ?? false))
    }

    public func isEvening(_ i: Item) -> Bool { i.evening && i.startDate == today }

    public func upcomingDate(_ i: Item) -> Day? {
        guard i.isTask, !isOrphan(i), !isToday(i) else { return nil }
        if let start = i.startDate, start > today { return start }
        if let deadline = i.deadline, deadline > today { return deadline }
        return nil
    }

    public func isAnytime(_ i: Item) -> Bool {
        i.isTask && i.start == .anytime && !isHeld(i) && (i.startDate.map { $0 <= today } ?? true)
    }

    public func isSomeday(_ i: Item) -> Bool { i.isTask && i.start == .someday && !isHeld(i) }

    // MARK: Structure

    public var areas: [Item] { sorted { $0.kind == .area } }
    public var tags: [Item] { sorted { $0.kind == .tag } }
    public func projects(in area: String?) -> [Item] { sorted { $0.kind == .project && existing($0.area) == area } }
    public func headings(in project: String) -> [Item] { sorted { $0.kind == .heading && $0.project == project } }
    public func todos(in project: String) -> [Item] { sorted { $0.kind == .todo && $0.project == project } }
    public func looseTodos(in area: String) -> [Item] { sorted { $0.kind == .todo && $0.area == area && $0.project == nil } }
    public func checklist(of todo: String) -> [Item] { sorted { $0.kind == .checklist && $0.todo == todo } }
    public func childTags(of tag: String?) -> [Item] { sorted { $0.kind == .tag && existing($0.parent) == tag } }

    private func existing(_ id: String?) -> String? { id.flatMap { items[$0]?.id } }

    public func areaID(of item: Item) -> String? { item.area ?? self[item.project]?.area }

    /// The item's tags plus those of its project and area, and every enclosing tag.
    public func effectiveTags(of item: Item) -> Set<String> {
        var queue = item.tags + (self[item.project]?.tags ?? []) + (self[areaID(of: item)]?.tags ?? [])
        var all: Set<String> = []
        while let id = queue.popLast() {
            if all.insert(id).inserted, let parent = items[id]?.parent { queue.append(parent) }
        }
        return all
    }

    public func search(_ query: String, limit: Int = 60) -> [Item] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first else { return [] }
        return items.values
            .filter { $0.kind != .checklist && $0.kind != .heading }
            .compactMap { item -> (Int, Item)? in
                let title = item.title.lowercased()
                let text = title + "\n" + item.notes.lowercased()
                guard words.allSatisfy(text.contains) else { return nil }
                let rank = title.hasPrefix(first) ? 0 : title.contains(first) ? 1 : 2
                return (rank * 2 + (item.kind == .todo ? 1 : 0), item)
            }
            .sorted { ($0.0, $0.1.position, $0.1.id) < ($1.0, $1.1.position, $1.1.id) }
            .prefix(limit).map(\.1)
    }

    private func sorted(where include: (Item) -> Bool) -> [Item] {
        items.values.filter(include).sorted { ($0.position, $0.id) < ($1.position, $1.id) }
    }

    private func todaySorted(where include: (Item) -> Bool) -> [Item] {
        items.values.filter(include).sorted { ($0.todayPosition, $0.position, $0.id) < ($1.todayPosition, $1.position, $1.id) }
    }
}
