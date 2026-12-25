import SwiftUI
import WhatNextCore

@main
struct WhatNextApp: App {
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var phase
    #if os(macOS)
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var delegate
    #endif

    var body: some Scene {
        #if os(macOS)
        Window("What Next", id: "main") { RootView().environment(model).frame(minWidth: 640, minHeight: 420) }
            .defaultSize(width: 980, height: 700)
            .commands { AppCommands(model: model) }
        Settings { SettingsView().environment(model).frame(width: 460, height: 480) }
        #else
        WindowGroup { RootView().environment(model) }
            .commands { AppCommands(model: model) }
            .backgroundTask(.appRefresh(BackgroundSync.identifier)) {
                await BackgroundSync.schedule()
                await AppModel.shared.syncAndWait()
            }
            .onChange(of: phase) { _, phase in
                if phase == .background { BackgroundSync.schedule() }
            }
        #endif
    }
}

#if os(iOS)
import BackgroundTasks

@MainActor
enum BackgroundSync {
    nonisolated static let identifier = "sync"

    /// iOS decides the actual time from how often the app is used.
    static func schedule() {
        guard AppModel.shared.connection != nil else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
#endif

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Environment(\.scenePhase) private var phase
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var width
    #endif

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar()
        } detail: {
            NavigationStack {
                if let destination = model.destination {
                    ListScreen(destination: destination).id(destination)
                } else {
                    Text("Choose a list").foregroundStyle(.secondary)
                }
            }
        }
        .sheet(item: $model.panel) { PanelView(panel: $0).environment(model) }
        .alert("Something went wrong", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.message ?? "")
        }
        .onOpenURL { model.open($0) }
        .onChange(of: undoManager, initial: true) { model.undoManager = undoManager }
        .onAppear {
            #if os(iOS)
            if width == .regular, model.destination == nil { model.destination = .list(.today) }
            #else
            if model.destination == nil { model.destination = .list(.today) }
            #endif
        }
        .task(id: phase) {
            guard phase == .active else { return }
            model.becameActive()
            await model.pollWhileActive()
        }
    }
}

struct AppCommands: Commands {
    var model: AppModel

    /// Nothing while a panel is open, so its shortcuts and text fields do not act on the list behind it
    private var ids: [String] { model.panel == nil ? model.targets : [] }

    private func item(_ title: String, _ key: KeyEquivalent, _ modifiers: EventModifiers = .command, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).keyboardShortcut(key, modifiers: modifiers).disabled(ids.isEmpty)
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New To-Do") { model.newTodo() }.keyboardShortcut("n")
            Button("New Project") { model.newProject() }.keyboardShortcut("n", modifiers: [.command, .option])
            Button("New Area") { model.newArea() }
            if case .project(let id)? = model.destination {
                Button("New Heading") { model.newHeading(in: id) }.keyboardShortcut("n", modifiers: [.command, .shift])
            }
            Divider()
            Button("Sync Now") { model.sync() }.disabled(model.connection == nil)
        }
        CommandGroup(after: .textEditing) {
            Button("Quick Find…") { model.panel = .quickFind }.keyboardShortcut("f")
        }
        CommandMenu("Items") {
            item("Mark as Completed", "k") { model.setStatus(.completed, of: ids) }
            item("Mark as Canceled", "k", [.command, .option]) { model.setStatus(.canceled, of: ids) }
            Divider()
            item("Today", "t") { model.schedule(ids, .on(model.snapshot.today)) }
            item("This Evening", "e") { model.schedule(ids, .evening(model.snapshot.today)) }
            item("Anytime", "r") { model.schedule(ids, .anytime) }
            item("Someday", "o") { model.schedule(ids, .someday) }
            item("When…", "s") { model.panel = .when(ids) }
            item("Deadline…", "d", [.command, .shift]) { model.panel = .deadline(ids) }
            Divider()
            item("Tags…", "t", [.command, .shift]) { model.panel = .tags(ids) }
            item("Move…", "m", [.command, .shift]) { model.panel = .move(ids) }
            item("Repeat…", "r", [.command, .shift]) { if let id = ids.first, ids.count == 1 { model.panel = .repeating(id) } }
            Divider()
            item("Duplicate", "d") { model.duplicate(ids) }
            // Not for an open to-do: there, ⌘⌫ deletes text.
            Button("Move to Trash") { model.trash(ids) }.keyboardShortcut(.delete).disabled(model.selection.isEmpty || ids.isEmpty)
        }
        CommandMenu("Go") {
            ForEach(Array(ListKind.allCases.enumerated()), id: \.element) { index, list in
                Button(list.title) { model.show(.list(list)) }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Divider()
            Button("Post-it") { model.panel = .postIt }.keyboardShortcut("8")
        }
    }
}
