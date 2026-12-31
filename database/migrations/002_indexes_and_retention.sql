-- Project Glide: Migration 002 — Performance Indexes & Data Retention Support
PRAGMA foreign_keys = ON;

CREATE INDEX IF NOT EXISTS idx_action_history_outcome ON action_history(outcome, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_memories_expires ON memories(expires_at) WHERE expires_at IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_job_runs_status ON job_runs(status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_audit_events_type ON audit_events(event_type, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_task_steps_status ON task_steps(task_id, status);
