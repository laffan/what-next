import SwiftUI
import WhatNextCore

struct RowView: View {
    var row: Row
    var destination: Destination
    @Environment(AppModel.self) private var model

    var body: some View {
        switch row {
        case .item(let item) where item.kind == .project: ProjectRow(item: item, destination: destination)
        case .item(let item):
            if model.expanded == item.id {
                TodoEditor(item: item)
            } else {
                TodoRow(item: item, destination: destination)
            }
        case .heading(let heading): HeadingRow(heading: heading)
        case .group(let place):
            Button { model.show(place.kind == .area ? .area(place.id) : .project(place.id)) } label: {
                HStack(spacing: 8) {
                    if place.kind == .project { ProgressCircle(project: place) }
                    Text(place.displayTitle).fontWeight(.semibold)
                    Image(systemName: "chevron.right").textSize(Metrics.mark).foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain).modifier(SectionHeader())
        case .evening:
            Text("This Evening").fontWeight(.semibold).modifier(SectionHeader())
        case .day(let day):
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(day.components.day)").textSize(Metrics.title, .bold)
                    Text(day - model.snapshot.today == 1 ? "Tomorrow" : day.date().formatted(.dateTime.weekday(.wide)))
                        .foregroundStyle(.secondary).fontWeight(.semibold)
                }
                EventList(day: day)
            }
            .modifier(SectionHeader())
        case .month(let day):
            Text(day.date().formatted(day.components.year == model.snapshot.today.components.year ? .dateTime.month(.wide) : .dateTime.month(.wide).year()))
                .textSize(Metrics.title, .bold).modifier(SectionHeader())
        case .logged(let day):
            Text(day >= model.snapshot.today + -1 ? day.label(today: model.snapshot.today) : day.date().formatted(.dateTime.month(.wide).year()))
                .fontWeight(.semibold).modifier(SectionHeader())
        }
    }
}

private struct SectionHeader: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Metrics.heading.above).padding(.bottom, Metrics.heading.below)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct HeadingRow: View {
    var heading: Item
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            TextField("New Heading", text: Binding(get: { (model.item(heading.id) ?? heading).title }, set: { new in
                model.update([heading.id], undo: "Typing", key: "\(heading.id)-title") { $0.title = new }
            }))
            .textFieldStyle(.plain).fontWeight(.semibold).focused($focused)
            .onSubmit { focused = false }
            Menu {
                Button("Delete Heading", systemImage: "trash", role: .destructive) { model.trash([heading.id]) }
            } label: {
                IconLabel(title: "Heading options", symbol: "ellipsis").foregroundStyle(.tertiary)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().padding(.vertical, -10).padding(.trailing, -8)
        }
        .modifier(SectionHeader())
        .onAppear {
            guard model.renaming == heading.id else { return }
            model.renaming = nil
            focused = true
        }
    }
}

private struct ProjectRow: View {
    var item: Item
    var destination: Destination
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            ProgressCircle(project: item)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    WhenBadge(item: item, destination: destination)
                    Text(item.displayTitle).fontWeight(.medium).foregroundStyle(item.isOpen ? .primary : .secondary)
                }
                if let area = model.snapshot[item.area], destination != .area(area.id) {
                    Text(area.displayTitle).textSize(Metrics.detail).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            DeadlineLabel(item: item)
            SelectMark(id: item.id)
        }
        .rowHeight()
        .contentShape(Rectangle())
        .tapToOpen(item) { if item.isOpen, !item.trashed { model.show(.project(item.id)) } }
    }
}

private struct TodoRow: View {
    var item: Item
    var destination: Destination
    @Environment(AppModel.self) private var model

    private var place: String? {
        switch destination {
        case .project: return nil
        case .list(.anytime), .list(.someday), .area, .tag, .list(.inbox): return nil
        default: return (model.snapshot[item.project] ?? model.snapshot[item.area])?.displayTitle
        }
    }

    /// Reminder, place and tags in one quiet line under the title
    private var details: Text? {
        var parts: [String] = []
        if let reminder = item.reminder, item.startDate == model.snapshot.today { parts.append(timeLabel(reminder)) }
        if let place { parts.append(place) }
        // A tag named like the place would only repeat it.
        let tags = item.tags.compactMap { model.snapshot[$0]?.displayTitle }.filter { $0 != place }
        if !tags.isEmpty { parts.append(tags.joined(separator: ", ")) }
        return parts.isEmpty ? nil : Text(parts.joined(separator: "  ·  "))
    }

    var body: some View {
        HStack(spacing: 10) {
            // While selecting, a tap anywhere in the row chooses it.
            Checkbox(item: item) { withAnimation { model.toggle(item) } }.allowsHitTesting(!model.isSelecting)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    WhenBadge(item: item, destination: destination)
                    Text(item.displayTitle).lineLimit(2).layoutPriority(1)
                        .foregroundStyle(item.title.isEmpty || !item.isOpen ? .secondary : .primary)
                    Group {
                        if item.rule != nil { Image(systemName: "repeat").accessibilityLabel("Repeats") }
                        if !item.notes.isEmpty { Image(systemName: "doc.text").accessibilityLabel("Has notes") }
                        if !model.snapshot.checklist(of: item.id).isEmpty { Image(systemName: "checklist").accessibilityLabel("Has a checklist") }
                    }
                    .textSize(Metrics.mark).foregroundStyle(.tertiary)
                }
                if let details { details.textSize(Metrics.detail).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 8)
            DeadlineLabel(item: item)
            SelectMark(id: item.id)
        }
        .rowHeight()
        .contentShape(Rectangle())
        .tapToOpen(item) { withAnimation { model.expand(item.id) } }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(model.selection.contains(item.id) ? .isSelected : [])
        .accessibilityIdentifier("todo-row")
    }
}

/// When the item is planned, where the list itself does not already say so.
private struct WhenBadge: View {
    var item: Item
    var destination: Destination
    @Environment(AppModel.self) private var model

    var body: some View {
        let today = model.snapshot.today
        if let completed = item.completed, !item.isOpen {
            Text(Day(Date(timeIntervalSince1970: Double(completed) / 1000)).label(today: today)).textSize(Metrics.detail).foregroundStyle(Color.accentColor)
        } else if let start = item.startDate {
            if start > today {
                if showsFutureDate(start) {
                    Text(start.label(today: today)).textSize(Metrics.detail).foregroundStyle(.secondary)
                }
            } else if destination != .list(.today) {
                Image(systemName: model.snapshot.isEvening(item) ? "moon.fill" : "star.fill").textSize(Metrics.mark)
                    .foregroundStyle(model.snapshot.isEvening(item) ? Color.secondary : .yellow).accessibilityLabel("Today")
            }
        }
    }

    private func showsFutureDate(_ start: Day) -> Bool { destination != .list(.upcoming) || start > model.snapshot.today + 7 }
}

struct DeadlineLabel: View {
    var item: Item
    @Environment(AppModel.self) private var model

    var body: some View {
        if let deadline = item.deadline, item.isOpen {
            HStack(spacing: 4) {
                Image(systemName: "flag").imageScale(.small).accessibilityLabel("Deadline")
                Text(deadline.countdown(today: model.snapshot.today))
            }
            .textSize(Metrics.detail).foregroundStyle(deadline <= model.snapshot.today ? .red : .secondary).fixedSize()
        }
    }
}

extension View {
    /// A tap opens rows on iOS, or chooses them while selecting or with ⌘, ⇧ or ⌥ held. On the Mac a click selects and a double-click opens, which the list handles.
    @ViewBuilder
    func tapToOpen(_ item: Item, _ action: @escaping () -> Void) -> some View {
        #if os(iOS)
        modifier(TapToOpen(item: item, action: action))
        #else
        self
        #endif
    }

    /// Has to be the outermost on a row. Inside its other modifiers the list does not find it, and the sidebar gets nothing.
    func draggableRow(_ item: Item?) -> some View { modifier(DraggableRow(item: item)) }
}

#if os(iOS)
private struct TapToOpen: ViewModifier {
    var item: Item
    var action: () -> Void
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .onTapGesture(perform: tap)
            // What a swipe does
            .accessibilityAction(named: model.selection.contains(item.id) ? "Deselect" : "Select") { model.toggleSelection(item.id) }
    }

    private func tap() {
        let keys = model.heldKeys
        model.heldKeys = []
        guard model.isSelecting || !keys.isEmpty else { return action() }
        withAnimation(.snappy(duration: 0.2)) {
            if keys.isEmpty { model.toggleSelection(item.id) } else { model.click(item.id, holding: keys) }
        }
    }
}
#endif

#if os(iOS)
/// While a to-do is open, a tap on another row only closes it.
struct TapToClose: ViewModifier {
    var isActive: Bool
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.overlay {
            if isActive { Color.clear.contentShape(Rectangle()).onTapGesture { withAnimation { model.collapse() } }.accessibilityHidden(true) }
        }
    }
}
#endif

private struct DraggableRow: ViewModifier {
    var item: Item?
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        // Unlike draggable(), this leaves dragging within the list to onMove.
        content.itemProvider(item.map { item in
            {
                // One of several chosen ones takes the others along.
                let ids = model.selection.contains(item.id) ? Array(model.selection) : [item.id]
                return NSItemProvider(object: DraggedItems.encode(ids) as NSString)
            }
        })
    }
}

/// What is lifted when a row is dragged: the row itself, as wide as when it is selected. Otherwise it would be
/// everything from one edge of the list to the other, and the part beside the text would cover the sidebar.
struct DragShape: Shape {
    func path(in rect: CGRect) -> Path { Path(roundedRect: rect.insetBy(dx: -Metrics.bleed, dy: 0), cornerRadius: 10) }
}

/// What can be done with one or more to-dos and projects: the More menu, and on the Mac also the context menu.
struct TodoMenu: View {
    var ids: [String]
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = ids.compactMap(model.item).filter(\.isTask)
        if items.isEmpty {
            Button("New To-Do", systemImage: "plus") { model.newTodo() }
        } else if items.allSatisfy(\.trashed) {
            Button("Put Back", systemImage: "arrow.uturn.backward") { model.putBack(ids) }
        } else {
            if items.contains(where: \.isOpen) {
                Button("Complete", systemImage: "checkmark") { model.setStatus(.completed, of: ids) }
                Button("Cancel", systemImage: "xmark") { model.setStatus(.canceled, of: ids) }
            } else {
                Button("Reopen", systemImage: "arrow.uturn.backward") { model.setStatus(.open, of: ids) }
            }
            Divider()
            Button("Today", systemImage: "star") { model.schedule(ids, .on(model.snapshot.today)) }
            Button("This Evening", systemImage: "moon") { model.schedule(ids, .evening(model.snapshot.today)) }
            Button("When…", systemImage: "calendar") { model.panel = .when(ids) }
            Button("Deadline…", systemImage: "flag") { model.panel = .deadline(ids) }
            Button("Tags…", systemImage: "tag") { model.panel = .tags(ids) }
            Button("Move…", systemImage: "arrow.right") { model.panel = .move(ids) }
            if items.count == 1, items[0].kind == .todo {
                Button("Repeat…", systemImage: "repeat") { model.panel = .repeating(ids[0]) }
            }
            Divider()
            if items.allSatisfy({ $0.kind == .todo }) {
                Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicate(ids) }
            }
            Button("Move to Trash", systemImage: "trash", role: .destructive) { model.trash(ids) }
        }
    }
}
