import SwiftUI
import WhatNextCore

/// A to-do opened in place: title, notes, checklist, and buttons for everything else.
/// Every keystroke goes to the model, so nothing is lost when the row closes.
struct TodoEditor: View {
    var item: Item
    @Environment(AppModel.self) private var model
    @Environment(\.openCard) private var card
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
                    .onChange(of: item.title) { old, new in if ended(item, old, new) { close() } }
                    .onSubmit { close() }
                NotesField(text: text(\.notes, "notes")) { model.closeEditor() }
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
        .background { if let card { CardArea(card: card).padding(.horizontal, -Metrics.bleed).accessibilityHidden(true) } }
        .onAppear { if item.title.isEmpty { focus = .title } }
        .onChange(of: focus) { _, new in
            // Keys that move to-dos move this instead.
            if case .line(let id)? = new { model.line = id } else { model.line = nil }
        }
        .onChange(of: model.line) { _, id in
            // Set by ↑ and ↓
            if let id, focus != .line(id) { focus = .line(id) }
        }
        #if os(macOS)
        // Escape closes the to-do also while writing in it. On iOS the list has a button for that.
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

    /// Return ends a title instead of adding a line to it.
    /// - Returns: whether it was pressed
    private func ended(_ item: Item, _ old: String, _ new: String) -> Bool {
        guard new.contains(where: \.isNewline) else { return false }
        let entered = OneLine(new, was: old)
        model.update([item.id], undo: "Typing", key: "\(item.id)-title") { $0.title = entered.text }
        return entered.isReturn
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
                // The marks stay beside the first line of a long text.
                HStack(alignment: .top, spacing: 8) {
                    LineCheck(line: line) { model.update([line.id], undo: "Check") { $0.done.toggle() } }
                    TextField("", text: Binding(get: { (model.item(line.id) ?? line).title }, set: { new in
                        model.update([line.id], undo: "Typing", key: "\(line.id)-title") { $0.title = new }
                    }), axis: .vertical)
                    .textFieldStyle(.plain).focused($focus, equals: .line(line.id))
                    .foregroundStyle(line.done ? .secondary : Color.quiet)
                    .accessibilityLabel("Checklist item")
                    .onChange(of: line.title) { old, new in if focus == .line(line.id), ended(line, old, new) { next(after: line) } }
                    // With a line break in the text, the change above has it.
                    .onSubmit { if model.item(line.id)?.title.contains(where: \.isNewline) != true { next(after: line) } }
                    .padding(.vertical, Metrics.linePadding)
                    Button { model.trash([line.id]) } label: {
                        Text(" ").frame(width: 16).padding(.vertical, Metrics.linePadding)
                            .overlay { Image(systemName: "xmark").textSize(Metrics.mark).foregroundStyle(.tertiary) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Remove")
                    .opacity(hovered == line.id || focus == .line(line.id) ? 1 : 0)
                }
                .textSize(Metrics.notes).contentShape(Rectangle())
                .onHover { hovered = $0 ? line.id : hovered == line.id ? nil : hovered }
            }
        }
    }

    /// Return adds an item below this one, or removes this one if it is empty.
    private func next(after line: Item) {
        let isEmpty = (model.item(line.id) ?? line).title.isEmpty
        if isEmpty { model.trash([line.id]) } else { focusLine(model.addChecklistLine(to: item.id, after: line)) }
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

/// The circle that ticks a checklist item, on the first line of its text
private struct LineCheck: View {
    var line: Item
    var action: () -> Void
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Text(" ").frame(width: 18).padding(.vertical, Metrics.linePadding)
                .overlay {
                    Image(systemName: line.done ? "checkmark" : "circle").textSize(Metrics.detail)
                        .foregroundStyle(line.done ? .secondary : Color.outline(hovered: hovered, scheme))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .accessibilityLabel(line.done ? "Uncheck \(line.title)" : "Check \(line.title)")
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
