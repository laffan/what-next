import SwiftUI
import WhatNextCore
import WidgetKit

/// The post-it on the Home Screen or desktop. Tapping it opens the editor.
struct PostItWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "post-it", provider: PostItProvider()) { entry in
            PostItMarks(marks: entry.marks)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .widgetURL(URL(string: "whatnext://post-it"))
                .containerBackground(for: .widget) { PaperColor() }
        }
        .configurationDisplayName("Post-it")
        .description("Your post-it. Tap it to draw or write.")
        .supportedFamilies([.systemSmall, .systemLarge]) // The square ones
        .contentMarginsDisabled()
    }
}

struct PostItEntry: TimelineEntry {
    var date: Date
    var marks: [PostItMark]

    static let sample = PostItEntry(date: .now, marks: [
        PostItMark(.text("Call Sam", room: 850, .init(x: 110, y: 130)), position: 1),
        PostItMark(.ink(stride(from: 0.0, through: 1, by: 0.1).map { InkPoint(x: 110 + 360 * $0, y: 250 + 12 * sin($0 * 9), width: 14) }), position: 2),
        PostItMark(.text("Buy lemons 🍋", room: 850, .init(x: 110, y: 400)), position: 3),
    ])
}

struct PostItProvider: TimelineProvider {
    func placeholder(in context: Context) -> PostItEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (PostItEntry) -> Void) {
        completion(context.isPreview ? .sample : current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PostItEntry>) -> Void) {
        Task {
            // Pick up what was drawn or written on another device.
            if let connection = SharedContainer.connection, let library = try? SharedContainer.openLibrary() {
                _ = try? await SyncClient(library: library).sync(connection)
            }
            completion(Timeline(entries: [current()], policy: .after(.now.addingTimeInterval(45 * 60))))
        }
    }

    private func current() -> PostItEntry {
        PostItEntry(date: .now, marks: Snapshot((try? SharedContainer.openLibrary().live()) ?? []).postIt)
    }
}
