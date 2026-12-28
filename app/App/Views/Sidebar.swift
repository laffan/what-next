import SwiftUI
import WhatNextCore

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @AppStorage("showsPostIt") private var showsPostIt = true
    /// The list that the plus or something dragged is over
    @State private var target: Destination?
    #if os(iOS)
    @State private var frames = RowFrames<Destination>()
    #endif

    var body: some View {
        // Choosing a row goes through show(), which also closes the open to-do and clears the selection.
        let choice = Binding(get: { model.destination }, set: { new in
            if let new { if new != model.destination { model.show(new) } } else { model.collapse(); model.destination = nil }
        })
        List(selection: choice) {
            postIt
            Section {
                ForEach([ListKind.inbox, .today, .upcoming, .anytime, .someday], id: \.self) { list in
                    row(.list(list)) { ListLink(list: list, target: $target) }
                }
            }
            Section {
                ForEach([ListKind.logbook, .trash], id: \.self) { list in
                    ListLink(list: list, target: $target).listRowBackground(light(.list(list))).tag(Destination.list(list))
                }
            }
            Section {
                ForEach(model.snapshot.sidebar) { item in
                    row(item.kind == .area ? .area(item.id) : .project(item.id)) { PlaceRow(item: item, target: $target) }
                }
                .onMove { source, target in model.save(model.snapshot.moveInSidebar(from: source, to: target), undo: "Move") }
            }
        }
        #if os(macOS)
        .navigationTitle("What Next")
        .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        .safeAreaInset(edge: .bottom) {
            HStack { newMenu.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(.secondary).fixedSize(); Spacer() }.padding(12)
        }
        #else
        .modifier(QuietList())
        .textSize(Metrics.row)
        .environment(\.defaultMinListRowHeight, Metrics.rowHeight)
        // No title: the lists speak for themselves.
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) { if isPhone { bottomButtons } }
        .sensoryFeedback(trigger: target) { _, new in new == nil ? nil : .selection }
        .refreshable { await model.syncAndWait() }
        .background { SidebarKeys(isOn: model.keysAreForList).accessibilityHidden(true) }
        .toolbar {
            // On iPad the list beside the sidebar shows it.
            if isPhone { SyncToolbarItem(placement: .topBarTrailing) }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Settings", systemImage: "gearshape") { model.panel = .settings }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Quick Find", systemImage: "magnifyingglass") { model.panel = .quickFind }
            }
            // The iPad has the big plus in the list beside the sidebar.
            if !isPhone {
                ToolbarItemGroup(placement: .bottomBar) {
                    newMenu
                    Spacer()
                    Button("New To-Do", systemImage: "plus") { model.newTodo() }
                }
            }
        }
        #endif
    }

    @ViewBuilder
    private var postIt: some View {
        let tile = PostItTile().padding(.vertical, 6).listRowSeparator(.hidden).listRowBackground(Color.clear).selectionDisabled()
        #if os(iOS)
        if isPhone {
            // Sections fold only in a sidebar, and the header of one in a plain list would stay on screen while scrolling.
            Section {
                Button { withAnimation { showsPostIt.toggle() } } label: {
                    HStack {
                        Text("Post-it").fontWeight(.semibold)
                        Spacer()
                        Image(systemName: "chevron.right").textSize(Metrics.mark, .semibold).rotationEffect(.degrees(showsPostIt ? 90 : 0))
                    }
                    .foregroundStyle(.secondary).contentShape(Rectangle())
                }
                .buttonStyle(.plain).listRowSeparator(.hidden).selectionDisabled()
                .accessibilityValue(showsPostIt ? "Expanded" : "Collapsed").accessibilityIdentifier("post-it-section")
                if showsPostIt { tile }
            }
        } else {
            Section("Post-it", isExpanded: $showsPostIt) { tile }
        }
        #else
        Section("Post-it", isExpanded: $showsPostIt) { tile }
        #endif
    }

    /// Behind the list that something would be dropped on
    private func light(_ destination: Destination) -> Color? { target == destination ? Color.blue.opacity(0.15) : nil }

    /// A list, project or area that takes the plus
    private func row(_ destination: Destination, @ViewBuilder content: () -> some View) -> some View {
        content()
            #if os(iOS)
            .reportsFrame(of: destination, to: frames)
            #endif
            .listRowBackground(light(destination))
            .tag(destination)
    }

    #if os(iOS)
    // Not the size class, which is compact inside the iPad's sidebar too.
    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// Dropped on a list, project or area, the plus adds a to-do there.
    private var bottomButtons: some View {
        BottomButtons(plus: PlusButton {
            model.newTodo()
        } drag: { point in
            target = point.flatMap { frames.nearest(to: $0.y) }
        } drop: {
            guard let target else { return }
            self.target = nil
            model.show(target)
            model.newTodo()
        }) {
            Menu { newMenuItems } label: { RoundLabel(title: "New List", symbol: newListSymbol) }.menuStyle(.button)
        }
    }
    #endif

    /// On iOS the plus beside it already means a new to-do.
    private var newListSymbol: String {
        #if os(iOS)
        "folder.badge.plus"
        #else
        "plus"
        #endif
    }

    private var newMenu: some View {
        Menu("New List", systemImage: newListSymbol) { newMenuItems }
    }

    @ViewBuilder
    private var newMenuItems: some View {
        Button("New Project", systemImage: "circle") {
            if case .area(let id)? = model.destination { model.newProject(in: id) } else { model.newProject() }
        }
        Button("New Area", systemImage: "cube") { model.newArea() }
    }
}

#if os(iOS)
/// On iPhone the lists sit on a plain page rather than in cards. The iPad sidebar has no cards to begin with.
private struct QuietList: ViewModifier {
    func body(content: Content) -> some View {
        // Not the size class, which is compact inside the iPad's sidebar too.
        if UIDevice.current.userInterfaceIdiom == .phone { content.listStyle(.plain).listSectionSpacing(8) } else { content.listStyle(.sidebar) }
    }
}
#endif

/// Takes dragged to-dos and projects on the whole row, not only on its text.
private struct TakesItems: ViewModifier {
    var destination: Destination
    @Binding var target: Destination?
    @Environment(AppModel.self) private var model

    /// The space above and below the text in a row
    #if os(iOS)
    private let reach: CGFloat = 11
    #else
    private let reach: CGFloat = 6
    #endif

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, reach).contentShape(Rectangle())
            .dropDestination(for: String.self) { texts, _ in
                target = nil
                return model.drop(DraggedItems.decode(texts), on: destination)
            } isTargeted: { over in
                if over { target = destination } else if target == destination { target = nil }
            }
            .padding(.vertical, -reach)
    }
}

private struct ListLink: View {
    var list: ListKind
    @Binding var target: Destination?
    @Environment(AppModel.self) private var model

    private var count: Int {
        list == .inbox || list == .today ? model.snapshot.list(list).count(where: \.isOpen) : 0
    }

    var body: some View {
        Label { Text(list.title) } icon: { Image(systemName: list.symbol).foregroundStyle(list.color) }
            .modifier(TakesItems(destination: .list(list), target: $target))
            .badge(count)
            .listRowSeparator(.hidden)
    }
}

private struct PlaceRow: View {
    var item: Item
    @Binding var target: Destination?
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if item.kind == .area {
                Text(item.displayTitle).fontWeight(.semibold).foregroundStyle(.secondary).padding(.top, 16)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            } else {
                Label {
                    Text(item.displayTitle).foregroundStyle(item.title.isEmpty || item.start == .someday ? .secondary : .primary)
                } icon: {
                    ProgressCircle(project: item)
                }
            }
        }
        .listRowSeparator(.hidden)
        .contextMenu { PlaceMenu(item: item) }
        .modifier(TakesItems(destination: item.kind == .area ? .area(item.id) : .project(item.id), target: $target))
    }
}

/// Actions for a project or area, in the sidebar and in its own screen.
struct PlaceMenu: View {
    var item: Item
    @Environment(AppModel.self) private var model

    var body: some View {
        if item.kind == .project {
            Button("Complete Project", systemImage: "checkmark.circle") { model.setStatus(.completed, of: [item.id]) }
            Button("Cancel Project", systemImage: "xmark.circle") { model.setStatus(.canceled, of: [item.id]) }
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
