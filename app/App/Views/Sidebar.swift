import SwiftUI
import WhatNextCore

struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // Choosing a row goes through show(), which also closes the open to-do and clears the selection.
        let choice = Binding(get: { model.destination }, set: { new in
            if let new { if new != model.destination { model.show(new) } } else { model.collapse(); model.destination = nil }
        })
        List(selection: choice) {
            Section {
                ForEach([ListKind.inbox, .today, .upcoming, .anytime, .someday, .logbook, .trash], id: \.self) { list in
                    ListLink(list: list).tag(Destination.list(list))
                }
            }
            Section {
                ForEach(model.snapshot.sidebar) { item in
                    PlaceRow(item: item).tag(item.kind == .area ? Destination.area(item.id) : .project(item.id))
                }
                .onMove { source, target in model.save(model.snapshot.moveInSidebar(from: source, to: target), undo: "Move") }
            }
        }
        .navigationTitle("What Next")
        #if os(macOS)
        .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        .safeAreaInset(edge: .bottom) {
            HStack { newMenu.menuStyle(.borderlessButton).fixedSize(); Spacer(); SyncBadge() }.padding(12)
        }
        #else
        .refreshable { await model.syncAndWait() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Settings", systemImage: "gearshape") { model.panel = .settings }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Quick Find", systemImage: "magnifyingglass") { model.panel = .quickFind }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                newMenu
                Spacer()
                SyncBadge()
                Spacer()
                Button("New To-Do", systemImage: "plus.circle.fill") { model.newTodo() }.font(.title2)
            }
        }
        #endif
    }

    private var newMenu: some View {
        Menu("New List", systemImage: "plus") {
            Button("New Project", systemImage: "circle") {
                if case .area(let id)? = model.destination { model.newProject(in: id) } else { model.newProject() }
            }
            Button("New Area", systemImage: "cube") { model.newArea() }
        }
    }
}

private struct ListLink: View {
    var list: ListKind
    @Environment(AppModel.self) private var model

    private var count: Int {
        list == .inbox || list == .today ? model.snapshot.list(list).count(where: \.isOpen) : 0
    }

    var body: some View {
        Label { Text(list.title) } icon: { Image(systemName: list.symbol).foregroundStyle(list.color) }
            .badge(count)
            .dropDestination(for: String.self) { texts, _ in
                let ids = DraggedItems.decode(texts)
                switch list {
                case .inbox: model.schedule(ids, .inbox)
                case .today: model.schedule(ids, .on(model.snapshot.today))
                case .anytime: model.schedule(ids, .anytime)
                case .someday: model.schedule(ids, .someday)
                case .logbook: model.setStatus(.completed, of: ids)
                case .trash: model.trash(ids)
                case .upcoming: model.panel = ids.isEmpty ? nil : .when(ids)
                }
                return !ids.isEmpty
            }
    }
}

private struct PlaceRow: View {
    var item: Item
    @Environment(AppModel.self) private var model

    var body: some View {
        Label {
            Text(item.displayTitle)
                .fontWeight(item.kind == .area ? .semibold : .regular)
                .foregroundStyle(item.title.isEmpty || item.start == .someday && item.kind == .project ? .secondary : .primary)
        } icon: {
            if item.kind == .area { Image(systemName: "cube").foregroundStyle(.secondary) } else { ProgressCircle(project: item) }
        }
        .padding(.leading, item.kind == .project && model.snapshot[item.area] != nil ? 8 : 0)
        .contextMenu { PlaceMenu(item: item) }
        .dropDestination(for: String.self) { texts, _ in
            let ids = DraggedItems.decode(texts).filter { $0 != item.id }
            model.update(ids, undo: "Move") { dragged in
                if item.kind == .area { dragged.move(area: item.id) } else if dragged.kind == .todo { dragged.move(project: item.id) }
            }
            return !ids.isEmpty
        }
    }
}

/// Actions for a project or area, in the sidebar and in its own screen.
struct PlaceMenu: View {
    var item: Item
    @Environment(AppModel.self) private var model

    var body: some View {
        if item.kind == .project {
            Button("Complete Project", systemImage: "checkmark.circle") { model.setStatus(.completed, of: [item.id]) }
            Button("When…", systemImage: "calendar") { model.panel = .when([item.id]) }
            Button("Deadline…", systemImage: "flag") { model.panel = .deadline([item.id]) }
            Button("Move…", systemImage: "arrow.right") { model.panel = .move([item.id]) }
        } else {
            Button("New Project in Area", systemImage: "circle") { model.newProject(in: item.id) }
        }
        Button("Tags…", systemImage: "tag") { model.panel = .tags([item.id]) }
        Divider()
        // Deleting an area keeps its projects and to-dos, which move out of it.
        Button(item.kind == .area ? "Delete Area" : "Move to Trash", systemImage: "trash", role: .destructive) { model.trash([item.id]) }
    }
}

struct SyncBadge: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.syncState {
        case .off, .idle: EmptyView()
        case .syncing: ProgressView().controlSize(.small)
        case .failed(let reason):
            Button { model.message = reason } label: { Image(systemName: "exclamationmark.icloud").foregroundStyle(.secondary) }
                .buttonStyle(.plain).help(reason).accessibilityLabel("Sync problem")
        }
    }
}
