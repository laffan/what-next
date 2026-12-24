import AppIntents
import WhatNextCore

/// "Add a to-do in What Next" for Siri, Shortcuts and Spotlight.
struct AddTodoIntent: AppIntent {
    static let title: LocalizedStringResource = "Add To-Do"
    static let description: IntentDescription? = IntentDescription("Adds a to-do to What Next.")

    @Parameter(title: "Title", requestValueDialog: "What do you want to do?") var name: String
    @Parameter(title: "Notes") var notes: String?
    @Parameter(title: "When") var when: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$name)") { \.$notes; \.$when }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = AppModel.shared
        var item = model.snapshot.newTodo(in: .list(.inbox))
        item.title = name
        item.notes = notes ?? ""
        if let when { item.schedule(.on(Day(when))) }
        model.add(item)
        await model.syncAndWait()
        return .result(dialog: "Added “\(name)”.")
    }
}

struct WhatNextShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddTodoIntent(), phrases: ["Add a to-do in \(.applicationName)", "New to-do in \(.applicationName)"],
                    shortTitle: "Add To-Do", systemImageName: "plus")
    }
}
