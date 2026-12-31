# Project Glide — Application Connector Capability Matrix

Every connector capability below is explicitly classified according to Section 15 and Section 3 (no unsupported features promised).

| Application / Connector | Action Type | Execution Pathway | Status Classification | Notes |
|---|---|---|---|---|
| **Finder & Filesystem** | `file.create_folder`, `file.rename`, `file.move`, `file.organize_by_type`, `file.search`, `file.create_project_structure`, `file.delete` | Priority 1 (Native API) | **Implemented and verified** | No-overwrite guard, post-action verification, SQLite undo journal rollback |
| **TextEdit & Documents** | `document.write`, `document.read`, `document.compare`, `document.summarize_batch`, `document.export_pdf`, `document.extract_pdf_text` | Priority 1 / 2 | **Implemented and verified** | Atomic write with `.glide.bak` backup preservation, parallel batch read, native PDF 1.4 export & extraction |
| **Spreadsheets & CSV** | `spreadsheet.write`, `spreadsheet.process_csv`, `spreadsheet.generate_chart` | Priority 1 (Native API) | **Implemented and verified** | Backup preservation, SUM/AVG/MIN/MAX/COUNT, CAD/USD currency formatting, SVG bar chart generation |
| **Calendar** | `calendar.create_event` | Priority 1 (`EventKit` on macOS / `.ics` cross-platform) | **Implemented and verified** (`.ics` verified; macOS `EKEventStore` build-verified on macOS 15 arm64, interactive permission awaiting local Mac) | Never forces unauthorized access |
| **Reminders** | `reminders.create` | Priority 1 (`EventKit` on macOS / local JSON store) | **Implemented and verified** (local store verified; macOS `EKEventStore` build-verified on macOS 15 arm64) | Reversible local rollback supported |
| **Mail (Draft Only)** | `mail.draft` | Priority 2 (Deterministic Local) | **Implemented and verified** | Creates local `.eml` draft; sending external mail is classified `HIGH RISK` and requires explicit approval |
| **Safari / Chrome (Playwright DOM)** | `browser.open_url`, `browser.fill_form`, `browser.inspect_dom` | Priority 5 (Playwright ARIA/DOM) | **Implemented and verified** | Persistent warm Chromium worker with isolated `BrowserContext` per call (`13.2x`–`19.3x` speedup verified) |
| **Safari / Notes / System Volume / Shortcuts** | `safari.active_tab`, `notes.create`, `system.volume`, `shortcuts.run` | Priority 3 (Parameterized Apple Events & Shortcuts) | **Implemented and build-verified on macOS 15 arm64** (awaiting local interactive Mac verification) | Strictly parameterized templates — zero arbitrary script injection |
| **macOS Application Control** | `app.open`, `app.switch` | Priority 1 (`NSWorkspace`) | **Implemented and build-verified on macOS 15 arm64** (awaiting local interactive Mac verification) | Requires explicit app authorization |
| **Semantic UI Accessibility** | `accessibility.*`, `ui.*` | Priority 4 (`AXUIElement` + `ValidatedElementCache`) | **Implemented and verified** (cache/provider verified; live `AXUIElement` build-verified on macOS 15 arm64) | Caches live handles + screen bounds for guidance overlays |
| **Autodesk Fusion** | `fusion.generate_extrusion_script` | Priority 1 (Fusion Python API generator) | **Implemented and verified** | Validates positive dimensions <= 10,000 mm, converts mm → cm, generates previewable Fusion API Python script |
| **Blender 3D** | `blender.generate_scene_script` | Priority 1 (Blender `bpy` Python generator) | **Implemented and verified** | Validates positive scale factors and generates glTF export script |
| **DaVinci Resolve / Final Cut Pro** | `video.generate_subtitles_srt`, `video.generate_fcpxml_timeline` | Priority 1 (SRT & FCPXML 1.10) | **Implemented and verified** | Produces importable SubRip `.srt` and FCPXML 1.10 timelines |
| **Google Workspace / Excel COM / Notion / VS Code / GitHub / OBS Studio** | Extended productivity connectors | Plugin SDK / MCP / OAuth APIs | **Planned** | Extensible via isolated subprocess plugins (`GlidePlugins`) |
