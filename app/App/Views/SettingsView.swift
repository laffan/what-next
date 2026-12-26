import EventKit
import SwiftUI
import WhatNextCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var password = ""
    @State private var problem: String?
    @State private var working = false
    #if os(macOS)
    @AppStorage(QuickEntry.settingKey) private var quickEntry = true
    @AppStorage(MenuBar.settingKey) private var showsNext = false
    #endif

    var body: some View {
        Form {
            Section {
                if let connection = model.connection {
                    LabeledContent("Server", value: connection.url.host() ?? connection.url.absoluteString)
                    LabeledContent("Status") { status }
                    Button("Sync Now") { model.sync() }.disabled(model.syncState == .syncing)
                    Button("Sign Out", role: .destructive) { Task { await model.signOut() } }
                } else {
                    TextField("Server", text: $address, prompt: Text("todo.example.com"))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never).keyboardType(.URL)
                        #endif
                    SecureField("Password", text: $password).onSubmit(signIn)
                    Button(working ? "Signing In…" : "Sign In", action: signIn).disabled(working || address.isEmpty || password.isEmpty)
                    if let problem { Text(problem).foregroundStyle(.red) }
                }
            } header: {
                Text("Sync")
            } footer: {
                Text(model.connection == nil
                    ? "Everything works without a server. Signing in keeps your devices together and lets agents add to-dos."
                    : "Signing out keeps your to-dos on this device.")
            }
            Section {
                calendars
            } header: {
                Text("Calendars")
            } footer: {
                Text("Events appear in Today and Upcoming. They are read on this device and never sent to your server.")
            }
            ImportSection()
            #if os(macOS)
            Section {
                Toggle("Show the next to-do from Today", isOn: $showsNext).onChange(of: showsNext) { MenuBar.shared.showNext() }
            } header: {
                Text("Menu Bar")
            } footer: {
                Text("What Next stays in the menu bar after its window closes. The next to-do appears beside its icon.")
            }
            Section("Quick Entry") {
                Toggle("Open from any app with ⌃Space", isOn: $quickEntry).onChange(of: quickEntry) { QuickEntry.shared.updateHotKey() }
            }
            #endif
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var status: some View {
        switch model.syncState {
        case .off: Text("Off")
        case .syncing: Text("Syncing…")
        case .idle(let date): Text(date.map { "Synced \($0.formatted(date: .omitted, time: .shortened))" } ?? "Ready")
        case .failed(let reason): Text(reason).foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private var calendars: some View {
        @Bindable var calendar = model.calendar
        if calendar.access == .denied || calendar.access == .restricted || calendar.access == .writeOnly {
            Text("Calendar access is off. Allow full access for What Next in the system's Privacy settings.").foregroundStyle(.secondary)
        } else if !calendar.isEnabled || calendar.access != .fullAccess {
            Button("Show Calendar Events") { Task { await calendar.enable() } }
        } else {
            Toggle("Show Calendar Events", isOn: $calendar.isEnabled)
            ForEach(calendar.calendars, id: \.calendarIdentifier) { source in
                Toggle(isOn: Binding(get: { calendar.isShown(source) }, set: { calendar.setShown(source, $0) })) {
                    Label { Text(source.title) } icon: { Image(systemName: "circle.fill").foregroundStyle(Color(cgColor: source.cgColor)) }
                }
            }
        }
    }

    private func signIn() {
        guard !working else { return }
        working = true
        problem = nil
        Task {
            do {
                try await model.signIn(address: address, password: password)
                password = ""
            } catch {
                problem = error.localizedDescription
            }
            working = false
        }
    }
}
