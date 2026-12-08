import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// A tiny SQLite wrapper. All access goes through one serial queue, so it is safe to
/// call from anywhere.
final class Database: @unchecked Sendable {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "dev.oknice.woofstack.db")

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw NSError(domain: "WoofStack.DB", code: 1, userInfo: [NSLocalizedDescriptionKey: "Can't open the library database."])
        }
        exec("PRAGMA journal_mode=WAL")
        exec("PRAGMA synchronous=NORMAL")
        migrate()
    }

    deinit { sqlite3_close(db) }

    private func migrate() {
        exec("""
        CREATE TABLE IF NOT EXISTS shots (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          path TEXT UNIQUE NOT NULL,
          originalName TEXT NOT NULL,
          created REAL, added REAL,
          width INTEGER, height INTEGER, bytes INTEGER, dhash INTEGER,
          app TEXT, bundleID TEXT, category TEXT, title TEXT, text TEXT,
          boxes TEXT, labels TEXT, tags TEXT, autoTags TEXT, links TEXT,
          favorite INTEGER, sensitive INTEGER, status INTEGER, version INTEGER,
          note TEXT, renamed INTEGER
        )
        """)
        exec("""
        CREATE TABLE IF NOT EXISTS history (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          batch TEXT NOT NULL, shotID INTEGER, fromPath TEXT, toPath TEXT, at REAL
        )
        """)
        exec("CREATE INDEX IF NOT EXISTS history_batch ON history(batch)")
        exec("ALTER TABLE shots ADD COLUMN learned TEXT")   // v2; fails harmlessly when present
        exec("ALTER TABLE shots ADD COLUMN sensitiveSet INTEGER")   // v3: 0 detected, 1 sensitive, 2 not
    }

    @discardableResult
    func exec(_ sql: String) -> Bool {
        queue.sync { sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK }
    }

    // MARK: Shots

    private static let columns = "id,path,originalName,created,added,width,height,bytes,dhash,app,bundleID,category,title,text,boxes,labels,tags,autoTags,links,favorite,sensitive,status,version,note,renamed,learned,sensitiveSet"

    func allShots() -> [Shot] {
        queue.sync {
            var out: [Shot] = []
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT \(Self.columns) FROM shots", -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW { out.append(Self.read(stmt)) }
            return out
        }
    }

    /// Updates off the caller's thread (writes are ordered on the DB queue).
    func saveAsync(_ s: Shot) {
        precondition(s.id != 0)
        queue.async { _ = self.saveLocked(s) }
    }

    /// Inserts or updates by id (0 = insert). Returns the row id.
    @discardableResult
    func save(_ s: Shot) -> Int64 { queue.sync { saveLocked(s) } }

    private func saveLocked(_ s: Shot) -> Int64 {
        do {
            let sql: String
            if s.id == 0 {
                sql = "INSERT OR IGNORE INTO shots (\(Self.columns.dropFirst(3))) VALUES (\(Array(repeating: "?", count: 26).joined(separator: ",")))"
            } else {
                let sets = Self.columns.split(separator: ",").dropFirst().map { "\($0)=?" }.joined(separator: ",")
                sql = "UPDATE shots SET \(sets) WHERE id=?"
            }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return s.id }
            defer { sqlite3_finalize(stmt) }
            Self.bind(s, stmt)
            if s.id != 0 { sqlite3_bind_int64(stmt, 27, s.id) }
            guard sqlite3_step(stmt) == SQLITE_DONE else { return s.id }
            if s.id == 0 {
                if sqlite3_changes(db) == 0 { return id(forPath: s.path) ?? 0 }
                return sqlite3_last_insert_rowid(db)
            }
            return s.id
        }
    }

    private func id(forPath path: String) -> Int64? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id FROM shots WHERE path=?", -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, path, -1, SQLITE_TRANSIENT)
        return sqlite3_step(stmt) == SQLITE_ROW ? sqlite3_column_int64(stmt, 0) : nil
    }

    /// Puts a deleted shot back under its old id (undoing a trash), off the caller's thread.
    func restoreAsync(_ s: Shot) {
        precondition(s.id != 0)
        queue.async {
            let sql = "INSERT OR REPLACE INTO shots (\(Self.columns.dropFirst(3)),id) VALUES (\(Array(repeating: "?", count: 27).joined(separator: ",")))"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            Self.bind(s, stmt)
            sqlite3_bind_int64(stmt, 27, s.id)
            _ = sqlite3_step(stmt)
        }
    }

    func delete(ids: [Int64]) {
        guard !ids.isEmpty else { return }
        exec("DELETE FROM shots WHERE id IN (\(ids.map(String.init).joined(separator: ",")))")
    }

    func deleteAll() { exec("DELETE FROM shots; DELETE FROM history;") }

    // MARK: History (undo)

    struct Move { var shotID: Int64; var from: String; var to: String }

    func record(batch: String, moves: [Move]) {
        queue.sync {
            sqlite3_exec(db, "BEGIN", nil, nil, nil)
            for m in moves {
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "INSERT INTO history (batch,shotID,fromPath,toPath,at) VALUES (?,?,?,?,?)", -1, &stmt, nil) == SQLITE_OK {
                    sqlite3_bind_text(stmt, 1, batch, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_int64(stmt, 2, m.shotID)
                    sqlite3_bind_text(stmt, 3, m.from, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_text(stmt, 4, m.to, -1, SQLITE_TRANSIENT)
                    sqlite3_bind_double(stmt, 5, Date().timeIntervalSince1970)
                    sqlite3_step(stmt)
                }
                sqlite3_finalize(stmt)
            }
            sqlite3_exec(db, "COMMIT", nil, nil, nil)
        }
    }

    /// The most recent batch of moves, newest first.
    func lastBatch() -> (String, [Move])? {
        queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT batch FROM history ORDER BY id DESC LIMIT 1", -1, &stmt, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) else { return nil }
            let batch = String(cString: c)
            return (batch, movesLocked(batch))
        }
    }

    private func movesLocked(_ batch: String) -> [Move] {
        var stmt: OpaquePointer?
        var out: [Move] = []
        guard sqlite3_prepare_v2(db, "SELECT shotID,fromPath,toPath FROM history WHERE batch=? ORDER BY id DESC", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, batch, -1, SQLITE_TRANSIENT)
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(Move(shotID: sqlite3_column_int64(stmt, 0), from: Self.text(stmt, 1), to: Self.text(stmt, 2)))
        }
        return out
    }

    func forget(batch: String) {
        queue.sync {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM history WHERE batch=?", -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, batch, -1, SQLITE_TRANSIENT)
                sqlite3_step(stmt)
            }
            sqlite3_finalize(stmt)
        }
    }

    // MARK: Row mapping

    private static func text(_ stmt: OpaquePointer?, _ i: Int32) -> String {
        guard let c = sqlite3_column_text(stmt, i) else { return "" }
        return String(cString: c)
    }

    private static func json<T: Decodable>(_ stmt: OpaquePointer?, _ i: Int32, _ fallback: T) -> T {
        let s = text(stmt, i)
        guard !s.isEmpty, let d = s.data(using: .utf8) else { return fallback }
        return (try? JSONDecoder().decode(T.self, from: d)) ?? fallback
    }

    private static func encode<T: Encodable>(_ v: T) -> String {
        (try? String(data: JSONEncoder().encode(v), encoding: .utf8) ?? "") ?? ""
    }

    private static func read(_ st: OpaquePointer?) -> Shot {
        var s = Shot(path: text(st, 1), originalName: text(st, 2),
                     created: Date(timeIntervalSince1970: sqlite3_column_double(st, 3)))
        s.id = sqlite3_column_int64(st, 0)
        s.added = Date(timeIntervalSince1970: sqlite3_column_double(st, 4))
        s.width = Int(sqlite3_column_int64(st, 5))
        s.height = Int(sqlite3_column_int64(st, 6))
        s.bytes = sqlite3_column_int64(st, 7)
        s.dhash = UInt64(bitPattern: sqlite3_column_int64(st, 8))
        s.app = text(st, 9)
        s.bundleID = text(st, 10)
        s.category = ShotCategory(rawValue: text(st, 11)) ?? .other
        s.title = text(st, 12)
        s.text = text(st, 13)
        s.boxes = json(st, 14, [TextBox]())
        s.labels = json(st, 15, [String]())
        s.tags = json(st, 16, [String]())
        s.autoTags = json(st, 17, [String]())
        s.links = json(st, 18, [String]())
        s.favorite = sqlite3_column_int(st, 19) != 0
        s.sensitive = sqlite3_column_int(st, 20) != 0
        s.status = ShotStatus(rawValue: Int(sqlite3_column_int(st, 21))) ?? .pending
        s.version = Int(sqlite3_column_int(st, 22))
        s.note = text(st, 23)
        s.renamed = sqlite3_column_int(st, 24) != 0
        s.learned = json(st, 25, [String]())
        switch sqlite3_column_int(st, 26) { case 1: s.sensitiveChoice = true; case 2: s.sensitiveChoice = false; default: break }
        s.rebuildSearchBlob()
        return s
    }

    private static func bind(_ s: Shot, _ st: OpaquePointer?) {
        func t(_ i: Int32, _ v: String) { sqlite3_bind_text(st, i, v, -1, SQLITE_TRANSIENT) }
        t(1, s.path); t(2, s.originalName)
        sqlite3_bind_double(st, 3, s.created.timeIntervalSince1970)
        sqlite3_bind_double(st, 4, s.added.timeIntervalSince1970)
        sqlite3_bind_int64(st, 5, Int64(s.width)); sqlite3_bind_int64(st, 6, Int64(s.height))
        sqlite3_bind_int64(st, 7, s.bytes); sqlite3_bind_int64(st, 8, Int64(bitPattern: s.dhash))
        t(9, s.app); t(10, s.bundleID); t(11, s.category.rawValue); t(12, s.title); t(13, s.text)
        t(14, encode(s.boxes)); t(15, encode(s.labels)); t(16, encode(s.tags)); t(17, encode(s.autoTags)); t(18, encode(s.links))
        sqlite3_bind_int(st, 19, s.favorite ? 1 : 0); sqlite3_bind_int(st, 20, s.sensitive ? 1 : 0)
        sqlite3_bind_int(st, 21, Int32(s.status.rawValue)); sqlite3_bind_int(st, 22, Int32(s.version))
        t(23, s.note); sqlite3_bind_int(st, 24, s.renamed ? 1 : 0); t(25, encode(s.learned))
        sqlite3_bind_int(st, 26, s.sensitiveChoice.map { $0 ? 1 : 2 } ?? 0)
    }
}
