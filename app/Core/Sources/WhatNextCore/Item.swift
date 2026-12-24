import Foundation

public enum Kind: String, Codable, Sendable, CaseIterable {
    case todo, project, heading, checklist, area, tag
}

public enum Status: String, Codable, Sendable { case open, completed, canceled }

public enum Start: String, Codable, Sendable { case inbox, anytime, someday }

/// Everything in the library: to-dos, projects, headings, checklist lines, areas and tags.
///
/// One type for all kinds keeps storage and sync generic. `fields` is the synced form.
public struct Item: Identifiable, Hashable, Sendable {
    public var id: String
    public var kind: Kind

    public var title = ""
    public var notes = ""
    public var status = Status.open
    public var start = Start.inbox
    public var startDate: Day?
    public var evening = false
    public var deadline: Day?
    /// 24-hour "HH:MM"
    public var reminder: String?
    public var tags: [String] = []
    public var area: String?
    public var project: String?
    public var heading: String?
    public var position = 0.0
    public var todayPosition = 0.0
    /// Milliseconds since 1970
    public var created = 0
    public var completed: Int?
    public var trashed = false
    public var rule: RepeatRule?
    /// The agent or tool that added this, if it was not the owner
    public var source: String?
    /// Checklist lines: the to-do they belong to, and whether they are ticked
    public var todo: String?
    public var done = false
    /// Tags: the enclosing tag
    public var parent: String?
    public var deleted = false
    /// Fields written by a newer version of the app
    var extra: [String: JSONValue] = [:]

    public init(_ kind: Kind, id: String = Item.newID(), title: String = "") {
        self.kind = kind
        self.id = id
        self.title = title
        if kind == .project { start = .anytime }
    }

    public static func newID() -> String { UUID().uuidString.lowercased() }

    public var isTask: Bool { kind == .todo || kind == .project }
    public var isOpen: Bool { status == .open }

    private static let names: [Kind: Set<String>] = {
        let task: Set = ["title", "notes", "status", "start", "startDate", "evening", "deadline", "reminder", "tags", "area",
                         "position", "todayPosition", "created", "completed", "trashed", "source", "deleted"]
        return [
            .todo: task.union(["project", "heading", "repeat"]),
            .project: task,
            .heading: ["title", "project", "position", "deleted"],
            .checklist: ["title", "done", "todo", "position", "deleted"],
            .area: ["title", "tags", "position", "deleted"],
            .tag: ["title", "parent", "position", "deleted"],
        ]
    }()

    public var fields: [String: JSONValue] {
        var all: [String: JSONValue] = [
            "title": .string(title), "notes": .string(notes), "status": .string(status.rawValue), "start": .string(start.rawValue),
            "startDate": .optional(startDate?.description), "evening": .bool(evening), "deadline": .optional(deadline?.description),
            "reminder": .optional(reminder), "tags": .array(tags.map(JSONValue.string)), "area": .optional(area),
            "project": .optional(project), "heading": .optional(heading), "position": .number(position),
            "todayPosition": .number(todayPosition), "created": .int(created), "completed": completed.map(JSONValue.int) ?? .null,
            "trashed": .bool(trashed), "repeat": rule?.json ?? .null, "source": .optional(source), "todo": .optional(todo),
            "done": .bool(done), "parent": .optional(parent), "deleted": .bool(deleted),
        ]
        let known = Item.names[kind]!
        all = all.filter { known.contains($0.key) }
        return all.merging(extra) { mine, _ in mine }
    }

    public init(kind: Kind, id: String, fields f: [String: JSONValue]) {
        self.init(kind, id: id)
        title = f["title"]?.string ?? ""
        notes = f["notes"]?.string ?? ""
        status = f["status"]?.string.flatMap(Status.init) ?? .open
        start = f["start"]?.string.flatMap(Start.init) ?? start
        startDate = f["startDate"]?.string.flatMap { Day($0) }
        evening = f["evening"]?.bool ?? false
        deadline = f["deadline"]?.string.flatMap { Day($0) }
        reminder = f["reminder"]?.string
        tags = f["tags"]?.strings ?? []
        area = f["area"]?.string
        project = f["project"]?.string
        heading = f["heading"]?.string
        position = f["position"]?.double ?? 0
        todayPosition = f["todayPosition"]?.double ?? 0
        created = f["created"]?.int ?? 0
        completed = f["completed"]?.int
        trashed = f["trashed"]?.bool ?? false
        rule = f["repeat"].flatMap(RepeatRule.init(json:))
        source = f["source"]?.string
        todo = f["todo"]?.string
        done = f["done"]?.bool ?? false
        parent = f["parent"]?.string
        deleted = f["deleted"]?.bool ?? false
        let known = Item.names[kind]!
        extra = f.filter { !known.contains($0.key) }
    }
}
