import SwiftUI
import WhatNextCore

struct ListScreen: View {
    var destination: Destination
    @Environment(AppModel.self) private var model
    @State private var showLogged = false
    @State private var confirmEmpty = false
    #if os(iOS)
    @State private var editMode = EditMode.inactive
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
        case .project(let id) where showLogged: return (try? model.library.logged(in: id)) ?? []
        default: return []
        }
    }

    var body: some View {
        @Bindable var model = model
        let stored = fromDisk
        let rows = model.snapshot.rows(for: destination, tag: model.tagFilter, logged: stored)
        ScrollViewReader { scroller in
            List(selection: $model.selection) {
                ScreenHeader(destination: destination, place: place).plainRow().selectionDisabled()
                TagBar(destination: destination).plainRow().selectionDisabled()
                if destination == .list(.today) {
                    EventList(day: model.snapshot.today).plainRow().selectionDisabled()
                }
                ForEach(rows) { row in
                    RowView(row: row, destination: destination).plainRow().selectionDisabled(row.item == nil || row.id == model.expanded)
                }
                .onMove(perform: canReorder ? { move(rows, $0, $1) } : nil)
                if case .project = destination { loggedSection(stored) }
                if rows.isEmpty, stored.isEmpty, model.tagFilter != nil {
                    Text("Nothing here has this tag.").foregroundStyle(.secondary).plainRow()
                }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 1)
            .contextMenu(forSelectionType: String.self) { ids in
                TodoMenu(ids: Array(ids))
            } primaryAction: { ids in
                if let id = ids.first, ids.count == 1 { openItem(id) }
            }
            .onChange(of: model.expanded) { _, id in
                if let id { withAnimation { scroller.scrollTo(id, anchor: .center) } }
            }
            .onChange(of: model.selection) { _, selected in
                if let open = model.expanded, !selected.isEmpty, !selected.contains(open) { model.collapse() }
            }
        }
        .navigationTitle(title)
        .toolbar { toolbar }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.editMode, $editMode)
        .refreshable { await model.syncAndWait() }
        #else
        .onKeyPress(.space) {
            // Titles and notes in the list need their spaces.
            guard model.expanded == nil, !(NSApp.keyWindow?.firstResponder is NSTextView) else { return .ignored }
            model.newTodo()
            return .handled
        }
        .onExitCommand { model.collapse() }
        #endif
        .confirmationDialog("Delete everything in the Trash for good?", isPresented: $confirmEmpty) {
            Button("Empty Trash", role: .destructive) { model.emptyTrash() }
        }
    }

    private var canReorder: Bool {
        switch destination {
        case .list(.logbook), .list(.trash), .tag: false
        default: model.tagFilter == nil
        }
    }

    private func move(_ rows: [Row], _ source: IndexSet, _ target: Int) {
        model.save(model.snapshot.move(rows, from: source, to: target, in: destination), undo: "Move")
    }

    private func openItem(_ id: String) {
        guard let item = model.item(id) else { return }
        if item.kind == .project, item.isOpen, !item.trashed { model.show(.project(id)) } else { withAnimation { model.expand(id) } }
    }

    @ViewBuilder
    private func loggedSection(_ stored: [Item]) -> some View {
        if case .project(let id) = destination, let count = model.completedCounts[id] {
            Button(showLogged ? "Hide logged items" : "Show \(count) logged item\(count == 1 ? "" : "s")") { withAnimation { showLogged.toggle() } }
                .buttonStyle(.plain).font(.callout).foregroundStyle(.secondary).padding(.top, 16).plainRow()
            ForEach(stored) { item in
                RowView(row: .item(item), destination: destination).plainRow()
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        #if os(iOS)
        ToolbarItemGroup(placement: .topBarTrailing) {
            if model.expanded != nil {
                Button("Done") { withAnimation { model.collapse() } }.accessibilityIdentifier("done")
            } else if editMode.isEditing {
                Button("Done") { editMode = .inactive; model.selection = [] }
            } else {
                Menu("More", systemImage: "ellipsis.circle") { screenMenu }
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            if editMode.isEditing {
                let ids = Array(model.selection)
                Group {
                    Button("When", systemImage: "calendar") { model.panel = .when(ids) }
                    Spacer()
                    Button("Move", systemImage: "arrow.right") { model.panel = .move(ids) }
                    Spacer()
                    Button("Tags", systemImage: "tag") { model.panel = .tags(ids) }
                    Spacer()
                    Button("Complete", systemImage: "checkmark") { model.setStatus(.completed, of: ids) }
                    Spacer()
                    Button("Trash", systemImage: "trash") { model.trash(ids) }
                }
                .disabled(ids.isEmpty)
            } else {
                Button("Quick Find", systemImage: "magnifyingglass") { model.panel = .quickFind }
                Spacer()
                SyncBadge()
                Spacer()
                Button("New To-Do", systemImage: "plus.circle.fill") { withAnimation { model.newTodo() } }.font(.title2)
            }
        }
        #else
        ToolbarItemGroup {
            Button("New To-Do", systemImage: "plus") { model.newTodo() }.help("New To-Do (⌘N)")
            Group {
                Button("When", systemImage: "calendar") { model.panel = .when(model.targets) }.help("When (⌘S)")
                Button("Move", systemImage: "arrow.right") { model.panel = .move(model.targets) }.help("Move (⇧⌘M)")
            }
            .disabled(model.targets.isEmpty)
            Button("Quick Find", systemImage: "magnifyingglass") { model.panel = .quickFind }.help("Quick Find (⌘F)")
            Menu("More", systemImage: "ellipsis.circle") { screenMenu }
        }
        #endif
    }

    @ViewBuilder
    private var screenMenu: some View {
        #if os(iOS)
        Button("Select", systemImage: "checkmark.circle") { editMode = .active }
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

extension View {
    func plainRow() -> some View {
        listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }
}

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
                    Image(systemName: list.symbol).foregroundStyle(list.color)
                    Text(list.title)
                case .tag:
                    Image(systemName: "tag").foregroundStyle(.secondary)
                    Text(place?.displayTitle ?? "")
                case .project, .area:
                    if let place {
                        if place.kind == .project { ProgressCircle(project: place) } else { Image(systemName: "cube").foregroundStyle(.secondary) }
                        TextField(place.kind == .project ? "New Project" : "New Area", text: text(place, \.title))
                            .textFieldStyle(.plain).focused($titleFocused).accessibilityIdentifier("place-title")
                            .onSubmit { titleFocused = false }
                    }
                }
            }
            .font(.title2.bold())
            .accessibilityAddTraits(.isHeader)
            if let place, place.kind == .project {
                NotesField(text: text(place, \.notes))
                FactLine(item: place)
            }
        }
        .padding(.vertical, 12)
        .onAppear {
            guard let place, model.renaming == place.id else { return }
            model.renaming = nil
            // The field takes the keyboard only after the push animation has started.
            Task { try? await Task.sleep(for: .milliseconds(350)); titleFocused = true }
        }
    }

    private func text(_ item: Item, _ path: WritableKeyPath<Item, String>) -> Binding<String> {
        Binding(get: { item[keyPath: path] }, set: { new in
            model.update([item.id], undo: "Typing", key: "\(item.id)-\(path == \.title ? "title" : "notes")") { $0[keyPath: path] = new }
        })
    }
}

/// Tags used in this list. Choosing one narrows the list to it.
private struct TagBar: View {
    var destination: Destination
    @Environment(AppModel.self) private var model

    var body: some View {
        let used = model.snapshot.rows(for: destination).compactMap(\.item)
            .reduce(into: Set<String>()) { $0.formUnion(model.snapshot.effectiveTags(of: $1)) }
        let tags = model.snapshot.tags.filter { used.contains($0.id) || $0.id == model.tagFilter }
        if !tags.isEmpty, place != .tag {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    chip("All", isOn: model.tagFilter == nil) { model.tagFilter = nil }
                    ForEach(tags) { tag in chip(tag.displayTitle, isOn: model.tagFilter == tag.id) { model.tagFilter = tag.id } }
                }
            }
            .padding(.bottom, 8)
        }
    }

    private var place: Kind? { if case .tag = destination { return .tag } else { return nil } }

    private func chip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(title) { withAnimation { action() } }
            .buttonStyle(.plain).font(.callout)
            .padding(.horizontal, 10).padding(.vertical, 3)
            .foregroundStyle(isOn ? AnyShapeStyle(.background) : AnyShapeStyle(.secondary))
            .background(isOn ? AnyShapeStyle(.secondary) : AnyShapeStyle(.clear), in: Capsule())
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A day's calendar events, beside its to-dos.
struct EventList: View {
    var day: Day
    @Environment(AppModel.self) private var model

    var body: some View {
        let events = model.calendar.events(on: day)
        if !events.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(events) { event in
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 1.5).fill(event.color).frame(width: 3, height: 14)
                        if !event.isAllDay {
                            Text(event.start.formatted(date: .omitted, time: .shortened)).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Text(event.title).lineLimit(1)
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.bottom, 10)
        }
    }
}
