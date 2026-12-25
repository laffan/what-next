import SwiftUI
import WhatNextCore

struct PanelView: View {
    var panel: AppModel.Panel

    var body: some View {
        content
            #if os(macOS)
            .frame(width: panel == .quickFind ? 520 : panel == .postIt ? 460 : 340)
            .frame(minHeight: panel == .postIt ? 460 : 200, maxHeight: 520)
            #endif
    }

    @ViewBuilder
    private var content: some View {
        switch panel {
        case .when(let ids): WhenPanel(ids: ids).presentationDetents([.large])
        case .deadline(let ids): DeadlinePanel(ids: ids).presentationDetents([.large])
        case .tags(let ids): TagsPanel(ids: ids).presentationDetents([.medium, .large])
        case .move(let ids): MovePanel(ids: ids).presentationDetents([.medium, .large])
        case .repeating(let id): RepeatPanel(id: id).presentationDetents([.medium, .large])
        case .quickFind: QuickFind()
        case .postIt: PostItEditor()
        case .settings: NavigationStack { SettingsView().modifier(PanelFrame(title: "Settings")) }
        }
    }
}

/// Title and Done button around a panel's content.
private struct PanelFrame: ViewModifier {
    var title: String
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}

private struct WhenPanel: View {
    var ids: [String]
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""

    private var first: Item? { ids.first.flatMap(model.item) }

    var body: some View {
        let today = model.snapshot.today
        NavigationStack {
            Form {
                Section {
                    TextField("When, such as “fri” or “in 3 days”", text: $typed).onSubmit { if let day = parsed { choose(.on(day)) } }
                    if let day = parsed {
                        Button { choose(.on(day)) } label: { Label(day.date().formatted(date: .complete, time: .omitted), systemImage: "calendar") }
                    }
                }
                Section {
                    option("Today", "star.fill", .yellow, .on(today))
                    option("This Evening", "moon", .secondary, .evening(today))
                    DatePicker("Date", selection: Binding(
                        get: { max(first?.startDate ?? today, today).date() },
                        set: { model.schedule(ids, .on(Day($0))) }
                    ), in: today.date()..., displayedComponents: .date).datePickerStyle(.graphical).labelsHidden()
                    option("Anytime", "square.stack", .secondary, .anytime)
                    option("Someday", "archivebox", .secondary, .someday)
                }
                if first?.startDate != nil {
                    Section {
                        Toggle("Reminder", isOn: Binding(get: { first?.reminder != nil }, set: { on in setReminder(on ? defaultReminder : nil) }))
                        if let reminder = first?.reminder {
                            DatePicker("Time", selection: Binding(get: { time(reminder) }, set: { date in
                                let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                                setReminder(String(format: "%02d:%02d", c.hour ?? 9, c.minute ?? 0))
                            }), displayedComponents: .hourAndMinute)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .modifier(PanelFrame(title: "When"))
        }
    }

    private var parsed: Day? { DateParser.parse(typed, today: model.snapshot.today) }

    private var defaultReminder: String { first.map(model.snapshot.isEvening) == true ? "18:00" : "09:00" }

    private func time(_ reminder: String) -> Date {
        let parts = reminder.split(separator: ":").compactMap { Int($0) }
        return model.snapshot.today.date(hour: parts.first ?? 9, minute: parts.last ?? 0)
    }

    private func setReminder(_ value: String?) { model.update(ids, undo: "Reminder") { if $0.startDate != nil { $0.reminder = value } } }

    private func option(_ title: String, _ symbol: String, _ color: Color, _ when: Item.When) -> some View {
        Button { choose(when) } label: {
            Label { Text(title) } icon: { Image(systemName: symbol).foregroundStyle(color) }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("when-\(title)")
    }

    private func choose(_ when: Item.When) {
        model.schedule(ids, when)
        dismiss()
    }
}

private struct DeadlinePanel: View {
    var ids: [String]
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""

    var body: some View {
        let today = model.snapshot.today
        let current = ids.first.flatMap(model.item)?.deadline
        let parsed = DateParser.parse(typed, today: today)
        NavigationStack {
            Form {
                Section {
                    TextField("Deadline, such as “aug 14”", text: $typed).onSubmit { if let parsed { choose(parsed) } }
                    if let parsed {
                        Button { choose(parsed) } label: { Label(parsed.date().formatted(date: .complete, time: .omitted), systemImage: "flag") }
                    }
                }
                Section {
                    DatePicker("Date", selection: Binding(get: { (current ?? today).date() }, set: { choose(Day($0)) }), displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden()
                    Button("Due Today") { choose(today) }
                    if current != nil { Button("Clear Deadline", role: .destructive) { choose(nil) } }
                }
            }
            .formStyle(.grouped)
            .modifier(PanelFrame(title: "Deadline"))
        }
    }

    private func choose(_ day: Day?) {
        model.update(ids, undo: "Change Deadline") { $0.deadline = day }
        dismiss()
    }
}

private struct TagsPanel: View {
    var ids: [String]
    @Environment(AppModel.self) private var model
    @State private var new = ""

    var body: some View {
        let items = ids.compactMap(model.item)
        NavigationStack {
            List {
                Section {
                    TextField("New tag", text: $new).onSubmit {
                        let title = new.trimmingCharacters(in: .whitespaces)
                        guard !title.isEmpty else { return }
                        let id = model.snapshot.tags.first { $0.title.lowercased() == title.lowercased() }?.id ?? model.newTag(title)
                        model.update(ids, undo: "Tags") { if !$0.tags.contains(id) { $0.tags.append(id) } }
                        new = ""
                    }
                }
                Section { TagTree(parent: nil, depth: 0, ids: ids, items: items) }
            }
            .modifier(PanelFrame(title: "Tags"))
        }
    }

    private struct TagTree: View {
        var parent: String?
        var depth: Int
        var ids: [String]
        var items: [Item]
        @Environment(AppModel.self) private var model

        var body: some View {
            ForEach(model.snapshot.childTags(of: parent)) { tag in
                let on = !items.isEmpty && items.allSatisfy { $0.tags.contains(tag.id) }
                Button {
                    model.update(ids, undo: "Tags") { item in
                        item.tags.removeAll { $0 == tag.id }
                        if !on { item.tags.append(tag.id) }
                    }
                } label: {
                    HStack {
                        Text(tag.displayTitle).padding(.leading, CGFloat(depth) * 16)
                        Spacer()
                        if on { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                .contextMenu {
                    Menu("Put Inside") {
                        Button("Nothing") { model.update([tag.id], undo: "Move Tag") { $0.parent = nil } }
                        ForEach(model.snapshot.tags.filter { canContain(tag, in: $0) }) { other in
                            Button(other.displayTitle) { model.update([tag.id], undo: "Move Tag") { $0.parent = other.id } }
                        }
                    }
                    Button("Show Tagged Items") { model.show(.tag(tag.id)) }
                    Button("Delete Tag", role: .destructive) { model.trash([tag.id]) }
                }
                if depth < 8 { AnyView(TagTree(parent: tag.id, depth: depth + 1, ids: ids, items: items)) }
            }
        }

        /// A tag cannot go inside itself or anything it contains.
        private func canContain(_ tag: Item, in other: Item) -> Bool {
            var next: Item? = other
            for _ in 0..<20 {
                guard let current = next else { return true }
                if current.id == tag.id { return false }
                next = model.snapshot[current.parent]
            }
            return false
        }
    }
}

private struct MovePanel: View {
    var ids: [String]
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let hasProject = ids.compactMap(model.item).contains { $0.kind == .project }
        NavigationStack {
            List {
                TextField("Search", text: $query)
                if hasProject {
                    place("No Area", "circle.dashed", id: "none") { $0.area = nil }
                } else if shows("Inbox") {
                    place("Inbox", "tray", id: "inbox") { $0.schedule(.inbox) }
                }
                ForEach(model.snapshot.sidebar.filter { hasProject ? $0.kind == .area : true }) { item in
                    if shows(item.displayTitle) {
                        place(item.displayTitle, item.kind == .area ? "cube" : "circle", id: item.id) { moved in
                            if item.kind == .area { moved.move(area: item.id) } else { moved.move(project: item.id) }
                        }
                        .fontWeight(item.kind == .area ? .semibold : .regular)
                    }
                    if item.kind == .project {
                        ForEach(model.snapshot.headings(in: item.id).filter { shows($0.displayTitle) }) { heading in
                            place(heading.displayTitle, "text.alignleft", id: heading.id) { $0.move(project: item.id, heading: heading.id) }
                                .padding(.leading, 20).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .modifier(PanelFrame(title: "Move"))
        }
    }

    private func shows(_ title: String) -> Bool { query.isEmpty || title.localizedCaseInsensitiveContains(query) }

    private func place(_ title: String, _ symbol: String, id: String, _ edit: @escaping (inout Item) -> Void) -> some View {
        Button {
            model.update(ids, undo: "Move", edit)
            dismiss()
        } label: {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct RepeatPanel: View {
    var id: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let rule = model.item(id)?.rule
        NavigationStack {
            Form {
                Toggle("Repeat", isOn: Binding(get: { rule != nil }, set: { set($0 ? RepeatRule(unit: .week) : nil) }))
                if let rule {
                    Picker("Schedule", selection: field(rule, \.mode)) {
                        Text("On fixed dates").tag(RepeatRule.Mode.schedule)
                        Text("After completion").tag(RepeatRule.Mode.completion)
                    }
                    Stepper("Every \(rule.every)", value: field(rule, \.every), in: 1...999)
                    Picker("Unit", selection: field(rule, \.unit)) {
                        ForEach(RepeatRule.Unit.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    if rule.unit == .week, rule.mode == .schedule { weekdays(rule) }
                    Text(rule.summary).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .modifier(PanelFrame(title: "Repeat"))
        }
    }

    private func weekdays(_ rule: RepeatRule) -> some View {
        HStack {
            ForEach(1...7, id: \.self) { day in
                let on = rule.weekdays.contains(day)
                // 2024-01-01 was a Monday, which gives each weekday its name in the current language.
                let name = Day(year: 2024, month: 1, day: day).date()
                Button(name.formatted(.dateTime.weekday(.narrow))) {
                    var rule = rule
                    if on { rule.weekdays.removeAll { $0 == day } } else { rule.weekdays = (rule.weekdays + [day]).sorted() }
                    set(rule)
                }
                .buttonStyle(.plain).frame(maxWidth: .infinity, minHeight: 30)
                .foregroundStyle(on ? Color.white : .primary)
                .background(on ? Color.accentColor : .secondary.opacity(0.15), in: Circle())
                .accessibilityLabel(name.formatted(.dateTime.weekday(.wide))).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func field<Value>(_ rule: RepeatRule, _ path: WritableKeyPath<RepeatRule, Value>) -> Binding<Value> {
        Binding(get: { rule[keyPath: path] }, set: { var new = rule; new[keyPath: path] = $0; set(new) })
    }

    private func set(_ new: RepeatRule?) {
        model.update([id], undo: "Repeat") { item in
            guard var rule = new else {
                item.rule = nil
                return
            }
            let anchor = item.startDate ?? item.deadline ?? model.snapshot.today
            rule.day = rule.unit == .month || rule.unit == .year ? anchor.components.day : nil
            if rule.unit != .week || rule.mode == .completion { rule.weekdays = [] }
            item.rule = rule
            // Something that repeats needs a date to repeat from.
            if item.startDate == nil, item.deadline == nil { item.schedule(.on(model.snapshot.today)) }
        }
    }
}

private struct QuickFind: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var highlighted: String?
    @FocusState private var focused: Bool

    private struct Result: Identifiable {
        var id: String
        var title: String
        var detail: String?
        var symbol: String
        var open: () -> Void
    }

    private var results: [Result] {
        guard !query.isEmpty else { return [] }
        let lists = ListKind.allCases.filter { $0.title.lowercased().hasPrefix(query.lowercased()) }
            .map { list in Result(id: list.rawValue, title: list.title, symbol: list.symbol) { model.show(.list(list)) } }
        let found = model.snapshot.search(query) + ((try? model.library.searchCompleted(query)) ?? [])
        return lists + found.map { item in
            let symbol = switch item.kind {
            case .area: "cube"
            case .project: "circle.dashed.inset.filled"
            case .tag: "tag"
            default: item.isOpen ? "square" : "checkmark.square"
            }
            return Result(id: item.id, title: item.displayTitle,
                          detail: (model.snapshot[item.project] ?? model.snapshot[item.area])?.displayTitle, symbol: symbol) { model.reveal(item.id) }
        }
    }

    var body: some View {
        let results = results
        NavigationStack {
            VStack(spacing: 0) {
                TextField("Quick Find", text: $query)
                    .textFieldStyle(.plain).font(.title3).padding(14).focused($focused)
                    .onSubmit { open(results.first { $0.id == highlighted } ?? results.first) }
                    .onKeyPress(.downArrow) { step(1, results) }
                    .onKeyPress(.upArrow) { step(-1, results) }
                    .onChange(of: query) { highlighted = nil }
                Divider()
                List(results) { result in
                    Button { open(result) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: result.symbol).foregroundStyle(.secondary).frame(width: 20)
                            Text(result.title).lineLimit(1)
                            Spacer()
                            if let detail = result.detail { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground((highlighted ?? results.first?.id) == result.id ? Color.accentColor.opacity(0.15) : nil)
                }
                .listStyle(.plain)
                .overlay { if results.isEmpty, !query.isEmpty { ContentUnavailableView.search(text: query) } }
            }
            #if os(iOS)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            #endif
        }
        #if os(macOS)
        .frame(height: 380)
        .onExitCommand { dismiss() }
        #endif
        .onAppear { focused = true }
    }

    private func step(_ offset: Int, _ results: [Result]) -> KeyPress.Result {
        guard !results.isEmpty else { return .ignored }
        let index = results.firstIndex { $0.id == highlighted } ?? 0
        highlighted = results[min(max(index + offset, 0), results.count - 1)].id
        return .handled
    }

    private func open(_ result: Result?) {
        guard let result else { return }
        dismiss()
        result.open()
    }
}
