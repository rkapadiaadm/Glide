# Contributing to Project Glide

1. Follow the strictly acyclic module graph defined in `docs/architecture/ARCHITECTURE.md`.
2. Keep AI reasoning (`GlideModels`, `GlidePlanner`) strictly separated from privileged OS execution (`GlideExecutor`, `GlideConnectors`).
3. Gate macOS-only frameworks (`AppKit`, `SwiftUI`, `AXUIElement`, `ScreenCaptureKit`, `Vision`, `EventKit`, `AVFoundation`, `Speech`, `Security`, `IOKit`) behind `#if os(macOS)` so cross-platform packages compile and pass `swift test` on both macOS and Linux CI.
4. Never fabricate benchmark numbers or mark unverified platform-specific features as verified.
5. Add unit/integration tests in `tests/GlideTests/` and update `DEVELOPMENT_STATUS.md` and `tasks.json`.
