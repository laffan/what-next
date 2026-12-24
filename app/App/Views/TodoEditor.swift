import SwiftUI
import WhatNextCore

/// A to-do opened in place: title, notes, checklist, and buttons for everything else.
/// Every keystroke goes to the model, so nothing is lost when the row closes.
struct TodoEditor: View {
    var item: Item
    @Environment(AppModel.self) private var model
    @FocusState private var focus: Field?

    private enum Field: Hashable { case title, line(String) }

    var body: some View {
        let lines = model.snapshot.checklist(of: item.id)
        HStack(alignment: .top, spacing: 10) {
            Checkbox(item: item) { withAnimation { model.toggle(item) } }.padding(.top, 2)
            VStack(alignment: .leading, spacing: 8) {
                TextField("New To-Do", text: text(\.title, "title"), axis: .vertical)
                    .textFieldStyle(.plain).focused($focus, equals: .title).accessibilityIdentifier("todo-title")
                    .onChange(of: item.title) { _, new in
                        // Return ends the title instead of adding a line to it.
                        guard new.contains("\n") else { return }
                        model.update([item.id], undo: "Typing", key: "\(item.id)-title") { $0.title = new.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces) }
                        withAnimation { model.collapse() }
                    }
                    .onSubmit { withAnimation { model.collapse() } }
                NotesField(text: text(\.notes, "notes"))
                if !lines.isEmpty { checklist(lines) }
                if !item.tags.isEmpty {
                    HStack { ForEach(item.tags.compactMap { model.snapshot[$0] }) { TagLabel(title: $0.displayTitle) } }
                }
                FactLine(item: item)
                buttons(hasChecklist: !lines.isEmpty)
            }
        }
        .padding(14)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.secondary.opacity(0.15)))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        .padding(.vertical, 10)
        .onAppear { if item.title.isEmpty { focus = .title } }
    }

    private func text(_ path: WritableKeyPath<Item, String>, _ name: String) -> Binding<String> {
        Binding(get: { item[keyPath: path] }, set: { new in
            model.update([item.id], undo: "Typing", key: "\(item.id)-\(name)") { $0[keyPath: path] = new }
        })
    }

    private func checklist(_ lines: [Item]) -> some View {
        VStack(spacing: 0) {
            ForEach(lines) { line in
                Divider()
                HStack(spacing: 8) {
                    Button { model.update([line.id], undo: "Check") { $0.done.toggle() } } label: {
                        Image(systemName: line.done ? "checkmark" : "circle").font(.caption).foregroundStyle(Color.accentColor).frame(width: 18, height: 26)
                    }
                    .buttonStyle(.plain).accessibilityLabel(line.done ? "Uncheck \(line.title)" : "Check \(line.title)")
                    TextField("", text: Binding(get: { line.title }, set: { new in
                        model.update([line.id], undo: "Typing", key: "\(line.id)-title") { $0.title = new }
                    }))
                    .textFieldStyle(.plain).focused($focus, equals: .line(line.id))
                    .foregroundStyle(line.done ? .secondary : .primary)
                    .accessibilityLabel("Checklist item")
                    .onSubmit {
                        if line.title.isEmpty { model.trash([line.id]) } else { focusLine(model.addChecklistLine(to: item.id, after: line)) }
                    }
                    Button("Remove", systemImage: "xmark") { model.trash([line.id]) }
                        .buttonStyle(.plain).labelStyle(.iconOnly).font(.caption2).foregroundStyle(.tertiary)
                }
                .font(.callout)
            }
            Divider()
        }
    }

    private func buttons(hasChecklist: Bool) -> some View {
        HStack(spacing: 18) {
            Spacer()
            Button("When", systemImage: "calendar") { model.panel = .when([item.id]) }
            Button("Tags", systemImage: "tag") { model.panel = .tags([item.id]) }
            Button("Checklist", systemImage: "checklist") { focusLine(model.addChecklistLine(to: item.id)) }
            Button("Deadline", systemImage: "flag") { model.panel = .deadline([item.id]) }
            Menu("More", systemImage: "ellipsis") { TodoMenu(ids: [item.id]) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
    }

    private func focusLine(_ id: String) {
        // The new line's field exists only after the next update.
        Task { focus = .line(id) }
    }
}

struct NotesField: View {
    @Binding var text: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            // An editor on its own does not grow with its text, so an invisible copy sets the height.
            Text(text.isEmpty ? "Notes" : text + " ").foregroundStyle(text.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.clear))
                .frame(maxWidth: .infinity, alignment: .leading)
                #if os(iOS)
                .padding(.vertical, 8)
                #endif
                .accessibilityHidden(true).allowsHitTesting(false)
            TextEditor(text: $text)
                .scrollContentBackground(.hidden).scrollDisabled(true)
                .padding(.horizontal, -5)
                .accessibilityLabel("Notes")
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// When, reminder, deadline, repeat and origin, each opening the panel that changes it.
struct FactLine: View {
    var item: Item
    @Environment(AppModel.self) private var model

    var body: some View {
        let today = model.snapshot.today
        VStack(alignment: .leading, spacing: 5) {
            if item.start == .someday {
                fact("Someday", "archivebox.fill", .brown, .when([item.id]))
            } else if let start = item.startDate {
                let evening = model.snapshot.isEvening(item)
                let label = evening ? "This Evening" : start <= today ? "Today" : start.label(today: today)
                fact(label + (item.reminder.map { ", " + timeLabel($0) } ?? ""), evening ? "moon.fill" : start <= today ? "star.fill" : "calendar",
                     evening ? .indigo : start <= today ? .yellow : .pink, .when([item.id]))
            }
            if let deadline = item.deadline {
                fact("Deadline: \(deadline.label(today: today))", "flag.fill", deadline <= today ? .red : .secondary, .deadline([item.id]))
            }
            if let rule = item.rule { fact(rule.summary, "repeat", .secondary, .repeating(item.id)) }
            if let source = item.source {
                Label("Added by \(source)", systemImage: "sparkles").foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }

    private func fact(_ text: String, _ symbol: String, _ color: Color, _ panel: AppModel.Panel) -> some View {
        Button { model.panel = panel } label: {
            Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(color) }
        }
        .buttonStyle(.plain)
    }
}
