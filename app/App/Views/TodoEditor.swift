import SwiftUI
import WhatNextCore

/// A to-do opened in place: title, notes, checklist, and buttons for everything else.
/// Every keystroke goes to the model, so nothing is lost when the row closes.
struct TodoEditor: View {
    var item: Item
    @Environment(AppModel.self) private var model
    @FocusState private var focus: Field?
    /// The checklist line under the pointer, which shows its remove button
    @State private var hovered: String?

    private enum Field: Hashable { case title, line(String) }

    var body: some View {
        let lines = model.snapshot.checklist(of: item.id)
        HStack(alignment: .top, spacing: 10) {
            Checkbox(item: item) { withAnimation { model.toggle(item) } }.padding(.top, 2)
            VStack(alignment: .leading, spacing: 10) {
                TextField("New To-Do", text: text(\.title, "title"), axis: .vertical)
                    .textFieldStyle(.plain).focused($focus, equals: .title).accessibilityIdentifier("todo-title")
                    .onChange(of: item.title) { _, new in
                        // Return ends the title instead of adding a line to it.
                        guard new.contains("\n") else { return }
                        model.update([item.id], undo: "Typing", key: "\(item.id)-title") { $0.title = new.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces) }
                        close()
                    }
                    .onSubmit { close() }
                NotesField(text: text(\.notes, "notes"))
                if !lines.isEmpty { checklist(lines) }
                // One row where there is room, two on a narrow screen
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .bottom) { facts; Spacer(minLength: 60); buttons }
                    VStack(alignment: .leading, spacing: 14) { facts; buttons.frame(maxWidth: .infinity, alignment: .trailing) }
                }
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 16)
        // Wider than the rows, so that the checkbox stays in line with theirs.
        .background { RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.045)).padding(.horizontal, -Metrics.bleed) }
        .padding(.vertical, 12)
        .onAppear { if item.title.isEmpty { focus = .title } }
        // Escape closes the to-do also while writing in it.
        #if os(iOS)
        .background { Button("") { model.closeEditor() }.keyboardShortcut(.escape, modifiers: []).opacity(0).accessibilityHidden(true) }
        #else
        .onKeyPress(.escape) { model.closeEditor(); return .handled }
        #endif
    }

    /// After Return
    private func close() {
        #if os(iOS)
        // Often from the on-screen keyboard, where a row that stays selected would look odd.
        withAnimation { model.collapse() }
        #else
        model.closeEditor()
        #endif
    }

    private func text(_ path: WritableKeyPath<Item, String>, _ name: String) -> Binding<String> {
        // The current text, not the one last drawn: Return right after a letter would put that one back.
        Binding(get: { (model.item(item.id) ?? item)[keyPath: path] }, set: { new in
            model.update([item.id], undo: "Typing", key: "\(item.id)-\(name)") { $0[keyPath: path] = new }
        })
    }

    private func checklist(_ lines: [Item]) -> some View {
        VStack(spacing: 0) {
            ForEach(lines) { line in
                HStack(spacing: 8) {
                    Button { model.update([line.id], undo: "Check") { $0.done.toggle() } } label: {
                        Image(systemName: line.done ? "checkmark" : "circle").textSize(Metrics.detail).foregroundStyle(.secondary).frame(width: 18, height: Metrics.rowHeight - 6)
                    }
                    .buttonStyle(.plain).accessibilityLabel(line.done ? "Uncheck \(line.title)" : "Check \(line.title)")
                    TextField("", text: Binding(get: { (model.item(line.id) ?? line).title }, set: { new in
                        model.update([line.id], undo: "Typing", key: "\(line.id)-title") { $0.title = new }
                    }))
                    .textFieldStyle(.plain).focused($focus, equals: .line(line.id))
                    .foregroundStyle(line.done ? .secondary : .primary)
                    .accessibilityLabel("Checklist item")
                    .onSubmit {
                        if line.title.isEmpty { model.trash([line.id]) } else { focusLine(model.addChecklistLine(to: item.id, after: line)) }
                    }
                    Button("Remove", systemImage: "xmark") { model.trash([line.id]) }
                        .buttonStyle(.plain).labelStyle(.iconOnly).textSize(Metrics.mark).foregroundStyle(.tertiary)
                        .opacity(hovered == line.id || focus == .line(line.id) ? 1 : 0)
                }
                .textSize(Metrics.notes).contentShape(Rectangle())
                .onHover { hovered = $0 ? line.id : hovered == line.id ? nil : hovered }
            }
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 5) {
            FactLine(item: item)
            if !item.tags.isEmpty {
                Button { model.panel = .tags([item.id]) } label: {
                    FactLabel(text: item.tags.compactMap { model.snapshot[$0]?.displayTitle }.joined(separator: ", "), symbol: "tag")
                }
                .buttonStyle(.plain).textSize(Metrics.notes)
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            Button { model.panel = .when([item.id]) } label: { IconLabel(title: "When", symbol: "calendar") }
            Button { model.panel = .tags([item.id]) } label: { IconLabel(title: "Tags", symbol: "tag") }
            Button { focusLine(model.addChecklistLine(to: item.id)) } label: { IconLabel(title: "Checklist", symbol: "checklist") }
            Button { model.panel = .deadline([item.id]) } label: { IconLabel(title: "Deadline", symbol: "flag") }
            Menu { TodoMenu(ids: [item.id]) } label: { IconLabel(title: "More", symbol: "ellipsis") }
                .menuStyle(.button).menuIndicator(.hidden).fixedSize()
        }
        .buttonStyle(.plain).foregroundStyle(.secondary)
        // The row stays as low as its icons.
        .padding(.vertical, -10).padding(.trailing, -8)
    }

    private func focusLine(_ id: String) {
        // The new line's field exists only after the next update.
        Task { focus = .line(id) }
    }
}

/// An icon that can be tapped in a space larger than itself. The three dots alone are too low to hit with a finger.
struct IconLabel: View {
    var title: String
    var symbol: String

    var body: some View {
        Label(title, systemImage: symbol).labelStyle(.iconOnly)
            .frame(width: 36, height: 40).contentShape(Rectangle())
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
        .textSize(Metrics.notes)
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
                fact("Someday", "archivebox", .secondary, .when([item.id]))
            } else if let start = item.startDate {
                let evening = model.snapshot.isEvening(item)
                let label = evening ? "This Evening" : start <= today ? "Today" : start.label(today: today)
                fact(label + (item.reminder.map { ", " + timeLabel($0) } ?? ""), evening ? "moon.fill" : start <= today ? "star.fill" : "calendar",
                     !evening && start <= today ? .yellow : .secondary, .when([item.id]))
            }
            if let deadline = item.deadline {
                fact("Deadline: \(deadline.label(today: today))", "flag", deadline <= today ? .red : .secondary, .deadline([item.id]))
            }
            if let rule = item.rule { fact(rule.summary, "repeat", .secondary, .repeating(item.id)) }
            if let source = item.source {
                FactLabel(text: "Added by \(source)", symbol: "sparkles").foregroundStyle(.secondary)
            }
        }
        .textSize(Metrics.notes)
    }

    private func fact(_ text: String, _ symbol: String, _ color: Color, _ panel: AppModel.Panel) -> some View {
        Button { model.panel = panel } label: {
            FactLabel(text: text, symbol: symbol, color: color)
        }
        .buttonStyle(.plain)
    }
}

/// A small icon and its text, lined up with the others in the editor.
struct FactLabel: View {
    var text: String
    var symbol: String
    var color = Color.secondary

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).imageScale(.small).foregroundStyle(color).frame(width: 16).accessibilityHidden(true)
            Text(text)
        }
    }
}
