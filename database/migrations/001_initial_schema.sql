-- Project Glide: Initial Database Schema (Migration 001)
-- SQLite 3 + FTS5 + Foreign Keys + WAL mode

PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS schema_migrations (
    version INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    checksum TEXT NOT NULL,
    applied_at TEXT NOT NULL
);

-- 1. users
CREATE TABLE IF NOT EXISTS users (
    id TEXT PRIMARY KEY,
    display_name TEXT NOT NULL,
    locale TEXT NOT NULL DEFAULT 'en_US',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

-- 2. preferences
CREATE TABLE IF NOT EXISTS preferences (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    category TEXT NOT NULL,
    key TEXT NOT NULL,
    value_json TEXT NOT NULL,
    source TEXT NOT NULL DEFAULT 'user',
    updated_at TEXT NOT NULL,
    UNIQUE(user_id, category, key)
);
CREATE INDEX IF NOT EXISTS idx_preferences_user_cat ON preferences(user_id, category);

-- 18. projects (referenced by conversations, memories, workflows)
CREATE TABLE IF NOT EXISTS projects (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    root_path TEXT,
    metadata_json TEXT NOT NULL DEFAULT '{}',
    is_archived INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_projects_user ON projects(user_id, is_archived);

-- 3. conversations
CREATE TABLE IF NOT EXISTS conversations (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    project_id TEXT REFERENCES projects(id) ON DELETE SET NULL,
    title TEXT NOT NULL,
    operating_mode TEXT NOT NULL DEFAULT 'act',
    is_private INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_conversations_project ON conversations(project_id, updated_at DESC);

-- 4. messages
CREATE TABLE IF NOT EXISTS messages (
    id TEXT PRIMARY KEY,
    conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
    role TEXT NOT NULL CHECK(role IN ('user', 'assistant', 'system', 'tool')),
    content TEXT NOT NULL,
    content_trust TEXT NOT NULL DEFAULT 'user_direct',
    modality TEXT NOT NULL DEFAULT 'text',
    latency_ms REAL,
    model_id TEXT,
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_messages_conversation ON messages(conversation_id, created_at ASC);

-- 5. tasks
CREATE TABLE IF NOT EXISTS tasks (
    id TEXT PRIMARY KEY,
    conversation_id TEXT REFERENCES conversations(id) ON DELETE SET NULL,
    project_id TEXT REFERENCES projects(id) ON DELETE SET NULL,
    objective TEXT NOT NULL,
    status TEXT NOT NULL CHECK(status IN (
        'created', 'interpreting', 'planning', 'waiting_for_permission',
        'running', 'verifying', 'paused', 'recovering',
        'completed', 'failed', 'cancelled'
    )),
    operating_mode TEXT NOT NULL DEFAULT 'act',
    risk_level TEXT NOT NULL CHECK(risk_level IN ('low', 'medium', 'high')),
    required_permissions_json TEXT NOT NULL DEFAULT '[]',
    retry_budget INTEGER NOT NULL DEFAULT 3,
    retries_used INTEGER NOT NULL DEFAULT 0,
    time_budget_ms INTEGER NOT NULL DEFAULT 60000,
    recovery_strategy TEXT NOT NULL DEFAULT 'fallback_then_ask',
    error_message TEXT,
    started_at TEXT,
    completed_at TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_tasks_status ON tasks(status, updated_at DESC);

-- 6. task_steps
CREATE TABLE IF NOT EXISTS task_steps (
    id TEXT PRIMARY KEY,
    task_id TEXT NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
    sequence_index INTEGER NOT NULL,
    title TEXT NOT NULL,
    action_type TEXT NOT NULL,
    pathway TEXT NOT NULL,
    parameters_json TEXT NOT NULL DEFAULT '{}',
    expected_outcome TEXT NOT NULL DEFAULT '',
    verification_condition TEXT NOT NULL DEFAULT '',
    risk_level TEXT NOT NULL CHECK(risk_level IN ('low', 'medium', 'high')),
    idempotency_key TEXT NOT NULL,
    status TEXT NOT NULL CHECK(status IN (
        'pending', 'running', 'verifying', 'completed', 'failed', 'skipped', 'cancelled', 'rolled_back'
    )),
    output_json TEXT,
    error_message TEXT,
    duration_ms REAL,
    started_at TEXT,
    completed_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_task_steps_task ON task_steps(task_id, sequence_index ASC);

-- 7. task_dependencies
CREATE TABLE IF NOT EXISTS task_dependencies (
    step_id TEXT NOT NULL REFERENCES task_steps(id) ON DELETE CASCADE,
    depends_on_step_id TEXT NOT NULL REFERENCES task_steps(id) ON DELETE CASCADE,
    PRIMARY KEY (step_id, depends_on_step_id),
    CHECK (step_id != depends_on_step_id)
);

-- 8. task_checkpoints
CREATE TABLE IF NOT EXISTS task_checkpoints (
    id TEXT PRIMARY KEY,
    task_id TEXT NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
    step_index INTEGER NOT NULL,
    state_snapshot_json TEXT NOT NULL,
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_task_checkpoints_task ON task_checkpoints(task_id, created_at DESC);

-- 9. action_history
CREATE TABLE IF NOT EXISTS action_history (
    id TEXT PRIMARY KEY,
    task_id TEXT REFERENCES tasks(id) ON DELETE SET NULL,
    step_id TEXT REFERENCES task_steps(id) ON DELETE SET NULL,
    action_type TEXT NOT NULL,
    pathway TEXT NOT NULL,
    target_app TEXT,
    target_resource TEXT,
    risk_level TEXT NOT NULL,
    outcome TEXT NOT NULL CHECK(outcome IN ('success', 'failure', 'denied', 'cancelled', 'rolled_back')),
    summary TEXT NOT NULL,
    error_details TEXT,
    duration_ms REAL NOT NULL DEFAULT 0,
    reversible INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_action_history_created ON action_history(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_action_history_task ON action_history(task_id);

-- 10. operation_journal
CREATE TABLE IF NOT EXISTS operation_journal (
    id TEXT PRIMARY KEY,
    task_id TEXT REFERENCES tasks(id) ON DELETE SET NULL,
    action_history_id TEXT REFERENCES action_history(id) ON DELETE SET NULL,
    operation_type TEXT NOT NULL,
    forward_payload_json TEXT NOT NULL,
    rollback_payload_json TEXT NOT NULL,
    is_reversible INTEGER NOT NULL DEFAULT 1,
    rolled_back INTEGER NOT NULL DEFAULT 0,
    rolled_back_at TEXT,
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_operation_journal_task ON operation_journal(task_id, created_at DESC);

-- 11. workflows
CREATE TABLE IF NOT EXISTS workflows (
    id TEXT PRIMARY KEY,
    project_id TEXT REFERENCES projects(id) ON DELETE SET NULL,
    name TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    is_favorite INTEGER NOT NULL DEFAULT 0,
    is_enabled INTEGER NOT NULL DEFAULT 1,
    current_version INTEGER NOT NULL DEFAULT 1,
    created_from TEXT NOT NULL DEFAULT 'studio',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

-- 12. workflow_versions
CREATE TABLE IF NOT EXISTS workflow_versions (
    id TEXT PRIMARY KEY,
    workflow_id TEXT NOT NULL REFERENCES workflows(id) ON DELETE CASCADE,
    version_number INTEGER NOT NULL,
    definition_json TEXT NOT NULL,
    variables_schema_json TEXT NOT NULL DEFAULT '{}',
    validated INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    UNIQUE(workflow_id, version_number)
);

-- 13. scheduled_jobs
CREATE TABLE IF NOT EXISTS scheduled_jobs (
    id TEXT PRIMARY KEY,
    workflow_id TEXT NOT NULL REFERENCES workflows(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    trigger_type TEXT NOT NULL CHECK(trigger_type IN (
        'one_time', 'daily', 'weekly', 'monthly', 'interval', 'file_created',
        'folder_changed', 'app_launch', 'condition', 'webhook'
    )),
    trigger_config_json TEXT NOT NULL,
    requires_foreground INTEGER NOT NULL DEFAULT 0,
    missed_run_policy TEXT NOT NULL DEFAULT 'run_on_wake' CHECK(missed_run_policy IN ('skip', 'run_on_wake', 'retry_once')),
    max_retries INTEGER NOT NULL DEFAULT 2,
    is_enabled INTEGER NOT NULL DEFAULT 1,
    next_run_at TEXT,
    last_run_at TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_scheduled_jobs_next ON scheduled_jobs(is_enabled, next_run_at);

-- 14. job_runs
CREATE TABLE IF NOT EXISTS job_runs (
    id TEXT PRIMARY KEY,
    scheduled_job_id TEXT NOT NULL REFERENCES scheduled_jobs(id) ON DELETE CASCADE,
    task_id TEXT REFERENCES tasks(id) ON DELETE SET NULL,
    status TEXT NOT NULL CHECK(status IN ('queued', 'running', 'completed', 'failed', 'missed', 'cancelled', 'waiting_foreground')),
    attempt INTEGER NOT NULL DEFAULT 1,
    started_at TEXT,
    completed_at TEXT,
    duration_ms REAL,
    peak_memory_mb REAL,
    error_message TEXT,
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_job_runs_job ON job_runs(scheduled_job_id, created_at DESC);

-- 15. memories
CREATE TABLE IF NOT EXISTS memories (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    project_id TEXT REFERENCES projects(id) ON DELETE CASCADE,
    category TEXT NOT NULL CHECK(category IN (
        'short_term', 'preference', 'personal_knowledge', 'project_memory',
        'application_preference', 'workflow_pattern', 'frequent_command',
        'task_history', 'correction', 'user_rule'
    )),
    key TEXT NOT NULL,
    content TEXT NOT NULL,
    tags_json TEXT NOT NULL DEFAULT '[]',
    confidence REAL NOT NULL DEFAULT 1.0 CHECK(confidence >= 0.0 AND confidence <= 1.0),
    version INTEGER NOT NULL DEFAULT 1,
    content_hash TEXT NOT NULL,
    expires_at TEXT,
    is_deleted INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_memories_scope ON memories(user_id, project_id, category, is_deleted);
CREATE INDEX IF NOT EXISTS idx_memories_hash ON memories(content_hash);

-- FTS5 index for fast lexical memory search
CREATE VIRTUAL TABLE IF NOT EXISTS memories_fts USING fts5(
    memory_id UNINDEXED,
    category,
    key,
    content,
    tags,
    tokenize = 'porter unicode61'
);

-- 16. memory_sources
CREATE TABLE IF NOT EXISTS memory_sources (
    id TEXT PRIMARY KEY,
    memory_id TEXT NOT NULL REFERENCES memories(id) ON DELETE CASCADE,
    source_type TEXT NOT NULL,
    source_reference TEXT NOT NULL,
    rationale TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_memory_sources_memory ON memory_sources(memory_id);

-- 17. embeddings
CREATE TABLE IF NOT EXISTS embeddings (
    id TEXT PRIMARY KEY,
    memory_id TEXT NOT NULL REFERENCES memories(id) ON DELETE CASCADE,
    model_id TEXT NOT NULL,
    dimensions INTEGER NOT NULL,
    vector_blob BLOB NOT NULL,
    created_at TEXT NOT NULL,
    UNIQUE(memory_id, model_id)
);
CREATE INDEX IF NOT EXISTS idx_embeddings_memory ON embeddings(memory_id);

-- 19. application_connectors
CREATE TABLE IF NOT EXISTS application_connectors (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    bundle_identifier TEXT,
    version TEXT NOT NULL,
    capabilities_json TEXT NOT NULL DEFAULT '[]',
    is_enabled INTEGER NOT NULL DEFAULT 1,
    verification_status TEXT NOT NULL DEFAULT 'implemented_unverified',
    updated_at TEXT NOT NULL
);

-- 20. permissions
CREATE TABLE IF NOT EXISTS permissions (
    id TEXT PRIMARY KEY,
    scope_type TEXT NOT NULL CHECK(scope_type IN ('system', 'application', 'folder', 'connector', 'plugin', 'cloud')),
    scope_identifier TEXT NOT NULL,
    capability TEXT NOT NULL,
    decision TEXT NOT NULL CHECK(decision IN ('allow', 'ask', 'deny')),
    granted_by TEXT NOT NULL DEFAULT 'user',
    expires_at TEXT,
    revoked_at TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    UNIQUE(scope_type, scope_identifier, capability)
);
CREATE INDEX IF NOT EXISTS idx_permissions_lookup ON permissions(scope_type, scope_identifier, capability);

-- 21. model_configurations
CREATE TABLE IF NOT EXISTS model_configurations (
    id TEXT PRIMARY KEY,
    display_name TEXT NOT NULL,
    family TEXT NOT NULL,
    tier INTEGER NOT NULL CHECK(tier >= 0 AND tier <= 4),
    runtime TEXT NOT NULL,
    endpoint_url TEXT,
    quantization TEXT,
    estimated_memory_mb INTEGER NOT NULL DEFAULT 0,
    context_length INTEGER NOT NULL DEFAULT 8192,
    license TEXT NOT NULL DEFAULT 'Unknown',
    is_installed INTEGER NOT NULL DEFAULT 0,
    is_default_for_tier INTEGER NOT NULL DEFAULT 0,
    local_path TEXT,
    avg_tokens_per_sec REAL,
    updated_at TEXT NOT NULL
);

-- 22. performance_metrics
CREATE TABLE IF NOT EXISTS performance_metrics (
    id TEXT PRIMARY KEY,
    metric_name TEXT NOT NULL,
    category TEXT NOT NULL,
    value_ms REAL NOT NULL,
    is_warm INTEGER NOT NULL DEFAULT 1,
    task_id TEXT REFERENCES tasks(id) ON DELETE SET NULL,
    metadata_json TEXT NOT NULL DEFAULT '{}',
    recorded_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_perf_metrics_name ON performance_metrics(metric_name, recorded_at DESC);

-- 23. plugins
CREATE TABLE IF NOT EXISTS plugins (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    version TEXT NOT NULL,
    developer TEXT NOT NULL,
    description TEXT NOT NULL,
    manifest_json TEXT NOT NULL,
    install_path TEXT NOT NULL,
    is_enabled INTEGER NOT NULL DEFAULT 0,
    isolation_mode TEXT NOT NULL DEFAULT 'subprocess',
    installed_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

-- 24. audit_events
CREATE TABLE IF NOT EXISTS audit_events (
    id TEXT PRIMARY KEY,
    event_type TEXT NOT NULL,
    actor TEXT NOT NULL,
    severity TEXT NOT NULL CHECK(severity IN ('info', 'warning', 'error', 'security')),
    subject TEXT NOT NULL,
    details_json TEXT NOT NULL DEFAULT '{}',
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_audit_events_created ON audit_events(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_audit_events_severity ON audit_events(severity, created_at DESC);

-- 25. application_settings
CREATE TABLE IF NOT EXISTS application_settings (
    key TEXT PRIMARY KEY,
    value_json TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
