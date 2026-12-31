# Project Glide

**Think it. Say it. Done.**

Glide is a real-time, local-first autonomous desktop intelligence platform engineered in **Swift 6** for **Apple Silicon macOS (MacBook Air M4 baseline: 16 GB / 24 GB / 32 GB+ Unified Memory)** with a portable, CI-verified cross-platform core.

---

## Key Capabilities

- **Performance-First 6-Tier Execution Engine:** Routes operations in priority order — Native OS/App APIs → Deterministic Local Tier 0 Operations (<20 ms, zero LLM calls) → Application Scripting → Semantic Accessibility (`AXUIElement`) → Browser DOM Automation (Playwright ARIA roles/labels) → Visual/OCR Fallback (`ScreenCaptureKit` + Apple `Vision`).
- **Strict Privilege Separation & Security by Design:** AI models never touch raw shell execution. Every action passes through `SecurityPolicyEngine`, least-privilege per-app/per-folder/per-plugin `PermissionManager`, untrusted-content prompt-injection barriers, `SensitiveDataRedactor`, macOS Keychain secret isolation, and a hardware-independent Emergency Stop (`Cmd+Ctrl+Opt+.`, measured `<1 ms`).
- **Local-First Persistent Memory:** SQLite 3 (WAL + 25 versioned tables) + FTS5 full-text search + 128-dim local semantic embeddings with RRF hybrid retrieval, deduplication, versioning, provenance, expiration, per-project isolation, private-session opt-out, JSON export/import, and a reversible Operation Undo Journal.
- **Hardware-Adaptive AI Model Router:** Automatically recommends and manages local models (Qwen 3.5/3.8, Gemma 4, Phi-4, Whisper) for 16 GB, 24 GB, and 32 GB+ unified memory profiles across 6 routing modes (`Local Only`, `Local Preferred`, `Hybrid`, `Cloud Preferred`, `Maximum Performance`, `Battery Saver`), never silently switching from local to cloud.
- **Real-Time Voice, Workflows, Scheduler & Isolated Plugins:** Sub-millisecond RMS/ZCR VAD, `"Hey Glide"` local wake-word, natural mid-flight interruption handling, `"Teach Glide"` semantic workflow recorder/compiler, background scheduler with sleep/lock missed-run policies, and isolated JSON-RPC subprocess plugins.

---

## Repository Structure

```text
Glide/
├── Package.swift                 # Swift 6 monorepo manifest (15 libraries + 2 executables + tests)
├── apps/
│   ├── macos/                    # Native macOS SwiftUI/AppKit app (Floating Command Bar, Menu Bar, Dashboard)
│   └── cli/                      # Cross-platform Glide CLI (`hardware`, `doctor`, `capabilities`, `run`, `benchmark`)
├── packages/
│   ├── CSQLite/                  # System libsqlite3 C module
│   ├── GlideCore/                # Domain types, HardwareDetector, SQLiteDatabase, Tier 0 Intent Engine, UpdateManager
│   ├── GlideDiagnostics/         # p50/p95/p99 LatencyStats, PerformanceMonitor, 30-scenario Benchmark framework
│   ├── GlideSecurity/            # Risk classifier, Policy Engine, Permissions, Redactor, Keychain, Emergency Stop
│   ├── GlideMemory/              # 25-table migrations, FTS5 + Embeddings MemoryEngine, Undo Journal, Audit, Context
│   ├── GlideModels/              # Hardware-adaptive catalog, 6-mode ModelRouter, OpenAI/MLX/llama.cpp HTTP provider
│   ├── GlideVoice/               # Energy/ZCR VAD, wake-word, streaming interruption coordinator, macOS Speech/TTS
│   ├── GlideAccessibility/       # Semantic AX tree, ValidatedElementCache, macOS AXUIElement provider
│   ├── GlidePerception/          # Structured ScreenState, IncrementalFrameDiffer, Guidance Overlays, ScreenCaptureKit/Vision
│   ├── GlideConnectors/          # Finder/FS, TextEdit/PDF, Spreadsheets/CSV/Charts, Calendar/Reminders, Fusion, Playwright
│   ├── GlidePlugins/             # Manifest capability review, default-disabled install, isolated subprocess runner
│   ├── GlidePlanner/             # 11-state TaskState machine, DAG layers + cycle check, Checkpoints, ErrorRecoveryEngine
│   ├── GlideExecutor/            # 6-tier ExecutionEngine, ResourceLockManager, verification, real Undo rollback
│   ├── GlideWorkflows/           # Typed DAG WorkflowEngine & Teach Glide Recorder/Compiler
│   ├── GlideScheduler/           # Time/interval/file-watch scheduler with sleep/lock & foreground policies
│   └── GlideUI/                  # Brand design tokens & native macOS SwiftUI views (all dashboards & 11-step onboarding)
├── services/
│   ├── browser/                  # Persistent warm Playwright DOM automation worker (12x-19x speedup)
│   └── inference/                # Hardware-adaptive Apple Silicon local AI setup helper
├── native/glide-accel/           # Benchmarked Rust SIMD-friendly tile hash (0.18ms) & vector search (2.6ms) kernel
├── plugins/examples/word-counter/# Verified example isolated subprocess plugin
├── database/migrations/          # Versioned SQLite 25-table schema + v2 retention/index migrations
├── models/manifests/             # Hardware-adaptive local AI model catalog (`models.json`)
├── benchmarks/                   # Reproducible 30-scenario & Rust kernel benchmark results/reports
├── scripts/                      # Automated setup, macOS `.app`/`.dmg` build/signing, and test scripts
├── docs/                         # Architecture, ADRs, Connector Matrix, Install, User Guide, Morning Checklist
├── DEVELOPMENT_STATUS.md         # Living verification matrix & continuity tracker
└── tasks.json                    # Machine-readable task tracker
```

---

## Quick Start (`v1.0.0-rc1`)

```bash
./scripts/setup/setup.sh
./scripts/test/run_tests.sh
swift run glide benchmark
```

Build native macOS `Glide.app` and `Glide-1.0.0-rc1-arm64.dmg` on an Apple Silicon Mac:
```bash
./scripts/build/build_macos_app.sh
open dist/Glide.app
```

See [docs/user-guide/MORNING_TEST_CHECKLIST.md](docs/user-guide/MORNING_TEST_CHECKLIST.md) for a 5-minute MacBook Air M4 test walkthrough, [DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md) for the verified status of every subsystem, [benchmarks/reports/LATEST_BENCHMARK_REPORT.md](benchmarks/reports/LATEST_BENCHMARK_REPORT.md) for real measured latency results, and [docs/api/CONNECTOR_CAPABILITY_MATRIX.md](docs/api/CONNECTOR_CAPABILITY_MATRIX.md) for connector capabilities.