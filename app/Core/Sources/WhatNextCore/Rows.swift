import Foundation

/// Something the sidebar can open.
public enum Destination: Hashable, Codable, Sendable {
    case list(ListKind), project(String), area(String), tag(String)
}

/// One line of a list as shown on screen. Headers are rows too, so dragging past one changes what a to-do belongs to.
public enum Row: Identifiable, Hashable, Sendable {
    /// A to-do, or a project shown as an entry
    case item(Item)
    /// A heading inside a project
    case heading(Item)
    /// The project or area that the following rows belong to
    case group(Item)
    case evening
    case day(Day)
    case month(Day)
    case logged(Day)

    public var id: String {
        switch self {
        case .item(let i): return i.id
        case .heading(let i): return i.id
        case .group(let i): return "group-\(i.id)"
        case .evening: return "evening"
        case .day(let d): return "day-\(d)"
        case .month(let d): return "month-\(d)"
        case .logged(let d): return "logged-\(d)"
        }
    }

    public var item: Item? { if case .item(let i) = self { return i } else { return nil } }
}

extension Snapshot {
    /// - Parameter logged: completed or trashed items from the Library, for the lists that show them.
    public func rows(for destination: Destination, tag: String? = nil, logged: [Item] = []) -> [Row] {
        func matching(_ items: [Item]) -> [Item] {
            guard let tag else { return items }
            return items.filter { effectiveTags(of: $0).contains(tag) }
        }
        func rows(_ items: [Item]) -> [Row] { matching(items).map(Row.item) }

        switch destination {
        case .list(.inbox): return rows(list(.inbox))
        case .list(.today):
            let later = rows(evening)
            return rows(todayMain) + (later.isEmpty ? [] : [.evening] + later)
        case .list(.upcoming): return upcomingRows(matching(list(.upcoming)))
        case .list(.anytime): return grouped(matching(list(.anytime)), projectsAsGroups: true)
        case .list(.someday): return grouped(matching(list(.someday)), projectsAsGroups: false)
        case .list(.logbook): return loggedRows(matching(logged))
        case .list(.trash): return rows(logged)
        case .project(let id):
            let todos = matching(todos(in: id))
            let headings = headings(in: id)
            let known = Set(headings.map(\.id))
            return todos.filter { $0.heading == nil || !known.contains($0.heading!) }.map(Row.item)
                + headings.flatMap { h in [.heading(h)] + todos.filter { $0.heading == h.id }.map(Row.item) }
        case .area(let id): return rows(projects(in: id)) + rows(looseTodos(in: id))
        case .tag(let id):
            return grouped(items.values.filter { $0.isTask && effectiveTags(of: $0).contains(id) }
                .sorted { ($0.position, $0.id) < ($1.position, $1.id) }, projectsAsGroups: false)
        }
    }

    /// The next seven days one by one, then by month.
    private func upcomingRows(_ items: [Item]) -> [Row] {
        var rows: [Row] = []
        for offset in 1...7 {
            let day = today + offset
            rows.append(.day(day))
            rows += items.filter { upcomingDate($0) == day }.map(Row.item)
        }
        var month: Day?
        for item in items {
            guard let date = upcomingDate(item), date > today + 7 else { continue }
            let first = date.adding(months: 0, day: 1)
            if first != month { rows.append(.month(first)) }
            month = first
            rows.append(.item(item))
        }
        return rows
    }

    private func loggedRows(_ items: [Item]) -> [Row] {
        var rows: [Row] = []
        var last: Day?
        for item in items {
            let done = Day(Date(timeIntervalSince1970: Double(item.completed ?? 0) / 1000))
            // Today and yesterday stand alone; everything older is by month.
            let group = done >= today + -1 ? done : done.adding(months: 0, day: 1)
            if group != last { rows.append(.logged(group)) }
            last = group
            rows.append(.item(item))
        }
        return rows
    }

    /// Items without a place first, then projects without an area, then each area with its projects.
    private func grouped(_ items: [Item], projectsAsGroups: Bool) -> [Row] {
        let todos = items.filter { $0.kind == .todo }
        let projects = items.filter { $0.kind == .project }
        func section(_ project: Item) -> [Row] {
            let inside = todos.filter { $0.project == project.id }.map(Row.item)
            let listed = projects.contains { $0.id == project.id }
            if projectsAsGroups { return inside.isEmpty && !listed ? [] : [.group(project)] + inside }
            return (listed ? [.item(project)] : []) + (inside.isEmpty ? [] : [.group(project)] + inside)
        }
        let known = Set(areas.map(\.id))
        var rows = todos.filter { $0.project == nil && ($0.area == nil || !known.contains($0.area!)) }.map(Row.item)
        for project in self.projects(in: nil) { rows += section(project) }
        for area in areas {
            let inside = todos.filter { $0.project == nil && $0.area == area.id }.map(Row.item)
                + self.projects(in: area.id).flatMap(section)
            if !inside.isEmpty { rows += [.group(area)] + inside }
        }
        return rows
    }

    /// The sidebar: projects without an area, then each area followed by its projects.
    public var sidebar: [Item] { projects(in: nil) + areas.flatMap { [$0] + projects(in: $0.id) } }

    // MARK: Dragging

    /// Which items change when rows are dragged to `target`, an index in the same sense as SwiftUI's `onMove`.
    public func move(_ rows: [Row], from source: IndexSet, to target: Int, in destination: Destination) -> [Item] {
        let above = rows[..<target].enumerated().filter { !source.contains($0.offset) }.map(\.element)
        let below = rows[target...].enumerated().filter { !source.contains($0.offset + target) }.map(\.element)

        if source.count == 1, case .heading(let heading)? = source.first.map({ rows[$0] }) {
            let all = rows.compactMap { row -> Item? in if case .heading(let h) = row { return h } else { return nil } }
            let next = below.lazy.compactMap { row -> Item? in if case .heading(let h) = row { return h } else { return nil } }.first
            return Snapshot.reorder(all, moving: [heading.id], before: next?.id, by: \.position)
        }

        let moving = source.compactMap { rows[$0].item }
        guard let kind = moving.first?.kind, moving.allSatisfy({ $0.kind == kind }) else { return [] }
        let context = above.last { $0.item == nil }
        let isToday = destination == .list(.today)
        let next = below.prefix { $0.item != nil }.lazy.compactMap(\.item).first { $0.kind == kind || isToday }
        let section = (above.reversed().prefix { $0.item != nil }.reversed() + below.prefix { $0.item != nil })
            .compactMap(\.item).filter { $0.kind == kind || isToday }

        var changed: [Item] = []
        for var item in moving {
            switch (destination, context) {
            case (.list(.today), .evening?): item.schedule(.evening(today))
            case (.list(.today), _): if isEvening(item) { item.evening = false }
            case (.list(.upcoming), .day(let day)?):
                let reminder = item.reminder
                item.schedule(.on(day))
                item.reminder = reminder
            case (.list(.upcoming), _): return []
            case (.project(let id), .heading(let heading)?): item.move(project: id, heading: heading.id)
            case (.project(let id), _): item.move(project: id)
            case (.list(.anytime), .group(let group)?), (.list(.someday), .group(let group)?):
                if group.kind == .area { item.move(area: group.id) } else if item.kind == .todo { item.move(project: group.id) }
            case (.list(.anytime), nil), (.list(.someday), nil): item.move()
            case (.list(.logbook), _), (.list(.trash), _), (.tag, _): return []
            default: break
            }
            changed.append(item)
        }
        return Snapshot.reorder(section + changed, moving: Set(changed.map(\.id)), before: next?.id, by: isToday ? \.todayPosition : \.position)
    }

    /// Dragging in the sidebar. A project dropped below an area joins it. Areas move with their projects.
    public func moveInSidebar(from source: IndexSet, to target: Int) -> [Item] {
        let rows = sidebar
        guard source.count == 1, let index = source.first else { return [] }
        var item = rows[index]
        let above = rows[..<target].filter { $0.id != item.id }
        let below = rows[target...].filter { $0.id != item.id }
        if item.kind == .area {
            return Snapshot.reorder(areas, moving: [item.id], before: below.first { $0.kind == .area }?.id, by: \.position)
        }
        item.area = above.last { $0.kind == .area }?.id
        let next = below.prefix { $0.kind == .project }.first
        return Snapshot.reorder(projects(in: item.area).filter { $0.id != item.id } + [item], moving: [item.id], before: next?.id, by: \.position)
    }

    /// The nearest place to `target`, an index in the same sense as in `move`, where a new to-do can go.
    /// - Returns: nil for lists that do not take new to-dos
    public func landing(at target: Int, of rows: [Row], in destination: Destination) -> Int? {
        switch destination {
        case .list(.logbook), .list(.trash): return nil
        case .tag: return 0
        // An area lists its projects first, and Upcoming begins with the name of a day.
        case .area: return max(target, rows.prefix { $0.item?.kind == .project }.count)
        case .list(.upcoming): return min(max(target, 1), rows.count)
        default: return target
        }
    }

    /// A new to-do dropped between two rows. It belongs to what it is dropped in, as after a drag.
    /// - Returns: the to-do, and others whose position changes to make room for it
    public func newTodo(in destination: Destination, at target: Int, of rows: [Row]) -> (item: Item, moved: [Item]) {
        var item = newTodo(in: destination)
        let changed = move(rows + [.item(item)], from: [rows.count], to: target, in: destination)
        if let placed = changed.first(where: { $0.id == item.id }) { return (placed, changed.filter { $0.id != item.id }) }
        if destination == .list(.upcoming) {
            // A month does not say which day, so the to-do shares the one above it.
            switch rows[..<target].last {
            case .item(let above)?:
                if let day = upcomingDate(above) { item.schedule(.on(day)) }
                item.position = position(after: above, in: siblings(of: above))
            case .month(let first)?: item.schedule(.on(max(first, today + 8)))
            default: break
            }
        }
        return (item, [])
    }

    /// Where a new to-do starts out when it is created while looking at a list: at the top.
    public func newTodo(in destination: Destination) -> Item {
        var item = Item(.todo)
        item.created = Snapshot.milliseconds()
        item.position = topPosition
        item.todayPosition = topTodayPosition
        switch destination {
        case .list(.today): item.schedule(.on(today))
        case .list(.upcoming): item.schedule(.on(today + 1))
        case .list(.anytime): item.schedule(.anytime)
        case .list(.someday): item.schedule(.someday)
        case .project(let id): item.move(project: id)
        case .area(let id): item.move(area: id)
        case .tag(let id): item.tags = [id]
        case .list(.inbox), .list(.logbook), .list(.trash): break
        }
        return item
    }
}
