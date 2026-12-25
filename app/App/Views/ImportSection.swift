import SwiftUI
import UniformTypeIdentifiers
import WhatNextCore

/// Settings: bring in to-dos from Things. Shows what was found before anything is added.
struct ImportSection: View {
    @Environment(AppModel.self) private var model
    @State private var choosing = false
    @State private var reading = false
    @State private var includeCompleted = true
    @State private var found: ThingsImport?
    @State private var result: String?
    @State private var problem: String?

    var body: some View {
        Section {
            Toggle("Include Completed To-Dos", isOn: $includeCompleted).disabled(reading)
            Button(reading ? "Reading…" : "Import from Things…") { choosing = true }
                .disabled(reading)
                .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder, .package, .item], onCompletion: read)
                .fileDialogDefaultDirectory(thingsFolder)
                .alert("Import from Things?", isPresented: Binding(get: { found != nil }, set: { if !$0 { found = nil } }), presenting: found) { found in
                    Button("Import") { add(found) }
                    Button("Cancel", role: .cancel) {}
                } message: { Text(description(of: $0)) }
            if let result { Text(result).foregroundStyle(.secondary) }
            if let problem { Text(problem).foregroundStyle(.red) }
        } header: {
            Text("Import")
        } footer: {
            #if os(macOS)
            Text("Quit Things first. The window opens where Things keeps its data: choose that folder, or “ThingsData” inside it. Things is not changed, and its Trash is left out.")
            #else
            Text("Choose a copy of the “Things Database” folder from a Mac. With sync on, it is easier to import on the Mac. The Trash is left out.")
            #endif
        }
    }

    private var thingsFolder: URL? {
        #if os(macOS)
        // The sandbox gives the app a home folder of its own; Things is in the real one.
        guard let home = getpwuid(getuid())?.pointee.pw_dir else { return nil }
        return URL(filePath: String(cString: home)).appending(path: "Library/Group Containers/JLMPQHK86H.com.culturedcode.ThingsMac")
        #else
        return nil
        #endif
    }

    private func read(_ choice: Result<URL, Error>) {
        (result, problem) = (nil, nil)
        let url: URL
        switch choice {
        case .success(let chosen): url = chosen
        case .failure(let error):
            problem = error.localizedDescription
            return
        }
        reading = true
        let (library, includeCompleted) = (model.library, includeCompleted)
        Task {
            do {
                let things = try await Task.detached {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try ThingsImport(from: url, into: library, includeCompleted: includeCompleted)
                }.value
                if things.items.isEmpty { result = "Nothing new to import." } else { found = things }
            } catch {
                problem = error.localizedDescription
            }
            reading = false
        }
    }

    private func add(_ things: ThingsImport) {
        guard model.save(things.items, undo: "Import from Things") else {
            problem = "The import could not be saved, so nothing was added."
            return
        }
        result = "Imported \(contents(of: things))."
        if !things.simplified.isEmpty {
            result! += " Check how these repeat: \(things.simplified.formatted())."
        }
    }

    private func description(of things: ThingsImport) -> String {
        var text = "This adds \(contents(of: things))."
        if things.alreadyHere > 0 { text += " \(things.alreadyHere) already imported will be skipped." }
        if things.mayMissRecent { text += " Recent changes may be missing. To be sure, choose the folder instead of the file." }
        return text
    }

    private func contents(of things: ThingsImport) -> String {
        [(things.openTodos, "to-do"), (things.completedTodos, "completed to-do"), (things.count(.project), "project"),
         (things.count(.area), "area"), (things.count(.tag), "tag")]
            .filter { $0.0 > 0 }.map { "\($0.0.formatted()) \($0.1)\($0.0 == 1 ? "" : "s")" }.formatted()
    }
}
