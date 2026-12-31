# Changelog

## [0.1.0-alpha] - 2026-12-30

### Added
- Complete acyclic 15-package Swift 6 monorepo (`GlideCore`, `GlideDiagnostics`, `GlideSecurity`, `GlideMemory`, `GlideModels`, `GlideVoice`, `GlideAccessibility`, `GlidePerception`, `GlideConnectors`, `GlidePlugins`, `GlidePlanner`, `GlideExecutor`, `GlideWorkflows`, `GlideScheduler`, `GlideUI`) plus `GlideCLI` and native macOS `GlideApp`.
- Direct C `libsqlite3` wrapper (`CSQLite`) with WAL mode, foreign keys, integrity checks, online backups, and versioned 25-table migration (`001_initial_schema.sql`) + FTS5 full-text search.
- Tier 0 deterministic intent fast-path engine & safe recursive-descent math evaluator (<20 ms).
- Security Policy Engine, least-privilege Permission Manager, prompt-injection defense, sensitive data redaction, Keychain SecretStore, and hardware-independent Emergency Stop (<100 ms).
- Local-first Persistent Memory Engine with FTS5 + 128-dim local semantic embeddings, RRF hybrid search, deduplication, versioning, provenance, expiration, project isolation, and JSON export/import.
- Hardware-adaptive AI Model Router (16/24/32+ GB Apple Silicon profiles, 6 routing modes, strict Local-Only guard, thermal shedding, OpenAI-compatible provider).
- Real-Time Voice Engine (RMS/ZCR VAD, wake-word detection, streaming interruption handling, native macOS Speech/AVFoundation/TTS bindings).
- Semantic Accessibility cache (`AXUIElement` macOS provider) and Incremental Screen Perception Engine (tile frame diffing, guidance overlays, `ScreenCaptureKit` + Apple `Vision` OCR).
- Standardized Application Connectors (Finder/Filesystem with 100-file organization & full undo journal, TextEdit/Documents with native PDF generation & extraction, Spreadsheets/CSV/SVG charts, Calendar/Reminders, Autodesk Fusion Python generator, Playwright Browser DOM automation bridge).
- Autonomous DAG Task Planner, 11-state Task State Machine, SQLite checkpoints, Error Recovery Engine (circuit breaker + non-retry of uncertain external side effects), Teach Glide Workflow Recorder, Background Scheduler, and isolated subprocess Plugin SDK.
- Reproducible 30-scenario Benchmarking Framework, macOS `.app`/`.dmg` packaging scripts, and comprehensive documentation.
