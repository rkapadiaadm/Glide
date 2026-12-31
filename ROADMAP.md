# Project Glide — Roadmap

## Phase 0 — Environment & Architecture
- [x] Hardware & toolchain inspection
- [x] Framework documentation & commercial license verification (ADR-001..003)
- [x] Monorepo architecture & 25-table SQLite schema
- [x] Persistent development trackers (`DEVELOPMENT_STATUS.md`, `tasks.json`)

## Phase 1 — Functional Desktop Foundation
- [x] Core Swift 6 packages, deterministic Tier 0 intent engine, emergency stop
- [x] Authorized file operations, app launcher abstraction, settings, security policy
- [x] Native macOS SwiftUI/AppKit app shell, floating command bar, menu bar, onboarding (implemented; awaiting macOS Apple Silicon verification)

## Phase 2 — Voice & Local AI
- [x] Voice Activity Detection (RMS/ZCR energy VAD), streaming partial transcript buffer, interruption & wake-word state machine, AVFoundation/Speech/AVSpeechSynthesizer macOS bindings
- [x] Model Manager, hardware-adaptive 16/24/32+ GB selector, 6 routing modes, OpenAI-compatible/Ollama/llama.cpp/MLX providers

## Phase 3 — Intelligent Computer Interaction
- [x] Semantic Accessibility tree model, validated element cache, macOS `AXUIElement` backend
- [x] Multimodal Screen Perception, changed-region diffing, guidance overlay model, macOS `ScreenCaptureKit` + `Vision` OCR backend
- [x] Playwright DOM browser automation service (`services/browser`) verified on real local HTML forms

## Phase 4 — Planning & Persistent Memory
- [x] Typed DAG Task Planner, 11-state task state machine, checkpoints, exponential backoff + circuit breaker recovery
- [x] SQLite FTS5 + local embedding semantic memory engine, deduplication, versioning, provenance, expiration, project isolation, export/import, undo journal, audit trail

## Phase 5 — Automation Platform
- [x] Typed Workflow Engine, Teach Glide recorder & variable extractor, workflow compiler
- [x] Background Scheduler (one-time, daily/weekly/monthly, interval, file/folder watch, missed-run policies)
- [x] Isolated subprocess Plugin SDK + example plugins
- [x] Standardized Application Connectors (Finder, TextEdit, Calendar, Reminders, Safari/Chrome, Spreadsheet CSV/table processor, Autodesk Fusion Python bridge)

## Phase 6 — Performance Optimization & Benchmarking
- [x] Reproducible 30-scenario benchmarking framework reporting p50, p95, p99, warm/cold latency, speedup ratio
- [x] Linux CI benchmark measurements (honest host-labeled results)
- [ ] Apple Silicon MacBook Air M4 native profiling & thermal/battery measurements (requires macOS M4 hardware)

## Phase 7 — Production Hardening & Packaging
- [x] Comprehensive automated test suite (unit, integration, security, privacy, cancellation, recovery, migrations, plugins, browser)
- [x] macOS `.app` bundle, `.dmg` packager, signing/notarization preparation scripts, user/install/troubleshooting docs
- [ ] Apple Developer ID signing & notarization on macOS release runner

## Phase 8 — Cross-Platform Expansion
- [x] Portable Swift 6 core verified on Linux x86_64
- [ ] Linux AT-SPI2 accessibility integration & native GTK/Wayland shell
- [ ] Windows 11 UI Automation & WinUI 3 shell
- [ ] Companion iOS / Android remote controller
