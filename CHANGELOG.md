# Changelog

## [1.0.0-rc1] - 2026-12-31

### Added & Hardened for Release Candidate
- **Full End-to-End `GlideRuntime` Wiring:** Connected all 15 Swift packages around persistent SQLite storage (`~/.glide/glide.sqlite`) directly inside the native macOS SwiftUI `GlideApp` (`FloatingCommandBarView`, `GlideMainDashboardView`, `GuidanceOverlayCanvasView`), `GlideCLI`, and `glide serve`.
- **Cross-Restart Persistence & Crash Recovery:** Added `PermissionPersistenceStore`, `WorkflowEngine.loadFromDatabase()`, `WorkflowScheduler.loadFromDatabase()` + cancellable background scheduler loop, and `GlideDatabaseMigrations.openWithCorruptionRecovery` (16-byte SQLite header check + quarantine + automatic backup restore) plus Migration `002_indexes_and_retention.sql` and retention pruning.
- **Structured LLM Tool-Calling DAG Planner:** Upgraded `TaskPlanner` to decode typed JSON multi-step DAG plans from any local (`SwiftLM`/MLX, `llama-server`, `Ollama`) or authorized cloud OpenAI-compatible model, strictly validating acyclic dependencies and blocking raw shell proposals via `SecurityPolicyEngine`.
- **Live macOS Native Backends (Build-Verified on `macos-15-arm64`):**
  - `MacOSAccessibilityProvider` live `AXUIElement` handle caching, screen bounds extraction, and real `AXPress`/`AXSetValue` dispatch.
  - `MacOSScreenCaptureProvider` `ScreenCaptureKit` capture automatically excluding Glide's own overlay windows + Apple `Vision` OCR.
  - Live macOS `EventKit` (`EKEventStore`) backend in `CalendarRemindersConnector` with clean `.ics`/`.json` fallback.
  - Priority 3 parameterized `AppleScriptShortcutsConnector`, plus `BlenderConnector` and `VideoEditingConnector` (SRT subtitles & FCPXML 1.10).
  - Interactive SwiftUI Workflow Studio builder/runner, Scheduler controls, Plugins viewer, Appearance selector (System/Dark/Light), Voice controls, optional Launch at Login (`SMAppService`), click-through Guidance Overlay `NSPanel`, and `Option+Space` toggle.
- **Local Model Management, Speech Bridge & Authenticated Local IPC:** Added `LocalModelManager` (confirmation gate, disk space validation, integrity digest), `WhisperCPPTranscriber` (16kHz RIFF/WAVE encoder + zero-retention bridge), and `GlideIPCRouter` + `glide serve` (versioned, constant-time token-authenticated JSON-RPC).
- **Persistent Warm Playwright Worker:** Upgraded `services/browser/browser_bridge.mjs` and `BrowserAutomationConnector` to keep Chromium warm with isolated `BrowserContext` per action (`17.5x` website open, `12.1x` form fill — **28/28** executed benchmark workloads achieving `>=10x`).
- **Rust Performance Accelerator (`native/glide-accel`):** Added SIMD-friendly 1080p tile hashing (`0.183 ms` p50) and 10,000 × 128-dim cosine top-10 search (`2.615 ms` p50) with C ABI exports and Release unit tests.
- **Comprehensive Test & CI Verification:** `28/28` Swift automated tests (covering all Section 25 edge cases) + `3/3` Rust release tests + GitHub Actions CI across `macos-15-arm64` (producing `Glide-1.0.0-rc1-arm64.dmg`) and `ubuntu-24.04`.

## [0.1.0-alpha] - 2026-12-30
- Initial 15-package Swift 6 monorepo, 25-table SQLite schema, Security Policy Engine, deterministic Tier 0 intent engine, Memory Engine (FTS5 + embeddings), Connectors, Playwright bridge, macOS UI foundation, and 30-scenario benchmark suite.
