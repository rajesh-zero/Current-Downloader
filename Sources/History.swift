import Foundation
import SQLite3
import CryptoKit
import Security

/// The database version also records the protection setting. Existing JSON is a read-only migration source.
final class TransferHistory {
    enum Failure: LocalizedError {
        case database, key, invalid
        var errorDescription: String? {
            switch self {
            case .database: return "Could not commit download history. Check disk space and permissions."
            case .key:
                #if CURRENT_LOCAL
                return "CurrentHistory could not open your saved downloads. Unlock your login Keychain, reopen Current and approve CurrentHistory if prompted. Your history is unchanged."
                #else
                return "Unlock the login keychain and reopen Current to access download history."
                #endif
            case .invalid: return "Download history could not be verified. Existing records have been preserved."
            }
        }
    }
    private var db: OpaquePointer?
    private enum Mode: Int32 { case new = 0, encrypted = 1, plain = 2 }
    private var mode = Mode.new
    private(set) var createdEmptyQueue = false
    var encrypted: Bool { mode == .encrypted }
    private var key: SymmetricKey?
    #if CURRENT_LOCAL
    private var helper: HistorySession?
    #endif

    private func transform(_ data:Data, position:Int, seal:Bool) throws -> Data {
        #if CURRENT_LOCAL
        if let helper { return try helper.transform(data,position:position,seal:seal) }
        #endif
        guard let key else { throw Failure.key }
        return try HistoryCipher.transform(data,position:position,seal:seal,key:key)
    }
    private let legacy: URL
    private let encoder = JSONEncoder()
    private var ready = false
    private var snapshot = [Job]()
    private static let temporary = SymmetricKey(size:.bits256)
    private func openKey(create: Bool) throws {
        let production = legacy == URL.applicationSupportDirectory.appending(path:"Current/queue.json")
        if production {
            do {
                #if CURRENT_LOCAL
                helper = try HistorySession(create:create)
                #else
                key = try HistoryCipher.secret(create:create)
                #endif
            } catch { throw Failure.key }
        } else { key = Self.temporary }
    }

    private func closeKey() {
        key = nil
        #if CURRENT_LOCAL
        helper = nil
        #endif
    }

    init(legacy:URL) throws {
        self.legacy = legacy
        let url = legacy.deletingPathExtension().appendingPathExtension("sqlite3")
        encoder.outputFormatting = .sortedKeys
        guard sqlite3_open_v2(url.path,&db,SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,nil) == SQLITE_OK else {
            sqlite3_close(db); db = nil
            throw Failure.database
        }
        sqlite3_busy_timeout(db,1500)
        try exec("PRAGMA synchronous=FULL; PRAGMA secure_delete=ON; CREATE TABLE IF NOT EXISTS transfers(position INTEGER PRIMARY KEY, sealed BLOB NOT NULL);")
    }
    deinit { sqlite3_close(db) }
    private func exec(_ sql:String) throws {
        guard sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK else { throw Failure.database }
    }
    private func statement(_ sql:String) throws -> OpaquePointer {
        var query:OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&query,nil) == SQLITE_OK, let query else { throw Failure.database }
        return query
    }
    private func readMode() throws -> Mode {
        let version = try statement("PRAGMA user_version")
        defer { sqlite3_finalize(version) }
        guard sqlite3_step(version) == SQLITE_ROW else { throw Failure.database }
        guard let value = Mode(rawValue:sqlite3_column_int(version,0)) else { throw Failure.invalid }
        return value
    }

    func load() throws -> [Job] {
        ready = false
        createdEmptyQueue = false
        mode = try readMode()
        switch mode {
        case .new:
            let importing = FileManager.default.fileExists(atPath:legacy.path)
            let old = importing ? try JSONDecoder().decode([Job].self,from:Data(contentsOf:legacy)) : []
            guard Set(old.map(\.id)).count == old.count else { throw Failure.invalid }
            if importing { try openKey(create:true) }
            try commit(old, target:importing ? .encrypted : .plain)
            createdEmptyQueue = !importing
        case .encrypted: try openKey(create:false)
        case .plain: closeKey()
        }
        let query = try statement("SELECT position,sealed FROM transfers ORDER BY position")
        defer { sqlite3_finalize(query) }
        var jobs = [Job]()
        while true {
            let step = sqlite3_step(query)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW, sqlite3_column_int64(query,0) == jobs.count,
                  let bytes = sqlite3_column_blob(query,1) else { throw Failure.invalid }
            let payload = Data(bytes:bytes,count:Int(sqlite3_column_bytes(query,1)))
            let data = encrypted ? try transform(payload,position:jobs.count,seal:false) : payload
            jobs.append(try JSONDecoder().decode(Job.self,from:data))
        }
        guard Set(jobs.map(\.id)).count == jobs.count else { throw Failure.invalid }
        snapshot = jobs
        ready = true
        return jobs
    }
    func save(_ jobs:[Job]) throws {
        guard ready else { throw Failure.invalid }
        var changed = IndexSet()
        var identitiesChanged = jobs.count > snapshot.count
        for index in jobs.indices {
            guard index < snapshot.count else {
                changed.insert(integersIn:index..<jobs.count)
                break
            }
            if jobs[index].id != snapshot[index].id { identitiesChanged = true }
            if jobs[index] != snapshot[index] { changed.insert(index) }
        }
        guard !changed.isEmpty || jobs.count != snapshot.count else { return }
        if identitiesChanged && Set(jobs.lazy.map(\.id)).count != jobs.count { throw Failure.invalid }
        try commit(jobs, target:mode, changed:changed)
    }

    func setEncryption(_ enabled: Bool, jobs: [Job]) throws {
        guard ready, Set(jobs.lazy.map(\.id)).count == jobs.count else { throw Failure.invalid }
        guard enabled != encrypted else { return }
        if enabled { try openKey(create:true) }
        defer { if !encrypted { closeKey() } }
        try commit(jobs, target:enabled ? .encrypted : .plain)
    }

    private func commit(_ jobs:[Job], target: Mode, changed: IndexSet? = nil) throws {
        try exec("BEGIN IMMEDIATE")
        do {
            guard try readMode() == mode else { throw Failure.invalid }
            if mode == .new {
                let check = try statement("SELECT 1 FROM transfers LIMIT 1")
                defer { sqlite3_finalize(check) }
                guard sqlite3_step(check) == SQLITE_DONE else { throw Failure.invalid }
            }
            if changed == nil || jobs.count < snapshot.count {
                try exec("DELETE FROM transfers WHERE position >= \(jobs.count)")
            }
            let insert = try statement("INSERT OR REPLACE INTO transfers(position,sealed) VALUES(?,?)")
            defer { sqlite3_finalize(insert) }
            for index in changed ?? IndexSet(integersIn:jobs.indices) {
                let job = jobs[index]
                let data = try encoder.encode(job)
                let bytes = target == .encrypted ? try transform(data,position:index,seal:true) : data
                sqlite3_reset(insert)
                let status = bytes.withUnsafeBytes { buffer -> Int32 in
                    sqlite3_bind_int64(insert,1,Int64(index))
                    guard sqlite3_bind_blob(insert,2,buffer.baseAddress,Int32(buffer.count),unsafeBitCast(-1,to:sqlite3_destructor_type.self)) == SQLITE_OK else { return SQLITE_ERROR }
                    return sqlite3_step(insert)
                }
                guard status == SQLITE_DONE else { throw Failure.database }
            }
            if mode != target { try exec("PRAGMA user_version=\(target.rawValue)") }
            try exec("COMMIT")
            mode = target
            snapshot = jobs
        } catch { try? exec("ROLLBACK"); throw error }
    }
}
