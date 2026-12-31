import Foundation
import GlideCore

/// Built-in versioned migrations matching database/migrations/001..002.
public enum GlideDatabaseMigrations {
    public static func loadAll(repoRoot: String? = nil) -> [DatabaseMigration] {
        var v1SQL = embeddedSchemaV1
        var v2SQL = embeddedSchemaV2
        if let root = repoRoot {
            let p1 = (root as NSString).appendingPathComponent("database/migrations/001_initial_schema.sql")
            if let sql = try? String(contentsOfFile: p1, encoding: .utf8), !sql.isEmpty { v1SQL = sql }
            let p2 = (root as NSString).appendingPathComponent("database/migrations/002_indexes_and_retention.sql")
            if let sql = try? String(contentsOfFile: p2, encoding: .utf8), !sql.isEmpty { v2SQL = sql }
        }
        return [
            DatabaseMigration(version: 1, name: "001_initial_schema", sql: v1SQL),
            DatabaseMigration(version: 2, name: "002_indexes_and_retention", sql: v2SQL),
        ]
    }

    public static func bootstrap(database: SQLiteDatabase, repoRoot: String? = nil) async throws {
        try await database.applyMigrations(loadAll(repoRoot: repoRoot))
        let now = GlideClock.nowISO8601()
        try await database.execute(
            "INSERT OR IGNORE INTO users (id, display_name, locale, created_at, updated_at) VALUES (?, ?, ?, ?, ?);",
            parameters: [.text("default_user"), .text("Local User"), .text("en_US"), .text(now), .text(now)]
        )
    }

    /// Opens a database with automatic integrity check; if corrupt and a valid backup exists, quarantines
    /// the corrupt file and restores the backup automatically (Section 22).
    public static func openWithCorruptionRecovery(
        path: String,
        backupPath: String? = nil,
        repoRoot: String? = nil
    ) async throws -> (database: SQLiteDatabase, recoveredFromCorruption: Bool) {
        let fm = FileManager.default
        if path != ":memory:", fm.fileExists(atPath: path) {
            let magic = Data("SQLite format 3\0".utf8)
            let headerOK: Bool
            if let handle = FileHandle(forReadingAtPath: path) {
                let prefix = handle.readData(ofLength: 16)
                try? handle.close()
                headerOK = prefix.isEmpty || prefix == magic
            } else {
                headerOK = false
            }

            let isHealthy: Bool
            if headerOK, let probe = try? SQLiteDatabase(path: path), let ok = try? await probe.integrityCheck() {
                isHealthy = ok
            } else {
                isHealthy = false
            }

            if !isHealthy {
                let quarantinePath = "\(path).corrupt.\(Int(Date().timeIntervalSince1970))"
                try? fm.moveItem(atPath: path, toPath: quarantinePath)
                try? fm.removeItem(atPath: "\(path)-wal")
                try? fm.removeItem(atPath: "\(path)-shm")
                if let backupPath, fm.fileExists(atPath: backupPath) {
                    try fm.copyItem(atPath: backupPath, toPath: path)
                }
                let restored = try SQLiteDatabase(path: path)
                try await bootstrap(database: restored, repoRoot: repoRoot)
                return (restored, true)
            }
        }
        let db = try SQLiteDatabase(path: path)
        try await bootstrap(database: db, repoRoot: repoRoot)
        return (db, false)
    }

    /// Applies data retention policies by pruning expired memories and aged performance metrics.
    @discardableResult
    public static func enforceRetentionPolicies(
        database: SQLiteDatabase,
        metricRetentionCutoffISO: String? = nil
    ) async throws -> Int {
        let now = GlideClock.nowISO8601()
        var pruned = 0
        let expiredRows = try await database.query(
            "SELECT id FROM memories WHERE expires_at IS NOT NULL AND expires_at <= ? AND is_deleted = 0;",
            parameters: [.text(now)]
        )
        for r in expiredRows {
            if let id = r["id"]?.stringValue {
                pruned += try await database.execute("UPDATE memories SET is_deleted = 1, updated_at = ? WHERE id = ?;", parameters: [.text(now), .text(id)])
                _ = try await database.execute("DELETE FROM memories_fts WHERE memory_id = ?;", parameters: [.text(id)])
                _ = try await database.execute("DELETE FROM embeddings WHERE memory_id = ?;", parameters: [.text(id)])
            }
        }
        if let cutoff = metricRetentionCutoffISO {
            pruned += try await database.execute("DELETE FROM performance_metrics WHERE recorded_at < ?;", parameters: [.text(cutoff)])
        }
        return pruned
    }

    public static let embeddedSchemaV2: String = """
    PRAGMA foreign_keys = ON;
    CREATE INDEX IF NOT EXISTS idx_action_history_outcome ON action_history(outcome, created_at DESC);
    CREATE INDEX IF NOT EXISTS idx_memories_expires ON memories(expires_at) WHERE expires_at IS NOT NULL;
    CREATE INDEX IF NOT EXISTS idx_job_runs_status ON job_runs(status, created_at DESC);
    CREATE INDEX IF NOT EXISTS idx_audit_events_type ON audit_events(event_type, created_at DESC);
    CREATE INDEX IF NOT EXISTS idx_task_steps_status ON task_steps(task_id, status);
    """

    /// Embedded copy of 001_initial_schema.sql so standalone binaries and tests work from any directory.
    public static let embeddedSchemaV1: String = """
    PRAGMA foreign_keys = ON;
    CREATE TABLE IF NOT EXISTS users (
        id TEXT PRIMARY KEY, display_name TEXT NOT NULL, locale TEXT NOT NULL DEFAULT 'en_US',
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS preferences (
        id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        category TEXT NOT NULL, key TEXT NOT NULL, value_json TEXT NOT NULL,
        source TEXT NOT NULL DEFAULT 'user', updated_at TEXT NOT NULL,
        UNIQUE(user_id, category, key)
    );
    CREATE TABLE IF NOT EXISTS projects (
        id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', root_path TEXT,
        metadata_json TEXT NOT NULL DEFAULT '{}', is_archived INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS conversations (
        id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        project_id TEXT REFERENCES projects(id) ON DELETE SET NULL, title TEXT NOT NULL,
        operating_mode TEXT NOT NULL DEFAULT 'act', is_private INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS messages (
        id TEXT PRIMARY KEY, conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
        role TEXT NOT NULL, content TEXT NOT NULL, content_trust TEXT NOT NULL DEFAULT 'user_direct',
        modality TEXT NOT NULL DEFAULT 'text', latency_ms REAL, model_id TEXT, created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS tasks (
        id TEXT PRIMARY KEY, conversation_id TEXT REFERENCES conversations(id) ON DELETE SET NULL,
        project_id TEXT REFERENCES projects(id) ON DELETE SET NULL, objective TEXT NOT NULL,
        status TEXT NOT NULL, operating_mode TEXT NOT NULL DEFAULT 'act', risk_level TEXT NOT NULL,
        required_permissions_json TEXT NOT NULL DEFAULT '[]', retry_budget INTEGER NOT NULL DEFAULT 3,
        retries_used INTEGER NOT NULL DEFAULT 0, time_budget_ms INTEGER NOT NULL DEFAULT 60000,
        recovery_strategy TEXT NOT NULL DEFAULT 'fallback_then_ask', error_message TEXT,
        started_at TEXT, completed_at TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS task_steps (
        id TEXT PRIMARY KEY, task_id TEXT NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
        sequence_index INTEGER NOT NULL, title TEXT NOT NULL, action_type TEXT NOT NULL,
        pathway TEXT NOT NULL, parameters_json TEXT NOT NULL DEFAULT '{}',
        expected_outcome TEXT NOT NULL DEFAULT '', verification_condition TEXT NOT NULL DEFAULT '',
        risk_level TEXT NOT NULL, idempotency_key TEXT NOT NULL, status TEXT NOT NULL,
        output_json TEXT, error_message TEXT, duration_ms REAL, started_at TEXT, completed_at TEXT
    );
    CREATE TABLE IF NOT EXISTS task_dependencies (
        step_id TEXT NOT NULL REFERENCES task_steps(id) ON DELETE CASCADE,
        depends_on_step_id TEXT NOT NULL REFERENCES task_steps(id) ON DELETE CASCADE,
        PRIMARY KEY (step_id, depends_on_step_id), CHECK (step_id != depends_on_step_id)
    );
    CREATE TABLE IF NOT EXISTS task_checkpoints (
        id TEXT PRIMARY KEY, task_id TEXT NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
        step_index INTEGER NOT NULL, state_snapshot_json TEXT NOT NULL, created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS action_history (
        id TEXT PRIMARY KEY, task_id TEXT REFERENCES tasks(id) ON DELETE SET NULL,
        step_id TEXT REFERENCES task_steps(id) ON DELETE SET NULL, action_type TEXT NOT NULL,
        pathway TEXT NOT NULL, target_app TEXT, target_resource TEXT, risk_level TEXT NOT NULL,
        outcome TEXT NOT NULL, summary TEXT NOT NULL, error_details TEXT,
        duration_ms REAL NOT NULL DEFAULT 0, reversible INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS operation_journal (
        id TEXT PRIMARY KEY, task_id TEXT REFERENCES tasks(id) ON DELETE SET NULL,
        action_history_id TEXT REFERENCES action_history(id) ON DELETE SET NULL,
        operation_type TEXT NOT NULL, forward_payload_json TEXT NOT NULL,
        rollback_payload_json TEXT NOT NULL, is_reversible INTEGER NOT NULL DEFAULT 1,
        rolled_back INTEGER NOT NULL DEFAULT 0, rolled_back_at TEXT, created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS workflows (
        id TEXT PRIMARY KEY, project_id TEXT REFERENCES projects(id) ON DELETE SET NULL,
        name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '',
        is_favorite INTEGER NOT NULL DEFAULT 0, is_enabled INTEGER NOT NULL DEFAULT 1,
        current_version INTEGER NOT NULL DEFAULT 1, created_from TEXT NOT NULL DEFAULT 'studio',
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS workflow_versions (
        id TEXT PRIMARY KEY, workflow_id TEXT NOT NULL REFERENCES workflows(id) ON DELETE CASCADE,
        version_number INTEGER NOT NULL, definition_json TEXT NOT NULL,
        variables_schema_json TEXT NOT NULL DEFAULT '{}', validated INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL, UNIQUE(workflow_id, version_number)
    );
    CREATE TABLE IF NOT EXISTS scheduled_jobs (
        id TEXT PRIMARY KEY, workflow_id TEXT NOT NULL REFERENCES workflows(id) ON DELETE CASCADE,
        name TEXT NOT NULL, trigger_type TEXT NOT NULL, trigger_config_json TEXT NOT NULL,
        requires_foreground INTEGER NOT NULL DEFAULT 0, missed_run_policy TEXT NOT NULL DEFAULT 'run_on_wake',
        max_retries INTEGER NOT NULL DEFAULT 2, is_enabled INTEGER NOT NULL DEFAULT 1,
        next_run_at TEXT, last_run_at TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS job_runs (
        id TEXT PRIMARY KEY, scheduled_job_id TEXT NOT NULL REFERENCES scheduled_jobs(id) ON DELETE CASCADE,
        task_id TEXT REFERENCES tasks(id) ON DELETE SET NULL, status TEXT NOT NULL,
        attempt INTEGER NOT NULL DEFAULT 1, started_at TEXT, completed_at TEXT,
        duration_ms REAL, peak_memory_mb REAL, error_message TEXT, created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS memories (
        id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        project_id TEXT REFERENCES projects(id) ON DELETE CASCADE, category TEXT NOT NULL,
        key TEXT NOT NULL, content TEXT NOT NULL, tags_json TEXT NOT NULL DEFAULT '[]',
        confidence REAL NOT NULL DEFAULT 1.0, version INTEGER NOT NULL DEFAULT 1,
        content_hash TEXT NOT NULL, expires_at TEXT, is_deleted INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL
    );
    CREATE VIRTUAL TABLE IF NOT EXISTS memories_fts USING fts5(
        memory_id UNINDEXED, category, key, content, tags, tokenize = 'porter unicode61'
    );
    CREATE TABLE IF NOT EXISTS memory_sources (
        id TEXT PRIMARY KEY, memory_id TEXT NOT NULL REFERENCES memories(id) ON DELETE CASCADE,
        source_type TEXT NOT NULL, source_reference TEXT NOT NULL,
        rationale TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS embeddings (
        id TEXT PRIMARY KEY, memory_id TEXT NOT NULL REFERENCES memories(id) ON DELETE CASCADE,
        model_id TEXT NOT NULL, dimensions INTEGER NOT NULL, vector_blob BLOB NOT NULL,
        created_at TEXT NOT NULL, UNIQUE(memory_id, model_id)
    );
    CREATE TABLE IF NOT EXISTS application_connectors (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, bundle_identifier TEXT, version TEXT NOT NULL,
        capabilities_json TEXT NOT NULL DEFAULT '[]', is_enabled INTEGER NOT NULL DEFAULT 1,
        verification_status TEXT NOT NULL DEFAULT 'implemented_unverified', updated_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS permissions (
        id TEXT PRIMARY KEY, scope_type TEXT NOT NULL, scope_identifier TEXT NOT NULL,
        capability TEXT NOT NULL, decision TEXT NOT NULL, granted_by TEXT NOT NULL DEFAULT 'user',
        expires_at TEXT, revoked_at TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        UNIQUE(scope_type, scope_identifier, capability)
    );
    CREATE TABLE IF NOT EXISTS model_configurations (
        id TEXT PRIMARY KEY, display_name TEXT NOT NULL, family TEXT NOT NULL, tier INTEGER NOT NULL,
        runtime TEXT NOT NULL, endpoint_url TEXT, quantization TEXT,
        estimated_memory_mb INTEGER NOT NULL DEFAULT 0, context_length INTEGER NOT NULL DEFAULT 8192,
        license TEXT NOT NULL DEFAULT 'Unknown', is_installed INTEGER NOT NULL DEFAULT 0,
        is_default_for_tier INTEGER NOT NULL DEFAULT 0, local_path TEXT, avg_tokens_per_sec REAL,
        updated_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS performance_metrics (
        id TEXT PRIMARY KEY, metric_name TEXT NOT NULL, category TEXT NOT NULL, value_ms REAL NOT NULL,
        is_warm INTEGER NOT NULL DEFAULT 1, task_id TEXT REFERENCES tasks(id) ON DELETE SET NULL,
        metadata_json TEXT NOT NULL DEFAULT '{}', recorded_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS plugins (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, version TEXT NOT NULL, developer TEXT NOT NULL,
        description TEXT NOT NULL, manifest_json TEXT NOT NULL, install_path TEXT NOT NULL,
        is_enabled INTEGER NOT NULL DEFAULT 0, isolation_mode TEXT NOT NULL DEFAULT 'subprocess',
        installed_at TEXT NOT NULL, updated_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS audit_events (
        id TEXT PRIMARY KEY, event_type TEXT NOT NULL, actor TEXT NOT NULL, severity TEXT NOT NULL,
        subject TEXT NOT NULL, details_json TEXT NOT NULL DEFAULT '{}', created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS application_settings (
        key TEXT PRIMARY KEY, value_json TEXT NOT NULL, updated_at TEXT NOT NULL
    );
    """
}
