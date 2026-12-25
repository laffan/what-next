import AppIntents
import SwiftUI
import WhatNextCore
import WidgetKit

@main
struct WhatNextWidgets: WidgetBundle {
    var body: some Widget {
        ListWidget()
        PostItWidget()
    }
}

struct ListWidget: Widget {
    private var families: [WidgetFamily] {
        #if os(iOS)
        [.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline]
        #else
        [.systemSmall, .systemMedium, .systemLarge]
        #endif
    }

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "list", intent: ChooseListIntent.self, provider: Provider()) { entry in
            ListWidgetView(entry: entry).containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("List")
        .description("To-dos from Today or any other list, project or area.")
        .supportedFamilies(families)
    }
}

// MARK: Choosing a list

struct ChooseListIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose List"
    @Parameter(title: "List") var list: ListChoice?
}

struct ListChoice: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "List"
    static let defaultQuery = Query()
    static let today = ListChoice(id: "today", title: "Today")

    /// The name of a built-in list, or the id of a project or area
    var id: String
    var title: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }

    struct Query: EntityQuery {
        private func all() -> [ListChoice] {
            let lists = [ListKind.today, .inbox, .upcoming, .anytime, .someday].map { ListChoice(id: $0.rawValue, title: $0.rawValue.capitalized) }
            let places = (try? SharedContainer.openLibrary().live()).map { Snapshot($0).sidebar } ?? []
            return lists + places.map { ListChoice(id: $0.id, title: $0.title) }
        }

        func entities(for identifiers: [String]) async throws -> [ListChoice] { all().filter { identifiers.contains($0.id) } }
        func suggestedEntities() async throws -> [ListChoice] { all() }
        func defaultResult() async -> ListChoice? { .today }
    }
}

// MARK: Content

struct Entry: TimelineEntry {
    var date: Date
    var title: String
    var link: URL
    var items: [Item]
    /// Containers of the items, for the second line
    var places: [String: String] = [:]

    static let sample = Entry(date: .now, title: "Today", link: URL(string: "whatnext://show?list=today")!, items: ["Water the plants", "Call the dentist", "Finish chapter 3"].map {
        Item(.todo, title: $0)
    })
}

struct Provider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry { .sample }

    func snapshot(for configuration: ChooseListIntent, in context: Context) async -> Entry {
        context.isPreview ? .sample : entry(for: configuration, day: .today)
    }

    func timeline(for configuration: ChooseListIntent, in context: Context) async -> Timeline<Entry> {
        // Pick up what agents added while the app was closed. Without a connection, what is on this device is shown.
        if let connection = SharedContainer.connection, let library = try? SharedContainer.openLibrary() {
            _ = try? await SyncClient(library: library).sync(connection)
        }
        let today = Day.today
        var tomorrow = entry(for: configuration, day: today + 1)
        tomorrow.date = (today + 1).date()
        return Timeline(entries: [entry(for: configuration, day: today), tomorrow], policy: .after(.now.addingTimeInterval(45 * 60)))
    }

    private func entry(for configuration: ChooseListIntent, day: Day) -> Entry {
        let choice = configuration.list ?? .today
        let snapshot = Snapshot((try? SharedContainer.openLibrary().live()) ?? [], today: day)
        let destination: Destination
        let link: String
        if let list = ListKind(rawValue: choice.id) {
            (destination, link) = (.list(list), "whatnext://show?list=\(choice.id)")
        } else {
            (destination, link) = (snapshot[choice.id]?.kind == .area ? .area(choice.id) : .project(choice.id), "whatnext://show?id=\(choice.id)")
        }
        let items = snapshot.rows(for: destination).compactMap(\.item)
        let places = Dictionary(items.compactMap { item in (snapshot[item.project] ?? snapshot[item.area]).map { (item.id, $0.title) } }) { a, _ in a }
        return Entry(date: .now, title: snapshot[choice.id]?.title ?? choice.title, link: URL(string: link)!, items: items, places: places)
    }
}

struct ListWidgetView: View {
    var entry: Entry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        #if os(iOS)
        case .accessoryInline: Text(entry.items.first?.title ?? "\(entry.title): nothing left")
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "star.fill").font(.caption2)
                    Text("\(entry.items.count)").font(.title3.bold())
                }
            }
            .widgetURL(entry.link)
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                if entry.items.isEmpty { Text(entry.title).bold(); Text("Nothing left") }
                ForEach(entry.items.prefix(3)) { Text($0.title).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(entry.link)
        #endif
        default: list
        }
    }

    private var list: some View {
        let limit = family == .systemLarge ? 10 : 3
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Link(destination: entry.link) { Text(entry.title).font(.headline) }
                Spacer()
                Text("\(entry.items.count)").font(.subheadline).foregroundStyle(.secondary)
                if family != .systemSmall {
                    Link(destination: URL(string: "whatnext://add")!) { Image(systemName: "plus.circle.fill").font(.title3) }.accessibilityLabel("New To-Do")
                }
            }
            if entry.items.isEmpty { Text("Nothing left").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(entry.items.prefix(limit)) { item in
                HStack(spacing: 8) {
                    if item.kind == .todo {
                        Button(intent: CompleteTodoIntent(id: item.id)) {
                            RoundedRectangle(cornerRadius: 3.5).strokeBorder(.secondary, lineWidth: 1.2).frame(width: 15, height: 15)
                        }
                        .buttonStyle(.plain).accessibilityLabel("Complete \(item.title)")
                    } else {
                        Circle().strokeBorder(Color.accentColor, lineWidth: 1.2).frame(width: 15, height: 15)
                    }
                    Link(destination: URL(string: "whatnext://show?id=\(item.id)")!) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.title.isEmpty ? "New To-Do" : item.title).font(.subheadline).lineLimit(1)
                            if family == .systemLarge, let place = entry.places[item.id] { Text(place).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .widgetURL(entry.link)
    }
}

/// Ticks a to-do from the widget, without opening the app.
struct CompleteTodoIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete To-Do"
    static let isDiscoverable = false

    @Parameter(title: "To-Do") var id: String

    init() {}
    init(id: String) { self.id = id }

    func perform() async throws -> some IntentResult {
        let library = try SharedContainer.openLibrary()
        if let item = try library.item(id) {
            try library.save(Snapshot(library.live()).settingStatus(.completed, of: item, lookup: { try? library.item($0) }))
        }
        if let connection = SharedContainer.connection { _ = try? await SyncClient(library: library).sync(connection) }
        return .result()
    }
}
