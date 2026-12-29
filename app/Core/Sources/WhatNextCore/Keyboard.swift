import Foundation

/// The selection as the keyboard and the mouse see it: one end stays while the other moves.
public struct ListCursor: Equatable, Sendable {
    /// Where ⇧ extends from
    public private(set) var anchor: String?
    /// The end that moves, and that should stay visible
    public private(set) var lead: String?

    public init() {}

    /// The arrow keys, with shift to extend.
    /// - Parameter ids: everything that can be selected, in the order on screen
    public mutating func step(_ offset: Int, extend: Bool, from selection: Set<String>, in ids: [String]) -> Set<String> {
        guard !ids.isEmpty else { return selection }
        guard let ends = ends(of: selection, in: ids, forward: offset > 0) else { return only(offset > 0 ? ids[0] : ids[ids.count - 1]) }
        let new = min(max(ends.lead + offset, 0), ids.count - 1)
        return extend ? range(ends, to: new, from: selection, in: ids) : only(ids[new])
    }

    /// The first or last item. Extending keeps everything between there and where the selection started.
    public mutating func jump(toEnd: Bool, extend: Bool, from selection: Set<String>, in ids: [String]) -> Set<String> {
        guard !ids.isEmpty else { return selection }
        let new = toEnd ? ids.count - 1 : 0
        guard extend, let ends = ends(of: selection, in: ids, forward: toEnd) else { return only(ids[new]) }
        return range(ends, to: new, from: selection, in: ids)
    }

    /// A ⇧-click: everything from where the selection started to here
    public mutating func extend(to id: String, from selection: Set<String>, in ids: [String]) -> Set<String> {
        guard let new = ids.firstIndex(of: id) else { return selection }
        let first = ids.firstIndex(where: selection.contains) ?? new
        guard let ends = ends(of: selection, in: ids, forward: new > first) else { return only(id) }
        return range(ends, to: new, from: selection, in: ids)
    }

    /// A ⌘-click or a swipe: takes one in or out and leaves the others.
    public mutating func toggle(_ id: String, in selection: Set<String>) -> Set<String> {
        (anchor, lead) = (id, id)
        return selection.symmetricDifference([id])
    }

    public mutating func all(_ ids: [String]) -> Set<String> {
        (anchor, lead) = (ids.first, ids.last)
        return Set(ids)
    }

    /// Catches up with a selection that the system changed after a click, so that the keys go on from what was clicked.
    public mutating func follow(_ new: Set<String>, from old: Set<String>, in ids: [String]) {
        let chosen = ids.indices.filter { new.contains(ids[$0]) }
        let added = chosen.filter { !old.contains(ids[$0]) }
        guard chosen.count > 1, let start = chosen.first(where: { ids[$0] == anchor }) else {
            // Only one, or nothing to tell where it started
            let clicked = chosen.count == 1 || added.count == 1 ? (added.first ?? chosen[0]) : nil
            (anchor, lead) = (clicked.map { ids[$0] }, clicked.map { ids[$0] })
            return
        }
        // Everything around the anchor without a gap
        var (low, high) = (start, start)
        while low > 0, new.contains(ids[low - 1]) { low -= 1 }
        while high < ids.count - 1, new.contains(ids[high + 1]) { high += 1 }
        if let clicked = added.first(where: { !(low...high).contains($0) }) {
            (anchor, lead) = (ids[clicked], ids[clicked])
        } else {
            lead = ids[added.contains { $0 < start } || start == high ? low : high]
        }
    }

    private mutating func only(_ id: String) -> Set<String> {
        (anchor, lead) = (id, id)
        return [id]
    }

    /// Moves one end. What was chosen apart from this range stays.
    private mutating func range(_ ends: (anchor: Int, lead: Int), to new: Int, from selection: Set<String>, in ids: [String]) -> Set<String> {
        (anchor, lead) = (ids[ends.anchor], ids[new])
        let before = ids[min(ends.anchor, ends.lead)...max(ends.anchor, ends.lead)]
        return selection.intersection(ids).subtracting(before).union(ids[min(ends.anchor, new)...max(ends.anchor, new)])
    }

    /// Where the selection starts and ends. A selection made by other means moves on from its edge.
    private func ends(of selection: Set<String>, in ids: [String], forward: Bool) -> (anchor: Int, lead: Int)? {
        if let a = ids.firstIndex(where: { $0 == anchor }), let l = ids.firstIndex(where: { $0 == lead }), ids[min(a, l)...max(a, l)].allSatisfy(selection.contains) { return (a, l) }
        let chosen = ids.indices.filter { selection.contains(ids[$0]) }
        guard let first = chosen.first, let last = chosen.last else { return nil }
        return forward ? (first, last) : (last, first)
    }
}

public enum MoveStep: Sendable { case up, down, top, bottom }

extension Snapshot {
    /// Which items change when a checklist item moves among the others of its to-do. Empty when it cannot go further.
    public func moveLine(_ id: String, _ step: MoveStep) -> [Item] {
        guard let todo = self[id]?.todo else { return [] }
        let lines = checklist(of: todo)
        guard let now = lines.firstIndex(where: { $0.id == id }) else { return [] }
        let target = switch step {
        case .up: now - 1
        case .down: now + 1
        case .top: 0
        case .bottom: lines.count - 1
        }
        guard target != now, lines.indices.contains(target) else { return [] }
        let others = lines.filter { $0.id != id }
        return Snapshot.reorder(lines, moving: [id], before: target < others.count ? others[target].id : nil, by: \.position)
    }

    /// Which items change when the chosen ones move by keyboard. Empty when they cannot go further.
    public func move(_ rows: [Row], ids: Set<String>, _ step: MoveStep, in destination: Destination) -> [Item] {
        let source = IndexSet(rows.indices.filter { rows[$0].item.map { ids.contains($0.id) } ?? false })
        guard let first = source.first, let last = source.last else { return [] }
        // Moving on into the next section says something only where sections are the user's own order.
        // Elsewhere it would quietly change a project or a date.
        let crosses = switch destination {
        case .project, .list(.today): true
        default: false
        }
        let target: Int
        switch step {
        case .up:
            guard first > 0, crosses || rows[first - 1].item != nil else { return [] }
            target = first - 1
        case .down:
            guard last + 1 < rows.count, crosses || rows[last + 1].item != nil else { return [] }
            target = last + 2
        case .top: target = (rows[..<first].lastIndex { $0.item == nil } ?? -1) + 1
        case .bottom: target = rows[last...].firstIndex { $0.item == nil } ?? rows.count
        }
        return move(rows, from: source, to: target, in: destination)
    }
}

/// The text of a field that wraps but holds a single line. Return adds a line break there, where it should end the writing.
public struct OneLine: Equatable, Sendable {
    public let text: String
    /// Whether the line break came from Return. One that was pasted becomes a space.
    public let isReturn: Bool

    public init(_ new: String, was old: String) {
        let joined = new.filter { !$0.isNewline }
        // Return after quick typing can arrive together with the last letters, but then it is still at the end.
        isReturn = joined != new && (joined == old || new.last?.isNewline == true)
        let parts = joined == old ? [old] : new.split(whereSeparator: \.isNewline).map(String.init)
        text = parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}
