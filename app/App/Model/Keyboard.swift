import SwiftUI
import WhatNextCore

/// What the keys do in a list. The same as in Things.
extension AppModel {
    /// The list on screen, without a project's logged items
    private var rows: [Row] {
        guard let destination else { return [] }
        let stored: [Item] = switch destination {
        case .list(.logbook): (try? library.logbook()) ?? []
        case .list(.trash): (try? library.trash()) ?? []
        default: []
        }
        return snapshot.rows(for: destination, tag: tagFilter, logged: stored)
    }

    /// Everything that can be selected, in the order on screen
    private var rowIDs: [String] {
        var items = rows.compactMap(\.item)
        if showsLogged, case .project(let id)? = destination { items += (try? library.logged(in: id)) ?? [] }
        return items.map(\.id)
    }

    /// Whether the plain keys belong to the list, and not to a text or a panel
    var keysAreForList: Bool { destination != nil && !isTyping && panel == nil }

    // MARK: Selecting

    func step(_ offset: Int, extend: Bool = false) {
        closeEditor()
        selection = cursor.step(offset, extend: extend, from: selection, in: rowIDs)
    }

    func jump(toEnd: Bool, extend: Bool = false) {
        closeEditor()
        selection = cursor.jump(toEnd: toEnd, extend: extend, from: selection, in: rowIDs)
    }

    func selectAll() {
        closeEditor()
        selection = cursor.all(rowIDs)
    }

    /// Close the open to-do and leave it selected, so that the keys go on from there.
    func closeEditor() {
        guard let open = expanded else { return }
        withAnimation { collapse() }
        if item(open) != nil { selection = [open] }
    }

    func escape() {
        if expanded != nil { closeEditor() } else { stopSelecting() }
    }

    func startSelecting() {
        collapse()
        isSelecting = true
    }

    func stopSelecting() {
        selection = []
        isSelecting = false
    }

    /// A swipe, and a tap while selecting. The arrow keys and ⇧ go on from this row.
    func toggleSelection(_ id: String) {
        #if os(iOS)
        if !isSelecting { startSelecting() }
        #endif
        selection = cursor.toggle(id, in: selection)
    }

    #if os(iOS)
    /// A tap or click on a row with ⌘, ⇧ or ⌥ held, which selects instead of opening. On the Mac the list does this itself.
    func click(_ id: String, holding keys: EventModifiers) {
        if keys.contains(.shift) {
            if !isSelecting { startSelecting() }
            selection = cursor.extend(to: id, from: selection, in: rowIDs)
        } else if keys.contains(.command) {
            toggleSelection(id)
        } else {
            selection = [id]
        }
    }
    #else
    /// The list on the Mac changed the selection after a click.
    func clicked(_ new: Set<String>) {
        cursor.follow(new, from: selection, in: rowIDs)
        selection = new
    }
    #endif

    // MARK: Acting

    func openSelection() {
        guard selection.count == 1, let item = selection.first.flatMap(item) else { return }
        if item.kind == .project, item.isOpen, !item.trashed { show(.project(item.id)) } else { withAnimation { expand(item.id) } }
    }

    /// Move to the Trash and select what comes next, so the key can be pressed again.
    func deleteSelection() {
        guard destination != .list(.trash), !selection.isEmpty else { return }
        let ids = rowIDs
        let chosen = ids.indices.filter { selection.contains(ids[$0]) }
        let next = chosen.last.flatMap { ids[($0 + 1)...].first } ?? chosen.first.flatMap { ids[..<$0].last }
        withAnimation { trash(Array(selection)) }
        selection = next.map { [$0] } ?? []
    }

    var canMove: Bool {
        switch destination {
        case nil, .list(.logbook), .list(.trash), .tag: false
        default: tagFilter == nil
        }
    }

    /// The checklist item that is being written, unless a panel is open over it
    var movableLine: String? { panel == nil && expanded != nil && snapshot[line]?.todo == expanded ? line : nil }

    func move(_ step: MoveStep) {
        if let line = movableLine {
            withAnimation { _ = save(snapshot.moveLine(line, step), undo: "Move") }
            return
        }
        guard canMove, let destination else { return }
        let changed = snapshot.move(rows, ids: Set(targets), step, in: destination)
        withAnimation { _ = save(changed, undo: "Move") }
    }

    // MARK: In a checklist

    /// The item that ↑ or ↓ goes to: only from the first or last line of this one, as the caret moves within its text before that
    func lineBeside(down: Bool) -> String? {
        guard let line = movableLine, let todo = expanded, let caret = Caret.current, !caret.isComposing else { return nil }
        let lines = snapshot.checklist(of: todo)
        // The keyboard can be a moment behind, or in the notes already.
        guard let now = lines.firstIndex(where: { $0.id == line }), caret.content == lines[now].title else { return nil }
        let next = now + (down ? 1 : -1)
        return lines.indices.contains(next) && caret.leaves(down: down) ? lines[next].id : nil
    }

    /// - Returns: whether it went to another item. Otherwise the key is for the text.
    @discardableResult
    func stepLine(down: Bool) -> Bool {
        guard let next = lineBeside(down: down), let old = Caret.current else { return false }
        let caret = old.place(down: down).midX
        let x = if let column, column.line == line, abs(column.caret - caret) < 1 { column.x } else { caret }
        line = next
        Task {
            // The editor passes the keyboard on with its next update. On the Mac that selects the whole text.
            for _ in 0..<50 {
                try? await Task.sleep(for: .milliseconds(5))
                guard line == next, let new = Caret.current, new.text !== old.text || new.owner !== old.owner else { continue }
                new.put(x: x, onLastLine: !down)
                column = (next, x, new.place(down: down).midX)
                return
            }
        }
        return true
    }

    func scheduleEvening() { schedule(targets, .evening(snapshot.today)) }

    // MARK: Going places

    /// Up or down in the sidebar
    func stepInSidebar(_ offset: Int) {
        let places = ListKind.allCases.map(Destination.list) + snapshot.sidebar.map { $0.kind == .area ? .area($0.id) : .project($0.id) }
        guard let now = destination.flatMap(places.firstIndex) else { return show(places[0]) }
        show(places[min(max(now + offset, 0), places.count - 1)])
    }

    /// From Today or a search to the project or area the to-do is in
    func showInParent() {
        guard let id = targets.first, let item = item(id) else { return }
        if item.project == nil, let area = item.area, snapshot[area] != nil, item.isOpen, !item.trashed {
            show(.area(area))
            selection = [id]
        } else {
            reveal(id)
        }
    }
}

#if os(macOS)
/// Keys that the menu gets first, and passes on while they are for a text.
@MainActor
enum Typing {
    /// The window with the lists
    static weak var window: NSWindow?

    /// ⌘Z for a text in another window, such as Quick Entry or a panel. What is written with the lists is part of the app's history.
    static func steps(_ command: Selector) -> Bool {
        guard let front = NSApp.keyWindow, front !== window, front.firstResponder is NSTextView else { return false }
        NSApp.sendAction(command, to: nil, from: nil)
        return true
    }

    /// ⌘ and an arrow move the caret.
    static func passes(_ command: Selector) -> Bool {
        guard let text = NSApp.keyWindow?.firstResponder as? NSTextView else { return false }
        text.doCommand(by: command)
        return true
    }
}
#endif
