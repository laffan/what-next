import Foundation

/// What a Things 3 database holds that this library does not have yet. Nothing is saved until the caller saves `items`.
///
/// Ids are derived from the ones in Things, so importing again, here or on another device, only adds what is new.
public struct ThingsImport: Sendable {
    public private(set) var items: [Item] = []
    /// Items that were left out because an earlier import added them
    public private(set) var alreadyHere = 0
    /// Titles whose repeat could not be carried over exactly
    public private(set) var simplified: [String] = []
    /// A lone file was chosen, so changes that Things keeps in a second file beside it may be missing
    public private(set) var mayMissRecent = false

    public var openTodos: Int { items.filter { $0.kind == .todo && $0.isOpen }.count }
    public var completedTodos: Int { items.filter { $0.kind == .todo && !$0.isOpen }.count }
    public func count(_ kind: Kind) -> Int { items.filter { $0.kind == kind }.count }

    public struct Failure: LocalizedError {
        public let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// - Parameter chosen: the "Things Database.thingsdatabase" folder, a folder around it, or the main.sqlite inside it
    public init(from chosen: URL, into library: Library, includeCompleted: Bool, today: Day = .today) throws {
        let source = try ThingsImport.locate(chosen)
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("things-import-\(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        // Work on a copy. Things may be running, and opening its database could change it.
        let copy = folder.appendingPathComponent("main.sqlite")
        try files.copyItem(at: source, to: copy)
        let log = URL(fileURLWithPath: source.path + "-wal")
        if source == chosen {
            mayMissRecent = (try? files.copyItem(at: log, to: URL(fileURLWithPath: copy.path + "-wal"))) == nil
        } else if files.fileExists(atPath: log.path) {
            try files.copyItem(at: log, to: URL(fileURLWithPath: copy.path + "-wal"))
        }
        let contents = try Contents(copy)
        try build(contents, library: library, includeCompleted: includeCompleted, today: today)
    }

    private static func locate(_ chosen: URL) throws -> URL {
        let files = FileManager.default
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: chosen.path, isDirectory: &isFolder) else { throw Failure("That file could not be opened.") }
        guard isFolder.boolValue else { return chosen }
        let name = "Things Database.thingsdatabase"
        var places = [chosen, chosen.appendingPathComponent(name)]
        let inside = (try? files.contentsOfDirectory(at: chosen, includingPropertiesForKeys: nil)) ?? []
        places += inside.filter { $0.lastPathComponent.hasPrefix("ThingsData-") }.map { $0.appendingPathComponent(name) }
        func changed(_ url: URL) -> Date { (try? files.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast }
        let found = places.map { $0.appendingPathComponent("main.sqlite") }.filter { files.fileExists(atPath: $0.path) }
        guard let newest = found.max(by: { changed($0) < changed($1) }) else {
            throw Failure("There is no Things database in that folder. Choose “\(name)”.")
        }
        return newest
    }

    // MARK: Converting

    private mutating func build(_ things: Contents, library: Library, includeCompleted: Bool, today: Day) throws {
        let here = Snapshot(try library.live(), today: today)
        let all = Dictionary(things.tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A to-do under a heading names only the heading.
        func project(of task: Task) -> String? { task.project ?? task.heading.flatMap { all[$0]?.project } }
        // Things does not mark the contents of a trashed project as trashed.
        let kept = things.tasks.filter { !$0.trashed && !(project(of: $0).flatMap { all[$0]?.trashed } ?? false) }

        // Things keeps a hidden template for everything that repeats and creates copies from it. Here one to-do
        // carries the rule, so the open copy takes it over. Without an open copy, the template becomes that to-do.
        var ids: [String: String] = [:]
        var rules: [String: RepeatRule] = [:]
        var hidden: Set<String> = []
        var templates: [String: Task] = [:]
        let copies = Dictionary(grouping: kept.filter { $0.template != nil && $0.rule == nil && $0.status == .open }, by: { $0.template! })
        for var template in kept {
            guard let data = template.rule else { continue }
            let (rule, offset, exact) = ThingsImport.rule(data, today: today)
            let copy = copies[template.id]?.max { ($0.startDate?.number ?? 0) < ($1.startDate?.number ?? 0) }
            // Projects cannot repeat here.
            if !exact || template.kind == .project { simplified.append(template.title) }
            if let copy {
                hidden.insert(template.id)
                guard template.kind == .todo else { continue }
                // Known by the template from now on, so the next copy Things makes is not imported as a second series.
                ids[copy.id] = Item.derivedID("things", template.id)
                rules[copy.id] = rule.map { ThingsImport.adjusted($0, offset: offset, start: copy.startDate) }
            } else {
                if !template.paused {
                    let start = template.next ?? today
                    template.startDate = start
                    if template.hasDeadline { template.deadline = start + -offset }
                }
                templates[template.id] = template
                if template.kind == .todo { rules[template.id] = rule.map { ThingsImport.adjusted($0, offset: offset, start: template.startDate) } }
            }
        }
        func newID(_ id: String) -> String { ids[id] ?? Item.derivedID("things", id) }

        let tasks = kept.map { templates[$0.id] ?? $0 }.filter { task in
            !hidden.contains(task.id) && !(project(of: task).map(hidden.contains) ?? false) && (includeCompleted || task.status == .open)
        }
        let projects = Set(tasks.filter { $0.kind == .project }.map(\.id))
        let headings = Dictionary(uniqueKeysWithValues: tasks.filter { heading in
            heading.kind == .heading && heading.status == .open && (heading.project.map(projects.contains) ?? false)
        }.map { ($0.id, $0) })

        var known: [String: String] = [:]
        for tag in here.tags { known[tag.title.lowercased()] = tag.id }
        var tagIDs: [String: String] = [:]
        var newTags: [Place] = []
        for tag in things.tags {
            if let id = known[tag.title.lowercased()] { tagIDs[tag.id] = id } else {
                tagIDs[tag.id] = newID(tag.id)
                newTags.append(tag)
            }
        }
        func tags(_ id: String) -> [String] { (things.tagsOf[id] ?? []).compactMap { tagIDs[$0] } }

        /// False for something an earlier import already added
        func isNew(_ id: String) throws -> Bool { try library.item(id) == nil }
        func add(_ item: Item) throws {
            if try isNew(item.id) { items.append(item) } else { alreadyHere += 1 }
        }

        for (n, tag) in newTags.enumerated() {
            var item = Item(.tag, id: newID(tag.id), title: tag.title)
            item.parent = tag.parent.flatMap { tagIDs[$0] }
            item.position = here.endPosition(.tag) + Double(n) * 1024
            try add(item)
        }
        for (n, area) in things.areas.enumerated() {
            var item = Item(.area, id: newID(area.id), title: area.title)
            item.tags = tags(area.id)
            item.position = here.endPosition(.area) + Double(n) * 1024
            try add(item)
        }
        for (n, heading) in headings.values.sorted(by: { ($0.index, $0.id) < ($1.index, $1.id) }).enumerated() {
            var item = Item(.heading, id: newID(heading.id), title: heading.title)
            item.project = newID(heading.project!)
            item.position = here.endPosition(.heading) + Double(n) * 1024
            try add(item)
        }

        let areas = Set(things.areas.map(\.id))
        let listed = tasks.filter { $0.kind != .heading }.sorted { ($0.index, $0.id) < ($1.index, $1.id) }
        let inToday = listed.sorted { ($0.todayIndex, $0.index, $0.id) < ($1.todayIndex, $1.index, $1.id) }
        let todayOrder = Dictionary(uniqueKeysWithValues: inToday.enumerated().map { ($1.id, Double($0)) })
        let (end, endToday) = (here.endPosition(.todo), here.endTodayPosition)
        for (n, task) in listed.enumerated() {
            var item = Item(task.kind, id: newID(task.id), title: task.title)
            item.notes = task.notes
            item.status = task.status
            item.created = task.created
            if task.status != .open { item.completed = task.stopped ?? task.created }
            item.tags = tags(task.id)
            if task.kind == .todo, let parent = project(of: task), projects.contains(parent) {
                item.project = newID(parent)
                if let heading = task.heading, headings[heading]?.project == parent { item.heading = newID(heading) }
            } else if let area = task.area, areas.contains(area) {
                item.area = newID(area)
            }
            if let start = task.startDate {
                item.start = .anytime
                item.startDate = start
                item.evening = task.evening
                item.reminder = task.reminder
            } else {
                item.start = task.start
            }
            if item.start == .inbox, task.kind == .project || item.project != nil || item.area != nil { item.start = .anytime }
            item.deadline = task.deadline
            item.rule = rules[task.id]
            item.position = end + Double(n) * 1024
            item.todayPosition = endToday + todayOrder[task.id]! * 1024
            guard try isNew(item.id) else {
                alreadyHere += 1
                continue
            }
            items.append(item)
            // Only with a new to-do: lines deleted here since an earlier import stay deleted.
            for (line, entry) in (things.checklists[task.id] ?? []).enumerated() {
                var check = Item(.checklist, id: Item.derivedID("things", entry.id), title: entry.title)
                check.todo = item.id
                check.done = entry.done
                check.position = Double(line + 1) * 1024
                items.append(check)
            }
        }
    }

    // MARK: Repeat rules

    /// Things stores a property list: `fu` is the unit, `fa` how many of them, `of` the days, `tp` 1 for after completion,
    /// `ts` how many days before the deadline it starts, `ed` an end date and `rc` a number of times.
    /// - Returns: `exact` is false when the rule says more than a RepeatRule can
    static func rule(_ data: Data, today: Day) -> (rule: RepeatRule?, offset: Int, exact: Bool) {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let unit = [16: RepeatRule.Unit.day, 256: .week, 8: .month, 4: .year][plist["fu"] as? Int ?? 0] else { return (nil, 0, false) }
        let offset = plist["ts"] as? Int ?? 0
        let days = plist["of"] as? [[String: Any]] ?? []
        var exact = (plist["rc"] as? Int ?? 0) == 0
        // Without an end date Things writes one in the year 4001.
        if let end = plist["ed"] as? Double, end < Double(Day(year: 4000, month: 1, day: 1).number) * 86400 {
            exact = false
            if Day(number: Int((end / 86400).rounded(.down))) < today { return (nil, offset, false) }
        }
        var rule = RepeatRule(unit: unit, every: min(plist["fa"] as? Int ?? 1, 999), mode: plist["tp"] as? Int == 1 ? .completion : .schedule)
        guard rule.mode == .schedule else { return (rule, offset, exact) }
        switch unit {
        case .day: break
        case .week:
            // Sunday is 0 in Things and 7 here.
            rule.weekdays = Set(days.compactMap { $0["wd"] as? Int }.filter { (0...6).contains($0) }.map { $0 == 0 ? 7 : $0 }).sorted()
        case .month, .year:
            // "The second Tuesday" has no counterpart here. It repeats on the date instead.
            if days.count > 1 || days.contains(where: { $0["wd"] != nil || $0["wdo"] != nil }) { exact = false }
            else if let day = days.first?["dy"] as? Int { rule.day = day < 0 ? 31 : min(day + 1, 31) }
        }
        return (rule, offset, exact)
    }

    /// Things counts from the deadline when there is one. What Next does so only without a start date.
    private static func adjusted(_ rule: RepeatRule, offset: Int, start: Day?) -> RepeatRule {
        guard offset != 0, let start else { return rule }
        var rule = rule
        rule.weekdays = rule.weekdays.map { (($0 - 1 + offset) % 7 + 7) % 7 + 1 }.sorted()
        if rule.day != nil { rule.day = start.components.day }
        return rule
    }

    // MARK: Reading

    private struct Task {
        var id: String
        var kind: Kind
        var status: Status
        var trashed: Bool
        var title: String
        var notes: String
        var start: Start
        var startDate: Day?
        var evening: Bool
        var reminder: String?
        var deadline: Day?
        /// Templates have a placeholder instead of a real deadline.
        var hasDeadline: Bool
        var index: Int
        var todayIndex: Int
        var area: String?
        var project: String?
        var heading: String?
        var created: Int
        var stopped: Int?
        var template: String?
        var rule: Data?
        var paused: Bool
        var next: Day?
    }

    /// An area or tag
    private struct Place {
        var id: String
        var title: String
        var parent: String?
    }

    private struct Contents {
        var tasks: [Task]
        var areas: [Place]
        var tags: [Place]
        /// Tags of each task and area
        var tagsOf: [String: [String]]
        var checklists: [String: [(id: String, title: String, done: Bool)]]

        init(_ url: URL) throws {
            let db: Database
            let columns: Set<String>
            do {
                db = try Database(url: url)
                // Things may have been writing while the file was copied.
                guard try db.run("PRAGMA quick_check", map: { $0.text(0) }) == ["ok"] else {
                    throw Failure("The Things database could not be read completely. Quit Things and try again.")
                }
                columns = Set(try db.run("PRAGMA table_info(TMTask)") { $0.text(1) })
            } catch is DatabaseError {
                throw Failure("That is not a Things database.")
            }
            guard !columns.isEmpty else { throw Failure("That is not a Things database.") }
            guard columns.isSuperset(of: ["startBucket", "reminderTime", "deadline", "heading", "rt1_recurrenceRule", "rt1_nextInstanceStartDate"]) else {
                throw Failure("This database is from a version of Things that What Next cannot read. Update Things, open it once, and try again.")
            }
            func optional(_ text: String) -> String? { text.isEmpty ? nil : text }
            func milliseconds(_ seconds: Double) -> Int { Int(seconds * 1000) }

            tasks = try db.run("""
                SELECT uuid, type, status, trashed, title, notes, start, startDate, startBucket, reminderTime, deadline, "index", todayIndex,
                       area, project, heading, creationDate, stopDate, rt1_repeatingTemplate, rt1_recurrenceRule, rt1_instanceCreationPaused,
                       rt1_nextInstanceStartDate
                FROM TMTask WHERE type IN (0, 1, 2)
                """) { row in
                let deadline = row.int(10)
                let time = row.int(9)
                return Task(
                    id: row.text(0), kind: [.todo, .project, .heading][row.int(1)],
                    status: row.int(2) == 3 ? .completed : row.int(2) == 2 ? .canceled : .open, trashed: row.int(3) != 0,
                    title: clipped(row.text(4), to: 4000), notes: clipped(row.text(5), to: 200_000),
                    start: row.int(6) == 0 ? .inbox : row.int(6) == 1 ? .anytime : .someday,
                    startDate: Contents.day(row.int(7)), evening: row.int(8) == 1,
                    reminder: time == 0 ? nil : String(format: "%02d:%02d", (time >> 26) & 31, (time >> 20) & 63),
                    deadline: Contents.day(deadline), hasDeadline: deadline != 0, index: row.int(11), todayIndex: row.int(12),
                    area: optional(row.text(13)), project: optional(row.text(14)), heading: optional(row.text(15)),
                    created: milliseconds(row.double(16)), stopped: row.double(17) == 0 ? nil : milliseconds(row.double(17)),
                    template: optional(row.text(18)), rule: row.data(19), paused: row.int(20) != 0, next: Contents.day(row.int(21)))
            }
            areas = try db.run("SELECT uuid, title FROM TMArea ORDER BY \"index\", uuid") {
                Place(id: $0.text(0), title: clipped($0.text(1), to: 4000))
            }
            tags = try db.run("SELECT uuid, title, parent FROM TMTag ORDER BY \"index\", uuid") {
                Place(id: $0.text(0), title: clipped($0.text(1), to: 4000), parent: optional($0.text(2)))
            }
            let links = try db.run("SELECT tasks, tags FROM TMTaskTag UNION ALL SELECT areas, tags FROM TMAreaTag") { ($0.text(0), $0.text(1)) }
            tagsOf = Dictionary(grouping: links, by: \.0).mapValues { $0.map(\.1) }
            let lines = try db.run("SELECT uuid, title, status, task FROM TMChecklistItem ORDER BY task, \"index\", uuid") {
                ($0.text(3), (id: $0.text(0), title: clipped($0.text(1), to: 4000), done: $0.int(2) != 0))
            }
            checklists = Dictionary(grouping: lines, by: \.0).mapValues { $0.map(\.1) }
        }

        /// Things packs a date into one number: the year, then 4 bits of month, 5 of day and 7 unused.
        static func day(_ packed: Int) -> Day? {
            let (year, month, day) = (packed >> 16, (packed >> 12) & 15, (packed >> 7) & 31)
            // The year 4001 marks a deadline that each copy of a repeating to-do fills in.
            guard (1...3999).contains(year), (1...12).contains(month), day >= 1, day <= Day.length(ofMonth: month, year: year) else { return nil }
            return Day(year: year, month: month, day: day)
        }
    }
}

/// The server refuses longer texts, and with them the whole item.
private func clipped(_ text: String, to bytes: Int) -> String {
    guard text.utf8.count > bytes else { return text }
    var used = 0
    return String(text.prefix { used += String($0).utf8.count; return used <= bytes })
}
