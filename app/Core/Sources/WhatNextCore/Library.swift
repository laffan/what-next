import Foundation

/// One item's changed fields with the time each was written, as exchanged with the server.
public struct Change: Codable, Sendable, Equatable {
    public var id: String
    public var kind: String
    public var fields: [String: JSONValue]
    public var stamps: [String: Int]
}

/// The library on this device. Always complete, so the app works the same without a connection.
///
/// Every field remembers when it was last written and whether the server has it yet.
public final class Library: @unchecked Sendable {
    private let db: Database
    private let lock = NSRecursiveLock()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        db = try Database(url: url)
        try db.transaction {
            try db.run("""
                CREATE TABLE IF NOT EXISTS items (
                    id TEXT PRIMARY KEY, kind TEXT NOT NULL, fields TEXT NOT NULL, stamps TEXT NOT NULL,
                    dirty TEXT NOT NULL, state TEXT NOT NULL, completed INTEGER NOT NULL)
                """)
            try db.run("CREATE INDEX IF NOT EXISTS items_state ON items(state, completed)")
            try db.run("CREATE INDEX IF NOT EXISTS items_dirty ON items(id) WHERE dirty != '[]'")
            try db.run("CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)")
        }
    }

    // MARK: Reading

    /// Open, untrashed items and everything they are organised by.
    public func live() throws -> [Item] { try items("SELECT id, kind, fields FROM items WHERE state = 'live'") }

    public func item(_ id: String) throws -> Item? {
        try items("SELECT id, kind, fields FROM items WHERE id = ? AND state != 'deleted'", [.text(id)]).first
    }

    /// Completed and canceled items, most recent first.
    public func logbook(limit: Int = 300) throws -> [Item] {
        try items("SELECT id, kind, fields FROM items WHERE state = 'done' ORDER BY completed DESC LIMIT ?", [.int(limit)])
    }

    /// Completed to-dos of one project, for "Show logged items".
    public func logged(in project: String) throws -> [Item] {
        try items("SELECT id, kind, fields FROM items WHERE state = 'done' AND json_extract(fields, '$.project') = ? ORDER BY completed DESC",
                  [.text(project)])
    }

    public func trash() throws -> [Item] { try items("SELECT id, kind, fields FROM items WHERE state = 'trash' ORDER BY rowid DESC") }

    /// Everything that disappears for good when these items are deleted: to-dos of a project in any state,
    /// its headings, and checklists.
    public func contents(of items: [Item]) throws -> [Item] {
        var all = items
        for project in items where project.kind == .project {
            all += try self.items("""
                SELECT id, kind, fields FROM items WHERE state != 'deleted' AND kind IN ('todo', 'heading') AND json_extract(fields, '$.project') = ?
                """, [.text(project.id)]).filter { found in !items.contains { $0.id == found.id } }
        }
        for todo in all where todo.kind == .todo { all += try checklist(of: todo.id) }
        return all
    }

    /// Completed to-dos per project, for the progress circles.
    public func completedCounts() throws -> [String: Int] {
        try locked {
            let rows = try db.run("""
                SELECT json_extract(fields, '$.project') AS project, COUNT(*) FROM items
                WHERE state = 'done' AND kind = 'todo' AND project IS NOT NULL GROUP BY project
                """) { ($0.text(0), $0.int(1)) }
            return Dictionary(uniqueKeysWithValues: rows)
        }
    }

    public func searchCompleted(_ query: String, limit: Int = 30) throws -> [Item] {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return [] }
        let test = words.map { _ in "(json_extract(fields, '$.title') || ' ' || json_extract(fields, '$.notes')) LIKE ? ESCAPE '!'" }
        let patterns = words.map { word in
            "%" + word.replacingOccurrences(of: "!", with: "!!").replacingOccurrences(of: "%", with: "!%").replacingOccurrences(of: "_", with: "!_") + "%"
        }
        return try items("SELECT id, kind, fields FROM items WHERE state = 'done' AND \(test.joined(separator: " AND ")) ORDER BY completed DESC LIMIT ?",
                         patterns.map(Database.Value.text) + [.int(limit)])
    }

    /// The checklist stays with a to-do after it is completed, so it can be shown in the Logbook.
    public func checklist(of todo: String) throws -> [Item] {
        try items("SELECT id, kind, fields FROM items WHERE kind = 'checklist' AND state = 'live' AND json_extract(fields, '$.todo') = ?", [.text(todo)])
            .sorted { ($0.position, $0.id) < ($1.position, $1.id) }
    }

    /// Changes when another process, such as the widget, has written to the library.
    public func externalVersion() -> Int {
        locked { (try? db.run("PRAGMA data_version") { $0.int(0) }.first) ?? 0 }
    }

    private func items(_ sql: String, _ values: [Database.Value] = []) throws -> [Item] {
        try locked {
            try db.run(sql, values) { row -> Item? in
                guard let kind = Kind(rawValue: row.text(1)) else { return nil }
                return Item(kind: kind, id: row.text(0), fields: try decode(row.text(2)))
            }.compactMap { $0 }
        }
    }

    // MARK: Writing

    /// Save items, stamping only the fields that differ from what is stored.
    /// Returns the previous versions for `undo`; new items come back marked deleted.
    @discardableResult
    public func save(_ changed: [Item], now: Date = Date()) throws -> [Item] {
        try locked {
            try db.transaction {
                var previous: [Item] = []
                for item in changed {
                    let old = try record(item.id)
                    let oldItem = old.map { Item(kind: item.kind, id: item.id, fields: $0.fields) }
                    if let oldItem, !oldItem.deleted {
                        previous.append(oldItem)
                    } else {
                        var gone = item
                        gone.deleted = true
                        previous.append(gone)
                    }
                    let fields = item.fields
                    // A tombstone has lost its content, so bringing the item back writes every field again.
                    let before = oldItem.map { $0.deleted ? [:] : $0.fields } ?? [:]
                    let names = item.deleted ? ["deleted"] : fields.filter { before[$0.key] != $0.value }.map(\.key)
                    if names.isEmpty || (item.deleted && old == nil) { continue }
                    var record = old ?? Record(kind: item.kind.rawValue)
                    let ms = Int(now.timeIntervalSince1970 * 1000)
                    for name in names {
                        record.stamps[name] = max(ms, (record.stamps[name] ?? 0) + 1)
                        record.dirty.insert(name)
                    }
                    record.fields = item.deleted ? ["deleted": .bool(true)] : fields
                    try write(item.id, record)
                }
                return previous
            }
        }
    }

    /// Reverse a save, touching only the fields it changed, so edits that arrived since then stay.
    /// Returns the items as they are afterwards and what is needed to redo.
    public func undo(before: [Item], after: [Item]) throws -> (restored: [Item], redo: (before: [Item], after: [Item])) {
        try locked {
            var restored: [Item] = []
            for (old, new) in zip(before, after) {
                guard !old.deleted, !new.deleted, let current = try item(old.id) else {
                    restored.append(old)
                    continue
                }
                let (was, became) = (old.fields, new.fields)
                var fields = current.fields
                for (name, value) in was where became[name] != value { fields[name] = value }
                restored.append(Item(kind: old.kind, id: old.id, fields: fields))
            }
            let previous = try save(restored)
            return (restored, (previous, restored))
        }
    }

    // MARK: Sync

    public struct Position: Sendable, Equatable {
        public var epoch: String?
        public var cursor: Int
    }

    public var position: Position {
        locked { Position(epoch: meta("epoch"), cursor: meta("cursor").flatMap(Int.init) ?? 0) }
    }

    /// - Parameter bytes: where to stop, so that pictures do not add up to more than the server takes at once
    public func pendingChanges(limit: Int = 200, bytes: Int = 1_000_000) throws -> [Change] {
        try locked {
            var total = 0
            return try db.run("SELECT id, kind, fields, stamps, dirty FROM items WHERE dirty != '[]' LIMIT ?", [.int(limit)]) { row in
                let fields: [String: JSONValue] = try decode(row.text(2))
                let stamps: [String: Int] = try decode(row.text(3))
                let dirty: Set<String> = try decode(row.text(4))
                return Change(id: row.text(0), kind: row.text(1), fields: fields.filter { dirty.contains($0.key) },
                              stamps: stamps.filter { dirty.contains($0.key) && fields[$0.key] != nil })
            }.prefix { change in
                // One change always goes, whatever its size.
                defer { total += change.fields.values.reduce(0) { $0 + ($1.string?.utf8.count ?? 0) } }
                return total < bytes
            }
        }
    }

    /// Take in one server response: what we sent has arrived, and `incoming` is what others changed.
    /// Returns the ids whose content is now different.
    @discardableResult
    public func merge(sent: [Change], incoming: [Change], position: Position) throws -> [String] {
        try locked {
            try db.transaction {
                for change in sent {
                    guard var record = try record(change.id) else { continue }
                    // A field edited again while the request was on its way still has to be sent.
                    record.dirty = record.dirty.filter { record.stamps[$0] != change.stamps[$0] && record.fields[$0] != nil }
                    try write(change.id, record)
                }
                var changed: [String] = []
                for change in incoming {
                    var merged = Record(kind: change.kind, fields: change.fields, stamps: change.stamps)
                    let old = try record(change.id)
                    if let old {
                        for name in old.dirty where (old.stamps[name] ?? 0) > (change.stamps[name] ?? 0) {
                            merged.fields[name] = old.fields[name]
                            merged.stamps[name] = old.stamps[name]
                            merged.dirty.insert(name)
                        }
                    }
                    if merged.fields["deleted"] == .bool(true) {
                        merged.fields = ["deleted": .bool(true)]
                        merged.dirty.formIntersection(["deleted"])
                    }
                    if old?.fields != merged.fields { changed.append(change.id) }
                    try write(change.id, merged)
                }
                try setMeta("epoch", position.epoch)
                try setMeta("cursor", String(position.cursor))
                return changed
            }
        }
    }

    /// Offer everything again from the start: after signing in to another server, or when the server was restored.
    public func restartSync() throws {
        try locked {
            try db.transaction {
                let ids = try db.run("SELECT id FROM items") { $0.text(0) }
                for id in ids {
                    guard var record = try record(id) else { continue }
                    record.dirty = Set(record.fields.keys)
                    for name in record.dirty where record.stamps[name] == nil { record.stamps[name] = 0 }
                    try write(id, record)
                }
                try setMeta("epoch", nil)
                try setMeta("cursor", "0")
            }
        }
    }

    // MARK: Storage

    private struct Record {
        var kind: String
        var fields: [String: JSONValue] = [:]
        var stamps: [String: Int] = [:]
        var dirty: Set<String> = []
    }

    private func record(_ id: String) throws -> Record? {
        try db.run("SELECT kind, fields, stamps, dirty FROM items WHERE id = ?", [.text(id)]) { row in
            Record(kind: row.text(0), fields: try decode(row.text(1)), stamps: try decode(row.text(2)), dirty: try decode(row.text(3)))
        }.first
    }

    private func write(_ id: String, _ record: Record) throws {
        let f = record.fields
        let state = f["deleted"] == .bool(true) ? "deleted"
            : f["trashed"] == .bool(true) ? "trash"
            : (f["status"]?.string ?? "open") != "open" ? "done" : "live"
        try db.run("INSERT OR REPLACE INTO items (id, kind, fields, stamps, dirty, state, completed) VALUES (?, ?, ?, ?, ?, ?, ?)", [
            .text(id), .text(record.kind), .text(try encode(record.fields)), .text(try encode(record.stamps)),
            .text(try encode(record.dirty.sorted())), .text(state), .int(f["completed"]?.int ?? 0),
        ])
    }

    private func meta(_ key: String) -> String? {
        try? db.run("SELECT value FROM meta WHERE key = ?", [.text(key)]) { $0.text(0) }.first
    }

    private func setMeta(_ key: String, _ value: String?) throws {
        if let value {
            try db.run("INSERT OR REPLACE INTO meta VALUES (?, ?)", [.text(key), .text(value)])
        } else {
            try db.run("DELETE FROM meta WHERE key = ?", [.text(key)])
        }
    }

    private func encode<T: Encodable>(_ value: T) throws -> String { String(decoding: try encoder.encode(value), as: UTF8.self) }
    private func decode<T: Decodable>(_ text: String) throws -> T { try decoder.decode(T.self, from: Data(text.utf8)) }

    private func locked<T>(_ work: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try work()
    }
}
