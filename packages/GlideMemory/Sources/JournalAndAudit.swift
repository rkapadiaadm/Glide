import Foundation
import GlideCore
import GlideSecurity

public struct JournalEntry: Codable, Sendable, Equatable {
    public let id: String
    public let taskId: String?
    public let operationType: String
    public let forwardPayload: [String: String]
    public let rollbackPayload: [String: String]
    public let isReversible: Bool
    public let rolledBack: Bool
    public let createdAt: String
}

/// Reversible operation journal persisted in SQLite for safe undo & rollback (Section 12 & 17).
public actor OperationJournal {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    @discardableResult
    public func record(
        taskId: String?,
        actionHistoryId: String? = nil,
        operationType: String,
        forwardPayload: [String: String],
        rollbackPayload: [String: String],
        isReversible: Bool
    ) async throws -> JournalEntry {
        let id = UUID().uuidString
        let now = GlideClock.nowISO8601()
        let fwdJSON = (try? String(data: JSONEncoder().encode(forwardPayload), encoding: .utf8)) ?? "{}"
        let rbkJSON = (try? String(data: JSONEncoder().encode(rollbackPayload), encoding: .utf8)) ?? "{}"

        try await database.execute(
            """
            INSERT INTO operation_journal (id, task_id, action_history_id, operation_type, forward_payload_json, rollback_payload_json, is_reversible, rolled_back, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?);
            """,
            parameters: [
                .text(id),
                taskId.map(SQLiteValue.text) ?? .null,
                actionHistoryId.map(SQLiteValue.text) ?? .null,
                .text(operationType),
                .text(fwdJSON),
                .text(rbkJSON),
                .integer(isReversible ? 1 : 0),
                .text(now),
            ]
        )

        return JournalEntry(
            id: id, taskId: taskId, operationType: operationType,
            forwardPayload: forwardPayload, rollbackPayload: rollbackPayload,
            isReversible: isReversible, rolledBack: false, createdAt: now
        )
    }

    public func latestReversibleEntry(taskId: String? = nil) async throws -> JournalEntry? {
        let rows: [SQLiteRow]
        if let taskId {
            rows = try await database.query(
                "SELECT * FROM operation_journal WHERE task_id = ? AND is_reversible = 1 AND rolled_back = 0 ORDER BY rowid DESC LIMIT 1;",
                parameters: [.text(taskId)]
            )
        } else {
            rows = try await database.query(
                "SELECT * FROM operation_journal WHERE is_reversible = 1 AND rolled_back = 0 ORDER BY rowid DESC LIMIT 1;"
            )
        }
        guard let row = rows.first else { return nil }
        return decode(row)
    }

    public func markRolledBack(id: String) async throws {
        try await database.execute(
            "UPDATE operation_journal SET rolled_back = 1, rolled_back_at = ? WHERE id = ?;",
            parameters: [.text(GlideClock.nowISO8601()), .text(id)]
        )
    }

    private func decode(_ row: SQLiteRow) -> JournalEntry? {
        guard let id = row["id"]?.stringValue,
              let opType = row["operation_type"]?.stringValue else { return nil }
        let fwdStr = row["forward_payload_json"]?.stringValue ?? "{}"
        let rbkStr = row["rollback_payload_json"]?.stringValue ?? "{}"
        let fwd = (try? JSONDecoder().decode([String: String].self, from: Data(fwdStr.utf8))) ?? [:]
        let rbk = (try? JSONDecoder().decode([String: String].self, from: Data(rbkStr.utf8))) ?? [:]
        return JournalEntry(
            id: id,
            taskId: row["task_id"]?.stringValue,
            operationType: opType,
            forwardPayload: fwd,
            rollbackPayload: rbk,
            isReversible: row["is_reversible"]?.boolValue ?? false,
            rolledBack: row["rolled_back"]?.boolValue ?? false,
            createdAt: row["created_at"]?.stringValue ?? ""
        )
    }
}

public struct AuditRecord: Codable, Sendable {
    public let id: String
    public let eventType: String
    public let actor: String
    public let severity: String
    public let subject: String
    public let detailsJSON: String
    public let createdAt: String
}

/// Redacted audit log and action activity history repository.
public actor AuditRepository {
    private let database: SQLiteDatabase
    private let redactor: SensitiveDataRedactor

    public init(database: SQLiteDatabase, redactor: SensitiveDataRedactor = SensitiveDataRedactor()) {
        self.database = database
        self.redactor = redactor
    }

    public func logEvent(eventType: String, actor: String, severity: String = "info", subject: String, details: [String: String] = [:]) async throws {
        let safeDetails = details.mapValues { redactor.redact($0) }
        let detailsJSON = (try? String(data: JSONEncoder().encode(safeDetails), encoding: .utf8)) ?? "{}"
        try await database.execute(
            "INSERT INTO audit_events (id, event_type, actor, severity, subject, details_json, created_at) VALUES (?, ?, ?, ?, ?, ?, ?);",
            parameters: [
                .text(UUID().uuidString), .text(eventType), .text(actor),
                .text(severity), .text(redactor.redact(subject)), .text(detailsJSON),
                .text(GlideClock.nowISO8601()),
            ]
        )
    }

    @discardableResult
    public func recordActionHistory(
        taskId: String?,
        stepId: String?,
        action: GlideAction,
        risk: RiskLevel,
        outcome: String,
        pathway: ExecutionPathway,
        summary: String,
        errorDetails: String?,
        durationMs: Double,
        reversible: Bool
    ) async throws -> String {
        let id = UUID().uuidString
        try await database.execute(
            """
            INSERT INTO action_history (id, task_id, step_id, action_type, pathway, target_app, target_resource, risk_level, outcome, summary, error_details, duration_ms, reversible, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """,
            parameters: [
                .text(id),
                taskId.map(SQLiteValue.text) ?? .null,
                stepId.map(SQLiteValue.text) ?? .null,
                .text(action.type),
                .text(pathway.rawValue),
                action.targetApp.map(SQLiteValue.text) ?? .null,
                action.targetResource.map { .text(redactor.redact($0)) } ?? .null,
                .text(risk.rawValue),
                .text(outcome),
                .text(redactor.redact(summary)),
                errorDetails.map { .text(redactor.redact($0)) } ?? .null,
                .double(durationMs),
                .integer(reversible ? 1 : 0),
                .text(GlideClock.nowISO8601()),
            ]
        )
        return id
    }

    public func recentAuditEvents(limit: Int = 50) async throws -> [AuditRecord] {
        let rows = try await database.query(
            "SELECT * FROM audit_events ORDER BY rowid DESC LIMIT ?;",
            parameters: [.integer(Int64(limit))]
        )
        return rows.compactMap { row in
            guard let id = row["id"]?.stringValue,
                  let eventType = row["event_type"]?.stringValue,
                  let actor = row["actor"]?.stringValue,
                  let severity = row["severity"]?.stringValue,
                  let subject = row["subject"]?.stringValue else { return nil }
            return AuditRecord(
                id: id, eventType: eventType, actor: actor, severity: severity,
                subject: subject, detailsJSON: row["details_json"]?.stringValue ?? "{}",
                createdAt: row["created_at"]?.stringValue ?? ""
            )
        }
    }
}

/// Persistent typed key-value settings store in SQLite (non-secret settings only).
public actor SettingsStore {
    private let database: SQLiteDatabase

    public init(database: SQLiteDatabase) {
        self.database = database
    }

    public func set<T: Codable & Sendable>(_ value: T, forKey key: String) async throws {
        let data = try JSONEncoder().encode(value)
        let json = String(data: data, encoding: .utf8) ?? "{}"
        try await database.execute(
            "INSERT INTO application_settings (key, value_json, updated_at) VALUES (?, ?, ?) ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json, updated_at = excluded.updated_at;",
            parameters: [.text(key), .text(json), .text(GlideClock.nowISO8601())]
        )
    }

    public func get<T: Codable & Sendable>(_ type: T.Type, forKey key: String) async throws -> T? {
        let rows = try await database.query("SELECT value_json FROM application_settings WHERE key = ? LIMIT 1;", parameters: [.text(key)])
        guard let json = rows.first?["value_json"]?.stringValue else { return nil }
        return try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }
}

/// Tracks active conversation, project context, and recent turns for low-latency context injection.
public actor ContextManager {
    public struct Turn: Codable, Sendable, Equatable {
        public let role: String
        public let content: String
        public let trust: ContentTrust
        public let timestamp: String
    }

    private var activeProjectId: String?
    private var activeMode: OperatingMode = .act
    private var recentTurns: [Turn] = []
    private let maxShortTermTurns: Int

    public init(maxShortTermTurns: Int = 20) {
        self.maxShortTermTurns = maxShortTermTurns
    }

    public func setProject(_ projectId: String?) {
        self.activeProjectId = projectId
    }

    public func currentProject() -> String? {
        activeProjectId
    }

    public func setOperatingMode(_ mode: OperatingMode) {
        self.activeMode = mode
    }

    public func currentOperatingMode() -> OperatingMode {
        activeMode
    }

    public func appendTurn(role: String, content: String, trust: ContentTrust = .userDirect) {
        recentTurns.append(Turn(role: role, content: content, trust: trust, timestamp: GlideClock.nowISO8601()))
        if recentTurns.count > maxShortTermTurns {
            recentTurns.removeFirst(recentTurns.count - maxShortTermTurns)
        }
    }

    public func snapshotTurns() -> [Turn] {
        recentTurns
    }

    public func clearShortTerm() {
        recentTurns.removeAll()
    }
}
