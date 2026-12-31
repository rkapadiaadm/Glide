# ADR-003: Cross-Platform Verification Strategy and macOS Native Boundary

**Date:** 2026-12-30  
**Status:** Accepted

## Context

Initial development and CI execution occur on an Ubuntu 24.04 x86_64 host with Swift 6, SQLite 3, Node.js 22, and Playwright, while the primary deployment target is Apple Silicon macOS (MacBook Air M4) running SwiftUI, AppKit, AXUIElement, ScreenCaptureKit, Vision, EventKit, Speech, and MLX.

## Decision

1. **Strict Platform Abstraction Boundary:**
   - Every macOS-specific capability (`AppKit`, `SwiftUI`, `AXUIElement`, `ScreenCaptureKit`, `Vision`, `AVFoundation`, `Speech`, `EventKit`, `Carbon`, `Security`, `IOKit`) is placed behind a typed Swift protocol and compiled conditionally with `#if os(macOS)`.
   - The complete macOS native implementation (Floating Command Bar `NSPanel`, Menu Bar extra, SwiftUI Dashboard/Workflow Studio/Memory/Models/Activity/Settings/Onboarding, `AXUIElement` tree inspector, `ScreenCaptureKit` + `Vision` OCR engine, `AVAudioEngine` + `SFSpeechRecognizer` + `AVSpeechSynthesizer` voice engine, `EventKit` Calendar/Reminders connector, `NSWorkspace` / `NSAppleScript` Finder/Safari/TextEdit connectors, `Security` Keychain store, `IOKit` battery/thermal monitor, `Carbon` global hotkey & emergency stop) is written as full production Swift source under `apps/macos` and `#if os(macOS)` files inside each package.
2. **Real Execution & Verification on Linux CI:**
   - All core Swift packages (`GlideCore`, `GlideDiagnostics`, `GlideSecurity`, `GlideMemory`, `GlideModels`, `GlideVoice`, `GlideAccessibility`, `GlidePerception`, `GlideConnectors`, `GlidePlugins`, `GlidePlanner`, `GlideExecutor`, `GlideWorkflows`, `GlideScheduler`, `GlideCLI`) compile and execute natively under Swift 6 on Linux.
   - Real file system operations, real SQLite FTS5 + vector memory, real OpenAI-compatible HTTP inference integration, real Playwright browser automation, real cron/file-watch background scheduler, real out-of-process plugin execution, and real performance benchmarks run and pass on Linux.
3. **Transparent Verification Classification:**
   - Every feature is explicitly tracked in `DEVELOPMENT_STATUS.md` and `tasks.json`.
   - Any `#if os(macOS)` UI/AppKit/Metal/AXUIElement/ScreenCaptureKit feature is classified as **Implemented but awaiting verification** until compiled and tested on an Apple Silicon macOS host.
   - No benchmark result is ever fabricated; Linux CI benchmarks are labeled with exact host hardware specs, and macOS Apple Silicon benchmarks remain pending until measured on target hardware.
