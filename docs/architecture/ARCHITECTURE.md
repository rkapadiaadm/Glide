# Project Glide — System Architecture

**Tagline:** Think it. Say it. Done.  
**Version:** 0.1.0-alpha  
**Primary Target:** Apple Silicon macOS (MacBook Air M4 baseline: 16 GB / 24 GB / 32 GB+ Unified Memory, Metal GPU, fanless thermal envelope)

---

## 1. Architectural Principles

1. **Native-First, Apple Silicon Optimized:** Built in Swift 6 with Swift Concurrency, SwiftUI + AppKit on macOS, zero Electron overhead, and direct C `libsqlite3` (FTS5 + WAL) persistence.
2. **Performance-First 6-Tier Execution Engine:** Deterministic operations and native APIs run before any LLM or visual reasoning is invoked. Screenshots and simulated mouse clicks are strictly a last resort (Priority 6).
3. **Strict Privilege Separation:** The AI decision layer (`GlidePlanner`, `GlideModels`) **never** directly executes OS actions or shell commands. All actions flow through an unbypassable pipeline:
   `Intent/AI Proposal -> SecurityPolicyEngine -> PermissionManager -> ExecutionEngine -> VerificationEngine -> AuditLog & UndoJournal`.
4. **Untrusted External Content Boundary:** Text extracted from websites, emails, PDFs, OCR, or accessibility trees is tagged as `ContentTrust.untrustedExternal` and can never elevate privileges, override system policies, or invoke high-risk actions without explicit user confirmation.
5. **Hardware-Adaptive Resource Management:** Hardware probing detects RAM tier (`16 GB`, `24 GB`, `32 GB+`), CPU cores, battery/power state, and thermal pressure to automatically govern model residency, screen sampling cadence, and concurrency limits.
6. **Acyclic Modular Monorepo:** Every subsystem is an isolated Swift package (or isolated out-of-process service) with typed protocols, `Sendable` data contracts, cancellation propagation, structured logging, and independent tests.

---

## 2. High-Level System Diagram

```mermaid
flowchart TD
    UI["Desktop App & Floating Command Bar (GlideUI / apps/macos)"]
    Voice["Real-Time Voice Engine (GlideVoice)"]
    CLI["Glide CLI / Daemon (GlideCLI)"]

    UI --> Intent["Intent Recognition Engine (GlideCore / Tier 0 Fast Path)"]
    Voice --> Intent
    CLI --> Intent

    Intent -->|"Deterministic Hit (<20ms)"| Policy["Security Policy Engine & Permission Manager (GlideSecurity)"]
    Intent -->|"Complex / Natural Language"| Planner["Task Planner & State Machine (GlidePlanner)"]

    Planner <--> Router["AI Model Router (GlideModels)"]
    Planner <--> Memory["Persistent Memory & Context (GlideMemory)"]
    Planner <--> Perception["Screen Perception & Accessibility (GlidePerception / GlideAccessibility)"]
    Planner --> Policy

    Policy -->|"Denied / High-Risk Needs Approval"| UI
    Policy -->|"Approved Typed Action"| Executor["Performance-First Execution Engine (GlideExecutor)"]

    Executor --> P1["Priority 1: Native OS / App APIs"]
    Executor --> P2["Priority 2: Deterministic Local Ops"]
    Executor --> P3["Priority 3: Apple Events / Shortcuts"]
    Executor --> P4["Priority 4: Semantic Accessibility (AXUIElement)"]
    Executor --> P5["Priority 5: Browser DOM Automation (Playwright)"]
    Executor --> P6["Priority 6: Visual / OCR Fallback"]

    Executor --> Verify["Verification & Error Recovery"]
    Verify --> Journal["Undo Journal & Audit Log (SQLite)"]
    Verify --> UI

    Scheduler["Background Scheduler (GlideScheduler)"] --> Workflows["Workflow Engine & Recorder (GlideWorkflows)"]
    Workflows --> Policy
    Plugins["Isolated Plugin Host (GlidePlugins)"] --> Policy
    Emergency["Hardware Emergency Stop (Cmd+Ctrl+Opt+.)"] -.->|"Bypass AI (<100ms)"| Executor
```

---

## 3. Dependency Graph (Strictly Acyclic)

```mermaid
flowchart LR
    GlideCore["GlideCore (Models, Hardware, Errors, Cancellation, SQLite, Intent Fast-Path)"]
    GlideDiagnostics["GlideDiagnostics (Metrics, Latency p50/p95/p99, Benchmarks)"]
    GlideSecurity["GlideSecurity (Risk Classifier, Policy Engine, Permissions, Redaction, Emergency Stop)"]
    GlideMemory["GlideMemory (SQLite Migrations, FTS5, Local Embeddings, Context, Journal, Audit)"]
    GlideModels["GlideModels (Model Catalog, Router, MLX/llama.cpp/Ollama/OpenAI Providers)"]
    GlideVoice["GlideVoice (VAD, Streaming Transcript State, Wake Word, TTS, Interruption)"]
    GlideAccessibility["GlideAccessibility (Semantic AX Tree, Element Cache, Action Dispatch)"]
    GlidePerception["GlidePerception (Multimodal Screen State, Region Diffing, OCR, Guidance Overlays)"]
    GlideConnectors["GlideConnectors (Finder, TextEdit, Calendar, Reminders, Safari/Chrome, Fusion, Spreadsheets)"]
    GlidePlugins["GlidePlugins (Plugin Manifest, Capability Sandbox, Out-of-Process JSON-RPC Runner)"]
    GlidePlanner["GlidePlanner (Task State Machine, DAG Planner, Checkpoints, Recovery)"]
    GlideExecutor["GlideExecutor (6-Tier Router, Resource Locks, Verification, Rollback)"]
    GlideWorkflows["GlideWorkflows (Typed DAG Workflows, Teach Glide Recorder, Compiler)"]
    GlideScheduler["GlideScheduler (Cron/Interval/File-Watch Scheduler, Missed-Run Policy)"]
    GlideUI["GlideUI (SwiftUI Design System, Floating Bar, Dashboard, Studio, Settings)"]

    GlideDiagnostics --> GlideCore
    GlideSecurity --> GlideCore
    GlideMemory --> GlideCore
    GlideModels --> GlideCore
    GlideModels --> GlideSecurity
    GlideVoice --> GlideCore
    GlideAccessibility --> GlideCore
    GlidePerception --> GlideCore
    GlidePerception --> GlideAccessibility
    GlideConnectors --> GlideCore
    GlideConnectors --> GlideSecurity
    GlideConnectors --> GlideAccessibility
    GlidePlugins --> GlideCore
    GlidePlugins --> GlideSecurity
    GlidePlanner --> GlideCore
    GlidePlanner --> GlideModels
    GlidePlanner --> GlideMemory
    GlidePlanner --> GlideSecurity
    GlideExecutor --> GlideCore
    GlideExecutor --> GlideSecurity
    GlideExecutor --> GlideMemory
    GlideExecutor --> GlideConnectors
    GlideExecutor --> GlideAccessibility
    GlideExecutor --> GlidePerception
    GlideExecutor --> GlidePlugins
    GlideWorkflows --> GlideCore
    GlideWorkflows --> GlidePlanner
    GlideWorkflows --> GlideExecutor
    GlideWorkflows --> GlideMemory
    GlideScheduler --> GlideCore
    GlideScheduler --> GlideWorkflows
    GlideScheduler --> GlideMemory
    GlideUI --> GlideCore
    GlideUI --> GlideSecurity
    GlideUI --> GlideMemory
    GlideUI --> GlideModels
    GlideUI --> GlideVoice
    GlideUI --> GlidePlanner
    GlideUI --> GlideExecutor
    GlideUI --> GlideWorkflows
    GlideUI --> GlideScheduler
    GlideUI --> GlideDiagnostics
```

---

## 4. Mapping to the 25 Required Modules

| # | Required Module | Package / Service Location |
|---|---|---|
| 1 | Desktop Application | `apps/macos/GlideApp` |
| 2 | Floating Command Interface | `packages/GlideUI` (`FloatingCommandBarView`, `NSPanel` host) |
| 3 | Real-Time Voice Engine | `packages/GlideVoice` + `services/speech` |
| 4 | Screen Perception Engine | `packages/GlidePerception` |
| 5 | Accessibility Engine | `packages/GlideAccessibility` |
| 6 | Intent Recognition Engine | `packages/GlideCore/Intent` (Tier 0 deterministic fast-path) |
| 7 | AI Model Router | `packages/GlideModels` + `services/inference` |
| 8 | Task Planner | `packages/GlidePlanner` |
| 9 | Execution Engine | `packages/GlideExecutor` |
| 10 | Workflow Manager | `packages/GlideWorkflows` |
| 11 | Memory Engine | `packages/GlideMemory` |
| 12 | Context Manager | `packages/GlideMemory/ContextManager.swift` |
| 13 | Permission Manager | `packages/GlideSecurity/PermissionManager.swift` |
| 14 | Security Policy Engine | `packages/GlideSecurity/SecurityPolicyEngine.swift` |
| 15 | Application Connectors | `packages/GlideConnectors` + `connectors/` |
| 16 | Browser Automation Engine | `services/browser` (Playwright bridge) + `GlideConnectors/BrowserConnector` |
| 17 | Background Task Scheduler | `packages/GlideScheduler` |
| 18 | Plugin Manager | `packages/GlidePlugins` |
| 19 | Performance Monitor | `packages/GlideDiagnostics` |
| 20 | Audit and Activity History | `packages/GlideMemory/AuditRepository.swift` |
| 21 | Error Recovery Engine | `packages/GlidePlanner/ErrorRecoveryEngine.swift` |
| 22 | Local Model Manager | `packages/GlideModels/ModelManager.swift` |
| 23 | Settings Manager | `packages/GlideMemory/SettingsStore.swift` |
| 24 | Update Manager | `packages/GlideCore/UpdateManager.swift` |
| 25 | Benchmarking Framework | `packages/GlideDiagnostics/BenchmarkRunner.swift` + `benchmarks/` |

---

## 5. 6-Tier Performance-First Execution Pipeline

Every action declares its capability domain and parameters. `GlideExecutor` evaluates pathways in strict priority order and falls back cleanly only when a higher-priority pathway is unavailable:

1. **Priority 1 — Native Application APIs:** `EventKit` (Calendar/Reminders), `NSWorkspace` (app launching/switching), `FileManager` (atomic file operations), Fusion Python Add-in IPC, spreadsheet parser/writer.
2. **Priority 2 — Deterministic Local Operations (Tier 0, zero LLM calls):** Regex/grammar-compiled command parser for app launch, URL opening, folder creation, file rename/move/search, math evaluation, volume/brightness, mode switching, stop/pause/resume/undo.
3. **Priority 3 — Application Scripting:** Validated Apple Events / `NSAppleScript` templates (never raw AI-generated shell/AppleScript without parameterization and policy validation) and macOS Shortcuts (`shortcuts run`).
4. **Priority 4 — Semantic Accessibility Interaction:** `AXUIElement` tree inspection, role/label/identifier resolution, cached element validation (checking PID, window title, role, enabled state before clicking/typing).
5. **Priority 5 — Browser DOM Automation:** Dedicated Playwright Node.js automation service (`services/browser`) communicating over authenticated newline-delimited JSON IPC using ARIA roles, labels, and stable DOM selectors with isolated automation profiles.
6. **Priority 6 — Visual Computer Control:** `ScreenCaptureKit` region capture + `VNRecognizeTextRequest` OCR + VLM reasoning only when no semantic or API pathway exists.

---

## 6. Hardware-Adaptive Memory & Thermal Profiles

| Detected Unified Memory | Recommended Tier 1 (Intent/Fast) | Recommended Tier 2 (Reasoning) | Tier 3 (Vision) | Residency Policy |
|---|---|---|---|---|
| **16 GB** (MacBook Air M4 base) | Gemma 4 E2B (4-bit, ~1.5 GB) or Qwen 3.5 1.7B (~1.2 GB) | Qwen 3.5 9B (4-bit MLX, ~5.5 GB) | On-demand only (evict Tier 2 first) | Keep Tier 1 warm; unload Tier 2 after 5 min idle or on memory pressure |
| **24 GB** | Gemma 4 E4B (4-bit, ~2.8 GB) | Qwen 3.5 14B / Qwen 3.8 27B (4-bit MLX) | Gemma 4 12B Unified / Qwen-VL | Keep Tier 1 + Tier 2 warm; evict on `.serious` thermal state |
| **32 GB+** | Gemma 4 E4B (4-bit) | 27B–32B 4-bit MLX | Dedicated warm VLM | Full warm residency with dynamic KV cache compression |

---

## 7. Security & Emergency Stop Architecture

- **Emergency Stop Shortcut:** `Command + Control + Option + .` (chosen to avoid conflicts with macOS Force Quit `Cmd+Opt+Esc`, Spotlight `Cmd+Space`, and standard app shortcuts; user-configurable).
- **Independent Kill Path:** `EmergencyStopController` holds an atomic/lock-protected generation token and cancellation callbacks completely outside the AI inference loop. Triggering emergency stop cancels all active `Task` handles, halts executor dispatch gates, stops TTS playback, and marks running tasks `.cancelled` in under 100 ms.
- **Credential Isolation:** Secrets (cloud API keys, OAuth tokens) are stored exclusively in macOS Keychain (`SecItemAdd`/`SecItemCopyMatching`) and never persisted in SQLite, JSON configs, or logs. `SensitiveDataRedactor` strips bearer tokens, API keys, credit card numbers, private key blocks, and OTP codes before any text enters memory or audit logs.
- **Prompt Injection Defense:** External data carries `ContentTrust.untrustedExternal`. `SecurityPolicyEngine` checks data provenance and blocks automatic execution of high-risk actions triggered from untrusted sources.

---

## 8. Database Schema & Persistence

SQLite 3 with WAL mode, `PRAGMA foreign_keys = ON`, FTS5 virtual tables, and transactional versioned migrations (`database/migrations/001_initial_schema.sql`). All 25 required tables are defined with strict foreign keys, indexes, retention policies, integrity check (`PRAGMA integrity_check`), and backup/restore utilities.
