import SwiftUI
import WhatNextCore
import WidgetKit

/// The state behind every screen. Edits go to the library on disk first, then to the server when there is one.
@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    enum Panel: Identifiable, Hashable {
        case when([String]), deadline([String]), tags([String]), move([String]), repeating(String), quickFind, settings, postIt

        var id: Self { self }
    }

    enum SyncState: Equatable {
        case off, idle(Date?), syncing, failed(String)
    }

    private(set) var snapshot = Snapshot()
    private(set) var completedCounts: [String: Int] = [:]
    /// Goes up with every change, for views that read the Logbook or Trash from disk
    private(set) var revision = 0
    private(set) var connection: Connection?
    private(set) var syncState = SyncState.off

    var destination: Destination? {
        didSet { if destination != oldValue { showsLogged = false } }
    }
    /// Whether the project on screen shows its logged items too
    var showsLogged = false
    var selection: Set<String> = [] {
        didSet { if selection.isEmpty, !oldValue.isEmpty { isSelecting = false } }
    }
    /// Whether a tap chooses to-dos instead of opening them. A swipe starts it, and it ends with the last one chosen. Not used on the Mac.
    var isSelecting = false
    /// Which end of the selection the arrow keys move
    var cursor = ListCursor()
    /// ⌘, ⇧ and ⌥ as they were when the screen was last touched or clicked. Not used on the Mac.
    @ObservationIgnored var heldKeys: EventModifiers = []
    /// Whether a text field has the keyboard, so that keys for the list are left to it
    var isTyping = false
    #if os(iOS)
    /// The text that got the keyboard last
    @ObservationIgnored weak var writing: (any UIView & UITextInput)?
    #endif
    /// Where ⌘← goes back to
    private(set) var history: [Destination] = []
    /// The to-do opened for editing. It is not part of the selection.
    private(set) var expanded: String?
    /// The item of its checklist that has the keyboard. Setting it gives the keyboard to that item.
    var line: String?
    /// Where ↑ and ↓ aim in a checklist, and where that put the caret. Passing a short item does not change the column.
    @ObservationIgnored var column: (line: String, x: CGFloat, caret: CGFloat)?
    /// What menu commands act on
    var targets: [String] { selection.isEmpty ? expanded.map { [$0] } ?? [] : Array(selection) }
    var panel: Panel?
    var tagFilter: String?
    /// A project, area or heading whose title should take the keyboard once it appears
    var renaming: String?
    var message: String?

    let library: Library
    @ObservationIgnored let calendar = CalendarStore()
    #if os(macOS)
    /// Not the window's: the menu bar and Quick Entry also work without a window.
    @ObservationIgnored let undoManager: UndoManager? = UndoManager()
    #else
    @ObservationIgnored weak var undoManager: UndoManager?
    #endif
    /// What the Mac's Edit menu calls the next step back and forward
    private(set) var undoTitles = (undo: "Undo", redo: "Redo")
    @ObservationIgnored private let client: SyncClient
    @ObservationIgnored private let reminders = ReminderScheduler()
    /// A new to-do that has nothing in it yet, and so is not saved
    @ObservationIgnored private var draft: String?
    /// To-dos created in the open editor. One left without a title and notes is discarded.
    @ObservationIgnored private var fresh: Set<String> = []
    @ObservationIgnored private var lastUndoKey: String?
    @ObservationIgnored private var lastTyped = Date.distantPast
    /// Whether the step just undone or redone made a difference
    @ObservationIgnored private var didStep = false
    @ObservationIgnored private var externalVersion = 0
    @ObservationIgnored private var followUp: Task<Void, Never>?
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var needsAnotherSync = false

    private init() {
        do {
            library = try SharedContainer.openLibrary()
        } catch {
            fatalError("The library could not be opened: \(error)")
        }
        client = SyncClient(library: library)
        connection = SharedContainer.connection
        syncState = connection == nil ? .off : .idle(nil)
        reload()
        reminders.onComplete = { [weak self] id in self?.setStatus(.completed, of: [id]) }
        reminders.onOpen = { [weak self] id in
            #if os(macOS)
            MenuBar.shared.showMainWindow()
            #endif
            self?.reveal(id)
        }
    }

    // MARK: Loading

    /// Read everything again from disk, after a sync, a new day, or a change made by a widget.
    func reload() {
        attempt {
            var fresh = Snapshot(try library.live())
            if let draft, let item = snapshot[draft] { fresh.apply([item]) }
            snapshot = fresh
            completedCounts = try library.completedCounts()
            externalVersion = library.externalVersion()
            revision += 1
        }
        if let expanded, snapshot[expanded] == nil { self.expanded = nil }
    }

    func becameActive() {
        if snapshot.today != .today || library.externalVersion() != externalVersion { reload() }
        calendar.refresh()
        reminders.schedule(snapshot)
        sync()
    }

    @discardableResult
    private func attempt(_ work: () throws -> Void) -> Bool {
        do { try work() } catch {
            message = error.localizedDescription
            return false
        }
        return true
    }

    // MARK: Saving

    /// - Parameter key: edits with the same key in a row, such as typing in one field, are undone together
    /// - Returns: false when the library could not be written, which `message` then explains
    @discardableResult
    func save(_ changed: [Item], undo name: String, key: String? = nil, lingering: Set<String> = []) -> Bool {
        guard !changed.isEmpty else { return true }
        return attempt {
            let before = try library.save(changed)
            snapshot.apply(changed, lingering: lingering)
            if key == nil || key != lastUndoKey { registerUndo(before: before, after: changed, name: name) }
            lastUndoKey = key
            changedLocally()
        }
    }

    func update(_ ids: [String], undo name: String, key: String? = nil, _ edit: (inout Item) -> Void) {
        if key != nil {
            // A pause in the typing starts a new step.
            if lastTyped.timeIntervalSinceNow < -1.5 { lastUndoKey = nil }
            lastTyped = .now
        }
        let changed = ids.compactMap { id -> Item? in
            guard let old = item(id) else { return nil }
            var item = old
            edit(&item)
            return item == old ? nil : item
        }
        if let draft, changed.contains(where: { $0.id == draft }) { self.draft = nil }
        save(changed, undo: name, key: key)
    }

    func item(_ id: String) -> Item? { snapshot[id] ?? (try? library.item(id)) }

    /// ⌘Z. There is one history for everything, typing included, so this also works while writing.
    func undo() { step(\.canUndo) { $0.undo() } }
    func redo() { step(\.canRedo) { $0.redo() } }

    private func step(_ isPossible: KeyPath<UndoManager, Bool>, _ go: (UndoManager) -> Void) {
        guard let undoManager else { return }
        didStep = false
        // Passes over steps without an effect, such as a Return that only ended a line.
        withAnimation { while !didStep, undoManager[keyPath: isPossible] { go(undoManager) } }
    }

    private func registerUndo(before: [Item], after: [Item], name: String) {
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                let worked = model.attempt {
                    let (restored, redo) = try model.library.undo(before: before, after: after)
                    model.snapshot.apply(restored)
                    model.lastUndoKey = nil
                    if redo.before != restored { model.didStep = true }
                    model.leave(restored)
                    model.registerUndo(before: redo.before, after: redo.after, name: name)
                    model.changedLocally()
                }
                if !worked { model.didStep = true }
            }
        }
        undoManager?.setActionName(name)
        // Only once this event is over is the step complete.
        Task { undoTitles = (undoManager?.undoMenuItemTitle ?? "Undo", undoManager?.redoMenuItemTitle ?? "Redo") }
    }

    /// Undoing can take away the to-do that is open, or the project or area on screen.
    private func leave(_ changed: [Item]) {
        if let expanded, snapshot[expanded] == nil { collapse() }
        let gone = changed.filter { $0.deleted || $0.trashed }.map(\.id)
        switch destination {
        case .project(let id)?, .area(let id)?, .tag(let id)?: if gone.contains(id) { destination = .list(.today) }
        default: break
        }
    }

    private func changedLocally() {
        revision += 1
        completedCounts = (try? library.completedCounts()) ?? completedCounts
        followUp?.cancel()
        followUp = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            WidgetCenter.shared.reloadAllTimelines()
            reminders.schedule(snapshot)
            sync()
        }
    }

    // MARK: To-dos

    /// - Parameter target: where among `rows` the to-do goes. Otherwise it goes to the top of the list.
    func newTodo(at target: Int? = nil, of rows: [Row] = []) {
        collapse()
        let place = destination ?? .list(.inbox)
        switch place {
        case .list(.logbook), .list(.trash): destination = .list(.inbox)
        default: break
        }
        if destination == nil { destination = .list(.inbox) }
        var item = snapshot.newTodo(in: place)
        if let target, target <= rows.count {
            let (placed, moved) = snapshot.newTodo(in: place, at: target, of: rows)
            item = placed
            save(moved, undo: "New To-Do")
        }
        if let tagFilter, !item.tags.contains(tagFilter) { item.tags.append(tagFilter) }
        draft = item.id
        fresh.insert(item.id)
        snapshot.apply([item])
        stopSelecting()
        expanded = item.id
    }

    /// Add a finished to-do without opening it, from Quick Entry, Siri or a link.
    func add(_ item: Item) {
        save([item], undo: "New To-Do")
    }

    func expand(_ id: String) {
        guard expanded != id else { return }
        collapse()
        guard snapshot[id]?.kind == .todo else { return }
        stopSelecting()
        expanded = id
    }

    func collapse() {
        guard let id = expanded else { return }
        expanded = nil
        line = nil
        lastUndoKey = nil
        defer { fresh.remove(id) }
        if draft == id {
            draft = nil
            snapshot.remove([id])
        } else if fresh.contains(id), var item = snapshot[id], item.title.isEmpty, item.notes.isEmpty, snapshot.checklist(of: id).isEmpty {
            item.deleted = true
            save([item], undo: "New To-Do")
        }
    }

    func setStatus(_ status: Status, of ids: [String]) {
        if let expanded, ids.contains(expanded) { collapse() }
        let changed = ids.compactMap(item).flatMap { snapshot.settingStatus(status, of: $0, lookup: { try? library.item($0) }) }
        // Completed rows stay for a moment, so the tick is visible and a slip is easy to take back.
        let lingering = Set(changed.filter { !$0.isOpen }.map(\.id))
        save(changed, undo: status == .open ? "Reopen" : status == .completed ? "Complete" : "Cancel", lingering: lingering)
        guard !lingering.isEmpty else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            withAnimation {
                snapshot.remove(lingering.filter { snapshot[$0]?.isOpen == false })
                selection.subtract(lingering)
            }
        }
    }

    func toggle(_ item: Item) { setStatus(item.isOpen ? .completed : .open, of: [item.id]) }

    func schedule(_ ids: [String], _ when: Item.When) {
        update(ids, undo: "Change When") { $0.reschedule(when) }
    }

    /// To-dos and projects were let go on a list, project or area in the sidebar.
    func drop(_ ids: [String], on target: Destination) -> Bool {
        guard !ids.isEmpty else { return false }
        withAnimation {
            switch target {
            case .list(.upcoming): panel = .when(ids)
            case .list(.logbook): setStatus(.completed, of: ids)
            case .list(.trash): trash(ids)
            default: _ = save(snapshot.dropping(ids.compactMap(item), on: target), undo: "Move")
            }
        }
        return true
    }

    func trash(_ ids: [String]) {
        if let expanded, ids.contains(expanded) { collapse() }
        let items = ids.compactMap(item)
        save(snapshot.trashing(items), undo: "Move to Trash")
        selection.subtract(ids)
        if case .project(let id)? = destination, ids.contains(id) { destination = .list(.today) }
        if case .area(let id)? = destination, ids.contains(id) { destination = .list(.today) }
    }

    func putBack(_ ids: [String]) { update(ids, undo: "Put Back") { $0.trashed = false } }

    func emptyTrash() {
        attempt {
            let gone = try library.contents(of: library.trash()).map { var item = $0; item.deleted = true; return item }
            save(gone, undo: "Empty Trash")
        }
    }

    func duplicate(_ ids: [String]) { save(ids.compactMap(item).flatMap(snapshot.duplicate), undo: "Duplicate") }

    func addChecklistLine(to todo: String, after line: Item? = nil) -> String {
        if draft == todo, let item = snapshot[todo] {
            draft = nil
            save([item], undo: "New To-Do")
        }
        let lines = snapshot.checklist(of: todo)
        var new = Item(.checklist)
        new.todo = todo
        let index = line.flatMap { l in lines.firstIndex { $0.id == l.id } } ?? lines.count - 1
        let next = index + 1 < lines.count ? lines[index + 1].id : nil
        save(Snapshot.reorder(lines + [new], moving: [new.id], before: next, by: \.position), undo: "Add Checklist Item")
        return new.id
    }

    // MARK: Projects, areas, headings, tags

    func newProject(in area: String? = nil) {
        var project = Item(.project)
        project.area = area
        project.created = Snapshot.milliseconds()
        project.position = snapshot.endPosition(.project)
        project.todayPosition = snapshot.endTodayPosition
        save([project], undo: "New Project")
        destination = .project(project.id)
        renaming = project.id
    }

    func newArea() {
        var area = Item(.area)
        area.position = snapshot.endPosition(.area)
        save([area], undo: "New Area")
        destination = .area(area.id)
        renaming = area.id
    }

    func newHeading(in project: String) {
        var heading = Item(.heading)
        heading.project = project
        heading.position = snapshot.endPosition(.heading)
        save([heading], undo: "New Heading")
        renaming = heading.id
    }

    func newTag(_ title: String, parent: String? = nil) -> String {
        var tag = Item(.tag, title: title)
        tag.parent = parent
        tag.position = snapshot.endPosition(.tag)
        save([tag], undo: "New Tag")
        return tag.id
    }

    // MARK: Navigation

    func show(_ destination: Destination) {
        collapse()
        panel = nil
        stopSelecting()
        tagFilter = nil
        if let old = self.destination, old != destination { history = history.suffix(50) + [old] }
        self.destination = destination
    }

    func goBack() {
        guard let last = history.popLast() else { return }
        let rest = history
        show(last)
        history = rest
    }

    /// Go to the list an item is in and select it.
    func reveal(_ id: String) {
        guard let item = item(id) else { return }
        switch item.kind {
        case .project: show(.project(id))
        case .area: show(.area(id))
        case .tag: show(.tag(id))
        default:
            if item.trashed { show(.list(.trash)) }
            else if !item.isOpen { show(.list(.logbook)) }
            else if let project = item.project { show(.project(project)) }
            else if snapshot.isToday(item) { show(.list(.today)) }
            else if let area = item.area { show(.area(area)) }
            else if item.start == .inbox { show(.list(.inbox)) }
            else if item.start == .someday { show(.list(.someday)) }
            else { show(.list(snapshot.upcomingDate(item) != nil ? .upcoming : .anytime)) }
            selection = [id]
        }
    }

    /// whatnext://add?title=…&notes=…&when=tomorrow, whatnext://show?id=…, whatnext://show?list=today, whatnext://post-it
    func open(_ url: URL) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        switch url.host() {
        case "add":
            guard let title = value("title"), !title.isEmpty else {
                show(.list(value("list").flatMap(ListKind.init) ?? .inbox))
                newTodo()
                return
            }
            var item = snapshot.newTodo(in: .list(.inbox))
            item.title = title
            item.notes = value("notes") ?? ""
            if let day = value("when").flatMap({ DateParser.parse($0, today: snapshot.today) }) { item.schedule(.on(day)) }
            add(item)
        case "show":
            if let id = value("id") { reveal(id) }
            else if let list = value("list").flatMap(ListKind.init) { show(.list(list)) }
        case "post-it":
            collapse()
            panel = .postIt
        default: break
        }
    }

    // MARK: Sync

    func signIn(address: String, password: String) async throws {
        guard let url = Connection.normalize(address) else {
            throw SyncError.server(status: 0, message: "Enter an address like todo.example.com.")
        }
        #if os(macOS)
        let device = Host.current().localizedName ?? "Mac"
        #else
        let device = UIDevice.current.name
        #endif
        let new = try await SyncClient.signIn(url: url, password: password, device: device)
        try SharedContainer.setConnection(new)
        connection = new
        syncState = .idle(nil)
        sync()
    }

    /// The library stays on this device.
    func signOut() async {
        if let connection { await client.signOut(connection) }
        attempt { try SharedContainer.setConnection(nil) }
        connection = nil
        syncState = .off
    }

    func sync() {
        guard connection != nil else { return }
        if syncTask != nil {
            needsAnotherSync = true
            return
        }
        syncTask = Task {
            repeat {
                needsAnotherSync = false
                await syncOnce()
            } while needsAnotherSync
            syncTask = nil
        }
    }

    func syncAndWait() async {
        sync()
        await syncTask?.value
    }

    private func syncOnce() async {
        guard let connection else { return }
        syncState = .syncing
        do {
            let outcome = try await client.sync(connection)
            if !outcome.changed.isEmpty {
                reload()
                WidgetCenter.shared.reloadAllTimelines()
                reminders.schedule(snapshot)
            }
            syncState = outcome.rejected.first.map { .failed("The server refused a change: \($0)") } ?? .idle(Date())
        } catch let error as SyncError {
            syncState = .failed(error.localizedDescription)
        } catch {
            // Being offline is normal. Changes wait in the library and go out later.
            syncState = .failed("Offline. Changes are saved here and will sync later.")
        }
    }

    /// So that a new day, and what agents add, show up without a refresh. On iOS this runs while the app is in front.
    /// The Mac app goes on in the menu bar, where once in five minutes is enough for the server.
    func poll() async {
        #if os(macOS)
        var skipped = 0
        #endif
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            if snapshot.today != .today || library.externalVersion() != externalVersion { reload() }
            #if os(macOS)
            skipped += 1
            guard NSApp.isActive || skipped >= 10 else { continue }
            skipped = 0
            #endif
            sync()
        }
    }
}
