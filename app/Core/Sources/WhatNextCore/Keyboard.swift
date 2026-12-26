import Foundation

/// The selection as the arrow keys see it: one end stays while the other moves.
public struct ListCursor: Equatable, Sendable {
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
        guard extend else { return only(ids[new]) }
        return range(ends.anchor, new, ids)
    }

    /// The first or last item. Extending keeps everything between there and the selection.
    public mutating func jump(toEnd: Bool, extend: Bool, from selection: Set<String>, in ids: [String]) -> Set<String> {
        guard !ids.isEmpty else { return selection }
        let new = toEnd ? ids.count - 1 : 0
        guard extend, let ends = ends(of: selection, in: ids, forward: !toEnd) else { return only(ids[new]) }
        return range(ends.lead, new, ids)
    }

    private mutating func only(_ id: String) -> Set<String> {
        (anchor, lead) = (id, id)
        return [id]
    }

    private mutating func range(_ anchor: Int, _ lead: Int, _ ids: [String]) -> Set<String> {
        (self.anchor, self.lead) = (ids[anchor], ids[lead])
        return Set(ids[min(anchor, lead)...max(anchor, lead)])
    }

    /// Where the selection starts and ends. A selection made by other means moves on from its edge.
    private func ends(of selection: Set<String>, in ids: [String], forward: Bool) -> (anchor: Int, lead: Int)? {
        let chosen = ids.indices.filter { selection.contains(ids[$0]) }
        guard let first = chosen.first, let last = chosen.last else { return nil }
        if let a = ids.firstIndex(where: { $0 == anchor }), let l = ids.firstIndex(where: { $0 == lead }), min(a, l) == first, max(a, l) == last { return (a, l) }
        return forward ? (first, last) : (last, first)
    }
}

public enum MoveStep: Sendable { case up, down, top, bottom }

extension Snapshot {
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
