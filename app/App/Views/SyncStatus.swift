import SwiftUI

/// Sync status beside the buttons in the upper right. It has no background of its own, so it does not look like one of them.
struct SyncToolbarItem: ToolbarContent {
    var placement: ToolbarItemPlacement

    var body: some ToolbarContent {
        if #available(iOS 26, macOS 26, *) {
            ToolbarItem(placement: placement) { SyncStatus() }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement) { SyncStatus() }
        }
    }
}

/// An arrow that turns during a sync, a warning after a failed one, and otherwise nothing.
private struct SyncStatus: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// When the arrow began to turn, or nil while it is hidden
    @State private var started: Date?

    private let turn = 1.2
    private var syncing: Bool { model.syncState == .syncing }

    var body: some View {
        // Always the same size, so the buttons beside it stay where they are.
        ZStack {
            TimelineView(.animation(paused: started == nil || reduceMotion)) { time in
                let turns = started.map { max(time.date.timeIntervalSince($0), 0) / turn } ?? 0
                Image(systemName: "arrow.triangle.2.circlepath").rotationEffect(.degrees(reduceMotion ? 0 : turns * 360))
            }
            .opacity(started == nil ? 0 : 1)
            .accessibilityLabel("Syncing").accessibilityHidden(started == nil).help(started == nil ? "" : "Syncing…")
            if started == nil, case .failed(let reason) = model.syncState {
                Button { model.message = reason } label: { Image(systemName: "exclamationmark.icloud") }
                    .buttonStyle(.plain).help(reason).accessibilityLabel("Sync problem").transition(.opacity)
            }
        }
        .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
        .frame(width: 24, height: 24)
        .animation(.easeInOut(duration: 0.3), value: started == nil)
        .task(id: syncing) {
            if syncing {
                started = started ?? .now
            } else if let began = started {
                // Most syncs take a moment. The turn is always finished, so that they do not flicker.
                let turns = Date.now.timeIntervalSince(began) / turn
                try? await Task.sleep(for: .seconds((max(turns, 0.01).rounded(.up) - turns) * turn))
                if !Task.isCancelled { started = nil }
            }
        }
    }
}
