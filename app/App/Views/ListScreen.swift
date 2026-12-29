import SwiftUI
import WhatNextCore

struct ListScreen: View {
    var destination: Destination
    @Environment(AppModel.self) private var model
    @State private var confirmEmpty = false
    @State private var width: CGFloat = 0
    /// The bar repeats the title only once the large one has scrolled away.
    @State private var headerVisible = true
    @State private var frames = RowFrames<String>()
    @State private var swipe = RowSwipe()
    @State private var card = OpenCard()
    #if os(iOS)
    /// Where the plus would drop a new to-do, as an index in the rows
    @State private var gap: Int?
    #else
    /// Whether the arrow keys go to the list
    @FocusState private var hasKeys: Bool
    #endif

    private var place: Item? {
        switch destination {
        case .project(let id), .area(let id), .tag(let id): model.item(id)
        case .list: nil
        }
    }

    private var title: String {
        if case .list(let list) = destination { return list.title }
        return place?.displayTitle ?? ""
    }

    /// Read from disk, so `revision` is what brings these lists up to date.
    private var fromDisk: [Item] {
        _ = model.revision
        switch destination {
        case .list(.logbook): return (try? model.library.logbook()) ?? []
        case .list(.trash): return (try? model.library.trash()) ?? []
        case .project(let id) where model.showsLogged: return (try? model.library.logged(in: id)) ?? []
        default: return []
        }
    }

    var body: some View {
        let stored = fromDisk
        let rows = model.snapshot.rows(for: destination, tag: model.tagFilter, logged: stored)
        // The logged items of a project come after its rows. In the other lists they are the rows.
        let all = if case .project = destination { rows + stored.map(Row.item) } else { rows }
        ScrollViewReader { scroller in
            list {
                ScreenHeader(destination: destination, place: place).plainRow().selectionDisabled()
                    .onAppear { headerVisible = true }.onDisappear { headerVisible = false }
                if destination == .list(.today) {
                    EventList(day: model.snapshot.today).plainRow().selectionDisabled()
                }
                ForEach(rows) { line($0, in: rows) }
                .onMove(perform: canReorder ? { move(rows, $0, $1) } : nil)
                #if os(iOS)
                if let gap, gap >= rows.count { Color.clear.frame(height: 0).modifier(DropGap(isOpen: true)).plainRow() }
                #endif
                if case .project = destination { loggedSection(stored, after: rows) }
                if rows.isEmpty, stored.isEmpty, model.tagFilter != nil {
                    Text("Nothing here has this tag.").foregroundStyle(.secondary).plainRow()
                }
            }
            .listStyle(.plain)
            .textSize(Metrics.row)
            .environment(\.defaultMinListRowHeight, 1)
            .environment(\.listMargin, Metrics.margin(in: width))
            .environment(\.openCard, card)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .watchesTaps(watchesTaps, outside: card) { tapped(at: $0, in: all) }
            .modifier(SwipeableRows(swipe: swipe, row: { swipeable(at: $0, in: all) }))
            #if os(macOS)
            .focused($hasKeys)
            .onAppear { hasKeys = true }
            .onChange(of: model.expanded) { old, new in
                // Closed with a key: the next key is for the list again, once the text field has let go.
                if let old, new == nil, model.selection.contains(old) || model.item(old) == nil {
                    hasKeys = false
                    Task { hasKeys = true }
                }
            }
            .contextMenu(forSelectionType: String.self) { ids in
                TodoMenu(ids: Array(ids))
            } primaryAction: { ids in
                if let id = ids.first, ids.count == 1 { openItem(id) }
            }
            #else
            .safeAreaInset(edge: .bottom, spacing: 0) { lowerEdge(rows, all) }
            .sensoryFeedback(trigger: gap) { _, new in new == nil ? nil : .selection }
            #endif
            .onChange(of: all.map(\.id)) { _, ids in
                // What has left the list is no longer chosen. Without this, the tray and the menus would go on to change it.
                if !model.selection.isSubset(of: ids) { model.selection.formIntersection(ids) }
            }
            .onChange(of: model.expanded) { _, id in
                if let id { withAnimation { scroller.scrollTo(id, anchor: .center) } }
            }
            .onChange(of: model.cursor.lead) { _, id in
                if let id, model.selection.contains(id) { scroller.scrollTo(id) }
            }
            .onChange(of: model.selection) { _, selected in
                if let open = model.expanded, !selected.isEmpty, !selected.contains(open) { model.collapse() }
            }
        }
        .navigationTitle(title)
        .toolbar { toolbar }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.syncAndWait() }
        .background { ListKeys(isOn: model.keysAreForList, chosen: model.selection).accessibilityHidden(true) }
        .background { if model.line != nil { LineKeys().accessibilityHidden(true) } }
        .background {
            // Escape closes the open to-do also while writing in it. In its row, a tap beside its texts would press this as well.
            if model.expanded != nil { Button("") { model.closeEditor() }.keyboardShortcut(.escape, modifiers: []).opacity(0).accessibilityHidden(true) }
        }
        #else
        .modifier(BarTitle(hidden: headerVisible))
        .onKeyPress(.space) {
            // Titles and notes in the list need their spaces.
            guard model.expanded == nil, !(NSApp.keyWindow?.firstResponder is NSTextView) else { return .ignored }
            model.newTodo()
            return .handled
        }
        .onExitCommand { model.escape() }
        .onDeleteCommand { model.deleteSelection() }
        .background {
            ListKeys { down, keys in
                let extend = keys.contains(.shift)
                if keys.contains(.option) { model.jump(toEnd: down, extend: extend) } else { model.step(down ? 1 : -1, extend: extend) }
                hasKeys = true // For Return, Space and Delete, which come next.
            }
            .accessibilityHidden(true)
        }
        #endif
        .confirmationDialog("Delete everything in the Trash for good?", isPresented: $confirmEmpty) {
            Button("Empty Trash", role: .destructive) { model.emptyTrash() }
        }
    }

    private func line(_ row: Row, in rows: [Row]) -> some View {
        RowView(row: row, destination: destination)
            .modifier(SwipeToSelect(id: row.id, swipe: swipe))
            .contentShape(.dragPreview, DragShape())
            .reportsFrame(of: row.id, to: frames)
            #if os(iOS)
            .modifier(TapToClose(isActive: model.expanded != nil && model.expanded != row.id))
            .modifier(DropGap(isOpen: gap != nil && gap == rows.firstIndex { $0.id == row.id }))
            .listRowBackground(Highlight(isOn: model.selection.contains(row.id)))
            #endif
            .plainRow().selectionDisabled(row.item == nil || row.id == model.expanded)
            .draggableRow(row.id == model.expanded ? nil : row.item)
    }

    private var canReorder: Bool {
        switch destination {
        case .list(.logbook), .list(.trash), .tag: false
        default: model.tagFilter == nil
        }
    }

    private func move(_ rows: [Row], _ source: IndexSet, _ target: Int) {
        var source = source
        // One of several chosen ones takes the others along.
        if let dragged = source.first.flatMap({ rows[$0].item?.id }), model.selection.contains(dragged) {
            source.formUnion(IndexSet(rows.indices.filter { rows[$0].item.map { model.selection.contains($0.id) } ?? false }))
        }
        model.save(model.snapshot.move(rows, from: source, to: target, in: destination), undo: "Move")
    }

    /// On iOS the system's own selecting adds a circle in front of every row and a handle after it. `isSelecting` does without both.
    private func list(@ViewBuilder _ content: () -> some View) -> some View {
        #if os(macOS)
        let chosen = Binding(get: { model.selection }, set: { model.clicked($0) })
        return List(selection: chosen, content: content)
        #else
        return List(content: content)
        #endif
    }

    /// The to-do or project at a point, with the space on both sides of it. Not the open one, which has text to select.
    private func swipeable(at point: CGPoint, in rows: [Row]) -> String? {
        let margin = Metrics.margin(in: width)
        let row = rows.first { row in frames[row.id].map { $0.insetBy(dx: -margin, dy: 0).contains(point) } ?? false }
        guard let row, row.item != nil, row.id != model.expanded else { return nil }
        return row.id
    }

    /// While there is something that a tap beside the rows ends
    private var watchesTaps: Bool {
        #if os(iOS)
        if !model.selection.isEmpty, !model.isSelecting { return true }
        #endif
        return model.expanded != nil
    }

    /// A tap that was not in the open to-do closes it. On iOS it also lets go of what was chosen with the keyboard, for which there is no button.
    private func tapped(at point: CGPoint, in rows: [Row]) {
        guard model.expanded != nil else {
            #if os(iOS)
            if !model.isSelecting, swipeable(at: point, in: rows) == nil { model.stopSelecting() }
            #endif
            return
        }
        #if os(macOS)
        // Clicking another to-do selects it, which closes the open one as well.
        if rows.contains(where: { $0.item != nil && frames[$0.id]?.contains(point) == true }) { return }
        #endif
        withAnimation { model.collapse() }
    }

    #if os(macOS)
    private func openItem(_ id: String) {
        guard let item = model.item(id) else { return }
        if item.kind == .project, item.isOpen, !item.trashed { model.show(.project(id)) } else { withAnimation { model.expand(id) } }
    }
    #else
    private func lowerEdge(_ rows: [Row], _ all: [Row]) -> some View {
        ZStack(alignment: .bottom) {
            if model.isSelecting {
                SelectionTray(ids: all.compactMap { $0.item?.id }.filter { model.selection.contains($0) })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if model.expanded == nil { // Out of the way while a to-do is open
                bottomButtons(rows).transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: model.isSelecting)
    }

    private func bottomButtons(_ rows: [Row]) -> some View {
        BottomButtons(plus: PlusButton {
            withAnimation { model.newTodo() }
        } drag: { point in
            let new = point.flatMap { target(at: $0.y, in: rows) }
            if new != gap { withAnimation(.snappy(duration: 0.2)) { gap = new } }
        } drop: {
            guard let target = gap else { return }
            withAnimation {
                gap = nil
                model.newTodo(at: target, of: rows)
            }
        }) {
            Button { model.panel = .quickFind } label: { RoundLabel(title: "Quick Find", symbol: "magnifyingglass") }
        }
    }

    /// Where a new to-do let go at this height belongs: above the first row whose middle is lower
    private func target(at y: CGFloat, in rows: [Row]) -> Int? {
        var target = 0 // Where rows cannot be moved, new to-dos go to the top.
        if canReorder {
            for (index, row) in rows.enumerated() {
                guard let frame = frames[row.id] else { continue } // Scrolled away
                target = index
                if frame.midY > y { break }
                target = index + 1
            }
        }
        return model.snapshot.landing(at: target, of: rows, in: destination)
    }
    #endif

    @ViewBuilder
    private func loggedSection(_ stored: [Item], after rows: [Row]) -> some View {
        if case .project(let id) = destination, let count = model.completedCounts[id] {
            Button(model.showsLogged ? "Hide logged items" : "Show \(count) logged item\(count == 1 ? "" : "s")") { withAnimation { model.showsLogged.toggle() } }
                .buttonStyle(.plain).textSize(Metrics.detail).foregroundStyle(.secondary).padding(.top, 24).padding(.bottom, 8).plainRow()
            ForEach(stored) { line(.item($0), in: rows) }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .principal) {
            Text(title).font(.headline).lineLimit(1).opacity(headerVisible ? 0 : 1).accessibilityHidden(headerVisible)
        }
        SyncToolbarItem(placement: .topBarTrailing)
        ToolbarItemGroup(placement: .topBarTrailing) {
            if model.expanded != nil {
                Button("Done") { withAnimation { model.collapse() } }.accessibilityIdentifier("done")
            } else if model.isSelecting {
                Button("Done") { withAnimation { model.stopSelecting() } }
            } else {
                Menu("More", systemImage: "ellipsis") { screenMenu }
            }
        }
        #else
        // Without the title, the buttons would move to the leading edge.
        if #available(macOS 26, *) { ToolbarSpacer(.flexible) } else { ToolbarItem { Spacer() } }
        SyncToolbarItem(placement: .automatic)
        ToolbarItemGroup {
            // These two act on the chosen to-dos, so they appear with them.
            if !model.targets.isEmpty {
                Button("When", systemImage: "calendar") { model.panel = .when(model.targets) }.help("When (⌘S)")
                Button("Move", systemImage: "arrow.right") { model.panel = .move(model.targets) }.help("Move (⇧⌘M)")
            }
            Button("Quick Find", systemImage: "magnifyingglass") { model.panel = .quickFind }.help("Quick Find (⌘F)")
            Button("New To-Do", systemImage: "plus") { model.newTodo() }.help("New To-Do (⌘N)")
            if hasScreenMenu { Menu("More", systemImage: "ellipsis") { screenMenu }.menuIndicator(.hidden) }
        }
        #endif
    }

    #if os(macOS)
    private var hasScreenMenu: Bool {
        switch destination {
        case .project, .area, .list(.trash): true
        default: false
        }
    }
    #endif

    @ViewBuilder
    private var screenMenu: some View {
        #if os(iOS)
        Button("Select", systemImage: "checkmark.circle") { withAnimation { model.startSelecting() } }
        #endif
        if case .project(let id) = destination {
            Button("New Heading", systemImage: "text.line.first.and.arrowtriangle.forward") { model.newHeading(in: id) }
        }
        if let place, place.kind != .tag { PlaceMenu(item: place) }
        if destination == .list(.trash) {
            Button("Empty Trash…", systemImage: "trash.slash", role: .destructive) { confirmEmpty = true }
        }
    }
}

#if os(iOS)
/// Behind a chosen row
private struct Highlight: View {
    var isOn: Bool
    @Environment(\.listMargin) private var margin
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(isOn ? (scheme == .dark ? 0.38 : 0.28) : 0)).padding(.horizontal, margin - Metrics.bleed)
    }
}
#endif

#if os(macOS)
private struct BarTitle: ViewModifier {
    var hidden: Bool

    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.toolbar(removing: hidden ? .title : nil) } else { content }
    }
}
#endif

/// The large title, with notes and dates for a project.
private struct ScreenHeader: View {
    var destination: Destination
    var place: Item?
    @Environment(AppModel.self) private var model
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                switch destination {
                case .list(let list):
                    Image(systemName: list.symbol).foregroundStyle(list.color).accessibilityHidden(true)
                    Text(list.title)
                case .tag:
                    Image(systemName: "tag").foregroundStyle(.secondary)
                    Text(place?.displayTitle ?? "")
                case .project, .area:
                    if let place {
                        if place.kind == .project { ProgressCircle(project: place) }
                        TextField(place.kind == .project ? "New Project" : "New Area", text: text(place, \.title))
                            .textFieldStyle(.plain).focused($titleFocused).accessibilityIdentifier("place-title")
                            .onSubmit { titleFocused = false }
                    }
                }
                Spacer(minLength: 0)
                TagFilter(destination: destination)
            }
            .textSize(Metrics.title, .bold)
            .accessibilityAddTraits(.isHeader)
            if let place, place.kind == .project {
                NotesField(text: text(place, \.notes))
                FactLine(item: place)
            }
        }
        .padding(.top, 12).padding(.bottom, 20)
        .onAppear {
            guard let place, model.renaming == place.id else { return }
            model.renaming = nil
            // The field takes the keyboard only after the push animation has started.
            Task { try? await Task.sleep(for: .milliseconds(350)); titleFocused = true }
        }
    }

    private func text(_ item: Item, _ path: WritableKeyPath<Item, String>) -> Binding<String> {
        // The current text, not the one last drawn: Return right after a letter would put that one back.
        Binding(get: { (model.item(item.id) ?? item)[keyPath: path] }, set: { new in
            model.update([item.id], undo: "Typing", key: "\(item.id)-\(path == \.title ? "title" : "notes")") { $0[keyPath: path] = new }
        })
    }
}

/// Narrows the list to one of the tags used in it. Quiet until a tag is chosen.
private struct TagFilter: View {
    var destination: Destination
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let used = model.snapshot.rows(for: destination).compactMap(\.item)
            .reduce(into: Set<String>()) { $0.formUnion(model.snapshot.effectiveTags(of: $1)) }
        let tags = model.snapshot.tags.filter { used.contains($0.id) || $0.id == model.tagFilter }
        if !tags.isEmpty, !isTagScreen {
            Menu {
                Picker("Show", selection: $model.tagFilter.animation()) {
                    Text("All").tag(String?.none)
                    ForEach(tags) { Text($0.displayTitle).tag(String?.some($0.id)) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 5) {
                    if let chosen = model.snapshot[model.tagFilter] { Text(chosen.displayTitle) }
                    Image(systemName: model.tagFilter == nil ? "tag" : "tag.fill")
                }
                .textSize(Metrics.notes).foregroundStyle(model.tagFilter == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.accentColor))
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Filter by Tag").help("Filter by tag")
        }
    }

    private var isTagScreen: Bool { if case .tag = destination { true } else { false } }
}

/// A day's calendar events, beside its to-dos.
struct EventList: View {
    var day: Day
    @Environment(AppModel.self) private var model

    var body: some View {
        let events = model.calendar.events(on: day)
        if !events.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(events) { event in
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 1.5).fill(event.color).frame(width: 3, height: 14)
                        if !event.isAllDay {
                            Text(event.start.formatted(date: .omitted, time: .shortened)).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Text(event.title).lineLimit(1)
                    }
                    .textSize(Metrics.events)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.bottom, 10)
        }
    }
}
