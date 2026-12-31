# ADR-002: Storage Engine, SQLite FTS5, Local Embeddings, and Keychain Isolation

**Date:** 2026-12-30  
**Status:** Accepted

## Context

Glide requires 25 relational tables, versioned schema migrations, full-text search (FTS5), semantic vector retrieval, transactional undo journals, audit logs, corruption recovery, backup/restore, and strict separation of secrets from SQLite.

## Decision

1. **Direct C `libsqlite3` Wrapper (`CSQLite` systemLibrary + `SQLiteDatabase` actor):**
   - Avoids heavy ORM dependencies while guaranteeing identical behavior across macOS (system SQLite 3.43+ with FTS5) and Linux (`libsqlite3-dev` with FTS5).
   - Opens databases in `WAL` journal mode with `PRAGMA foreign_keys = ON`, `PRAGMA synchronous = NORMAL`, and `PRAGMA busy_timeout = 5000`.
2. **Versioned SQL Migrations (`database/migrations/`):**
   - Tracked in `schema_migrations(version, name, checksum, applied_at)`.
   - Executed atomically inside `BEGIN IMMEDIATE ... COMMIT` transactions.
3. **Hybrid Memory Retrieval (FTS5 + Local Embeddings):**
   - `memories_fts` virtual table indexes memory keys, content, category, and tags using Porter stemming.
   - `embeddings` table stores `Float32` dense vectors (BLOB) generated either by a local embedding model endpoint or a deterministic local hashed n-gram/semantic projection fallback when offline without an embedding daemon, enabling sub-5ms cosine similarity search combined via Reciprocal Rank Fusion (RRF) with FTS5.
4. **Secret Isolation:**
   - On macOS, `KeychainSecretStore` uses `Security.framework` (`kSecClassGenericPassword`, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
   - On Linux/test environments, an encrypted/0600-permissioned file-backed or in-memory test vault is used strictly for local CI verification, never storing secrets inside SQLite or logs.
5. **Integrity & Recovery:**
   - Startup runs `PRAGMA quick_check`; explicit maintenance runs `PRAGMA integrity_check`, atomic online backups via `VACUUM INTO`, and automatic quarantine + restore from latest backup if corruption is detected.
