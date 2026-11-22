import Foundation
#if canImport(SQLite3)
import SQLite3
#elseif canImport(CSQLite3)
import CSQLite3
#endif

public struct AgentSessionHistoryCursor: Equatable, Sendable {
    public let updatedAt: Int64
    public let id: String
}

public struct AgentSessionHistoryPage: Sendable {
    public var sessions: [AgentSession] = []
    public var nextCursor: AgentSessionHistoryCursor?
    public var error: String?

    public init(
        sessions: [AgentSession] = [], nextCursor: AgentSessionHistoryCursor? = nil, error: String? = nil)
    {
        self.sessions = sessions
        self.nextCursor = nextCursor
        self.error = error
    }
}

/// Read-only keyset pagination; listing history does not read the transcripts.
public struct CodexSessionCatalog: Sendable {
    public let databaseURL: URL

    public init(codexHomeDirectory: URL, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.databaseURL = CodexThreadMetadataReader(
            codexHomeDirectory: codexHomeDirectory, environment: environment).databaseURL
    }

    public init(databaseURL: URL) { self.databaseURL = databaseURL }

    public func page(
        after cursor: AgentSessionHistoryCursor? = nil,
        search: String = "",
        limit: Int = 40,
        host: String = ProcessInfo.processInfo.hostName) -> AgentSessionHistoryPage
    {
        var page = AgentSessionHistoryPage()
        #if canImport(SQLite3) || canImport(CSQLite3)
        var database: OpaquePointer?
        guard sqlite3_open_v2(self.databaseURL.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let database
        else {
            sqlite3_close(database)
            page.error = "Индекс истории Codex недоступен"
            return page
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 100)
        sqlite3_create_function_v2(
            database,
            "session_matches",
            2,
            SQLITE_UTF8,
            nil,
            { context, _, values in
                guard let values,
                      let text = sqlite3_value_text(values[0]), let query = sqlite3_value_text(values[1])
                else { sqlite3_result_int(context, 0); return }
                let matches = String(cString: text).localizedStandardContains(String(cString: query))
                sqlite3_result_int(context, matches ? 1 : 0)
            },
            nil,
            nil,
            nil)
        let count = max(1, min(200, limit))
        let sql = """
        SELECT id, substr(rollout_path,1,8192), created_at, updated_at,
               substr(cwd,1,4096), substr(title,1,256), source
        FROM threads
        WHERE (?1 = '' OR session_matches(substr(title,1,256) || ' ' || substr(cwd,1,4096) || ' ' || id, ?1))
          AND (?2 IS NULL OR updated_at < ?2 OR (updated_at = ?2 AND id < ?3))
        ORDER BY updated_at DESC, id DESC LIMIT ?4
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            page.error = "Формат индекса истории Codex не поддерживается"
            return page
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, String(search.prefix(256)), -1, transient)
        if let cursor { sqlite3_bind_int64(statement, 2, cursor.updatedAt) } else { sqlite3_bind_null(statement, 2) }
        sqlite3_bind_text(statement, 3, cursor?.id ?? "", -1, transient)
        sqlite3_bind_int(statement, 4, Int32(count + 1))
        var lastCursor: AgentSessionHistoryCursor?
        while true {
            let status = sqlite3_step(statement)
            guard status == SQLITE_ROW else {
                if status != SQLITE_DONE { page.error = "Не удалось дочитать историю Codex" }
                break
            }
            if page.sessions.count == count { page.nextCursor = lastCursor; break }
            func string(_ column: Int32) -> String? {
                sqlite3_column_text(statement, column).map { String(cString: $0) }
            }
            guard let id = string(0), !id.isEmpty else { continue }
            let cwd = string(4).flatMap { $0.isEmpty ? nil : $0 }
            let created = sqlite3_column_int64(statement, 2)
            let updated = sqlite3_column_int64(statement, 3)
            let source = string(6) ?? ""
            page.sessions.append(AgentSession(
                id: id,
                // Provider-specific by design: these records come from the local Codex threads table.
                provider: .codex,
                source: CodexRolloutMetadata(
                    sessionID: id, cwd: cwd, originator: source, source: source).sessionSource,
                state: .completed,
                pid: nil,
                cwd: cwd,
                projectName: cwd.map { URL(fileURLWithPath: $0).lastPathComponent },
                sessionName: string(5).flatMap { $0.isEmpty ? nil : $0 },
                startedAt: created > 0 ? Date(timeIntervalSince1970: Double(created)) : nil,
                lastActivityAt: updated > 0 ? Date(timeIntervalSince1970: Double(updated)) : nil,
                transcriptPath: string(1).flatMap { $0.hasPrefix("/") ? $0 : nil },
                host: host))
            lastCursor = AgentSessionHistoryCursor(updatedAt: updated, id: id)
        }
        #else
        page.error = "SQLite недоступен"
        #endif
        return page
    }
}
