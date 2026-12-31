# Project Glide — User Guide

**Tagline:** Think it. Say it. Done.

## Operating Modes (Switch via Voice, Keyboard, or UI)

| Mode | Purpose | Computer Control | Persistent Memory | Cloud Inference |
|---|---|---|---|---|
| **Ask** | Answer questions & explain screens | Disabled | Allowed | Per routing policy |
| **Guide** | Highlight controls & step-by-step overlays | Disabled | Allowed | Per routing policy |
| **Act** | Execute approved user requests directly | Authorized only | Allowed | Per routing policy |
| **Autopilot** | Run bounded, verified workflows | Authorized only | Allowed | Per routing policy |
| **Teach** | Record semantic demonstrations ("Teach Glide") | Monitored | Allowed | Per routing policy |
| **Private** | Ephemeral local-only session | Authorized only | **Disabled** | **Blocked** |
| **Turbo** | Fast-path deterministic + warm models + safe concurrency | Authorized only | Allowed | Per routing policy |
| **Battery Saver** | Reduced sampling & lightweight Tier 1 models | Authorized only | Allowed | Disabled |

## Deterministic Zero-LLM Commands (Sub-20ms)

- **Apps & Web:** `"Open Safari"`, `"Switch to VS Code"`, `"Open github.com"`
- **Files & Folders:** `"Create folder ~/Work/Q1"`, `"Rename report.txt to final.txt"`, `"Move draft.md to ~/Work/Q1"`, `"Organize ~/Downloads by file type"`, `"Search for invoice in ~/Documents"`
- **Math:** `"Calculate (125 * 4) + 50 / 2"`
- **Control:** `"Stop"`, `"Pause"`, `"Resume"`, `"Cancel that"`, `"Undo the last change"`
- **Modes & Memory:** `"Switch to private mode"`, `"Remember that whenever I ask for a spreadsheet, use CAD as the default currency"`, `"Forget spreadsheet currency"`

## Emergency Stop

Press **`Command + Control + Option + .`** at any moment (or click the global red **Stop** button in the Floating Command Bar or Menu Bar). Emergency Stop operates independently of AI models and immediately halts pending dispatch.

## CLI Usage

```bash
# Inspect detected hardware & RAM tier
swift run glide hardware

# Verify SQLite 25-table schema & integrity
swift run glide doctor

# View verified connector capabilities
swift run glide capabilities

# Execute a command inside an authorized folder
swift run glide run "Create folder /tmp/glide-demo" --allow-folder /tmp/glide-demo

# Run the reproducible 30-scenario benchmark suite
swift run glide benchmark
```
