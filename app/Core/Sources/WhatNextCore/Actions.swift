import Foundation

/// Operations that touch more than one item. Each returns the items to save together, so one undo reverses it.
extension Snapshot {
    public static func milliseconds(_ date: Date = Date()) -> Int { Int(date.timeIntervalSince1970 * 1000) }

    /// Complete, cancel or reopen a to-do or project. `lookup` finds items outside the live set.
    public func settingStatus(_ status: Status, of item: Item, now: Date = Date(), lookup: (String) -> Item?) -> [Item] {
        guard item.isTask, item.status != status else { return [] }
        var item = item
        let wasOpen = item.isOpen
        item.status = status
        item.completed = status == .open ? nil : Snapshot.milliseconds(now)
        var changed = [item]
        if item.kind == .project, status != .open {
            for var todo in todos(in: item.id) {
                todo.status = status
                todo.completed = item.completed
                todo.rule = nil // The project is over, so its repeating to-dos stop too.
                changed.append(todo)
            }
        }
        if item.kind == .todo, let rule = item.rule {
            if status == .open {
                if var next = lookup(Item.derivedID(item.id, "next")), next.isOpen {
                    next.deleted = true
                    changed.append(next)
                }
            } else if wasOpen {
                changed += successor(of: item, rule: rule, now: now)
            }
        }
        return changed
    }

    /// The next occurrence of a repeating to-do. Its id is derived, so two devices completing the same
    /// to-do while offline create one successor, not two.
    private func successor(of item: Item, rule: RepeatRule, now: Date) -> [Item] {
        let date = rule.next(after: item.startDate ?? item.deadline ?? today, completed: today)
        var next = item
        next.id = Item.derivedID(item.id, "next")
        next.status = .open
        next.completed = nil
        next.created = Snapshot.milliseconds(now)
        next.start = .anytime
        if let start = item.startDate, let deadline = item.deadline {
            next.startDate = date
            next.deadline = date + (deadline - start)
        } else if item.deadline != nil {
            next.deadline = date
        } else {
            next.startDate = date
        }
        return [next] + checklist(of: item.id).map { line in
            var copy = line
            copy.id = Item.derivedID(next.id, line.id)
            copy.todo = next.id
            copy.done = false
            return copy
        }
    }

    /// Move to the Trash. Contents of a project go with it because lists skip to-dos whose project is gone.
    public func trashing(_ items: [Item]) -> [Item] {
        items.flatMap { item -> [Item] in
            var item = item
            switch item.kind {
            case .todo, .project:
                item.trashed = true
                return [item]
            case .heading:
                // Like Things: removing a heading keeps its to-dos in the project.
                item.deleted = true
                return [item] + self.items.values.filter { $0.heading == item.id }.map { var t = $0; t.heading = nil; return t }
            case .area:
                item.deleted = true
                return [item] + self.items.values.filter { $0.area == item.id }.map { var t = $0; t.area = nil; return t }
            case .tag:
                item.deleted = true
                return [item] + self.items.values.filter { $0.tags.contains(item.id) || $0.parent == item.id }.map {
                    var t = $0
                    t.tags.removeAll { $0 == item.id }
                    if t.parent == item.id { t.parent = item.parent }
                    return t
                }
            case .checklist:
                item.deleted = true
                return [item]
            }
        }
    }

    /// What changes when to-dos and projects are let go on a list, project or area. Those that do not belong there stay as they are.
    /// Not for the lists where that does more than change the item: Upcoming, the Logbook and the Trash.
    public func dropping(_ items: [Item], on target: Destination) -> [Item] {
        items.filter(\.isTask).compactMap { old in
            var item = old
            item.trashed = false // Dragging something out of the Trash puts it back.
            switch target {
            case .list(.inbox) where item.kind == .todo: item.reschedule(.inbox)
            case .list(.today): item.reschedule(.on(today))
            case .list(.anytime): item.reschedule(.anytime)
            case .list(.someday): item.reschedule(.someday)
            case .project(let id) where item.kind == .todo: item.move(project: id)
            case .area(let id): item.move(area: id)
            default: return nil
            }
            return item == old ? nil : item
        }
    }

    public func duplicate(_ item: Item) -> [Item] {
        var copy = item
        copy.id = Item.newID()
        copy.created = Snapshot.milliseconds()
        copy.source = nil
        copy.position = position(after: item, in: siblings(of: item))
        return [copy] + checklist(of: item.id).map { var line = $0; line.id = Item.newID(); line.todo = copy.id; return line }
    }

    // MARK: Order

    public func endPosition(_ kind: Kind) -> Double {
        let task = kind == .todo || kind == .project
        return (items.values.filter { task ? $0.isTask : $0.kind == kind }.map(\.position).max() ?? 0) + 1024
    }

    public var endTodayPosition: Double { (items.values.filter(\.isTask).map(\.todayPosition).max() ?? 0) + 1024 }

    /// Above every other to-do and project, so that a new to-do comes first in whichever list it is in
    public var topPosition: Double { (items.values.filter(\.isTask).map(\.position).min() ?? 2048) - 1024 }

    public var topTodayPosition: Double { (items.values.filter(\.isTask).map(\.todayPosition).min() ?? 2048) - 1024 }

    func siblings(of item: Item) -> [Item] {
        items.values.filter { $0.isTask == item.isTask }.sorted { ($0.position, $0.id) < ($1.position, $1.id) }
    }

    func position(after item: Item, in ordered: [Item]) -> Double {
        guard let index = ordered.firstIndex(where: { $0.id == item.id }), index + 1 < ordered.count else { return item.position + 1024 }
        return (item.position + ordered[index + 1].position) / 2
    }

    /// Reorder one visible list. Only the moved items change, unless the gap between neighbours has run out.
    public static func reorder(_ list: [Item], moving ids: Set<String>, before target: String?,
                               by key: WritableKeyPath<Item, Double>) -> [Item] {
        let moving = list.filter { ids.contains($0.id) }
        var rest = list.filter { !ids.contains($0.id) }
        let index = target.flatMap { t in rest.firstIndex { $0.id == t } } ?? rest.count
        let low = index > 0 ? rest[index - 1][keyPath: key] : nil
        let high = index < rest.count ? rest[index][keyPath: key] : nil
        let step: Double
        let base: Double
        switch (low, high) {
        case let (low?, high?): (base, step) = (low, (high - low) / Double(moving.count + 1))
        case let (low?, nil): (base, step) = (low, 1024)
        case let (nil, high?): (base, step) = (high - 1024 * Double(moving.count + 1), 1024)
        case (nil, nil): (base, step) = (0, 1024)
        }
        if step > 1e-6 {
            return moving.enumerated().map { offset, item in
                var item = item
                item[keyPath: key] = base + step * Double(offset + 1)
                return item
            }
        }
        rest.insert(contentsOf: moving, at: index)
        return rest.enumerated().compactMap { offset, item in
            var item = item
            let value = Double(offset + 1) * 1024
            if item[keyPath: key] == value { return nil }
            item[keyPath: key] = value
            return item
        }
    }
}

extension Item {
    /// Set "when" the way the When menu does.
    public mutating func schedule(_ when: When) {
        evening = false
        switch when {
        case .inbox: (start, startDate, project, area, heading) = (.inbox, nil, nil, nil, nil)
        case .anytime: (start, startDate) = (.anytime, nil)
        case .someday: (start, startDate) = (.someday, nil)
        case .evening(let today): (start, startDate, evening) = (.anytime, today, true)
        case .on(let day): (start, startDate) = (.anytime, day)
        }
        if startDate == nil { reminder = nil }
    }

    /// Set "when" and keep the reminder if there still is a day. The When panel sets or clears it.
    public mutating func reschedule(_ when: When) {
        let reminder = reminder
        schedule(when)
        if startDate != nil { self.reminder = reminder }
    }

    public enum When: Hashable, Sendable {
        case inbox, anytime, someday, evening(Day), on(Day)
    }

    /// Move into a project, heading or area. A to-do leaving the Inbox becomes Anytime.
    public mutating func move(project: String? = nil, heading: String? = nil, area: String? = nil) {
        if kind == .todo { (self.project, self.heading) = (project, heading) }
        self.area = project == nil ? area : nil
        if start == .inbox, project != nil || area != nil { start = .anytime }
    }

    /// The same inputs give the same id on every device and on the server.
    public static func derivedID(_ parts: String...) -> String {
        let hex = SHA256.hash(Array(parts.joined(separator: "|").utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        var id = hex
        for offset in [20, 16, 12, 8] { id.insert("-", at: id.index(id.startIndex, offsetBy: offset)) }
        return id
    }
}
