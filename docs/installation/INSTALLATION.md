# Project Glide — Installation & Troubleshooting Guide

## Requirements

### Primary Target (macOS Apple Silicon — MacBook Air M4 Baseline)
- **Hardware:** Apple Silicon Mac (M1 / M2 / M3 / M4), 16 GB, 24 GB, or 32 GB+ Unified Memory.
- **OS:** macOS 15.0 (Sequoia) or later.
- **Build Toolchain (from source):** Xcode 16+ / Swift 6.0+, Node.js 20+ (optional, for Playwright browser automation).

### Cross-Platform CLI & CI Host (Linux Ubuntu 24.04)
- Swift 6.x (`swiftly`), `libsqlite3-dev`, Node.js 20+ (optional for Playwright).

---

## Quick Start (Build & Test from Source)

```bash
git clone https://github.com/rkapadiaadm/Glide.git
cd Glide
./scripts/setup/setup.sh
./scripts/test/run_tests.sh
```

### Build Native macOS Application (`Glide.app` and `Glide.dmg`)
Run on an Apple Silicon Mac:
```bash
./scripts/build/build_macos_app.sh
open dist/Glide.app
```

#### Code Signing & Notarization (Release Distribution)
When Apple Developer credentials are available:
```bash
export APPLE_DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)"
export APPLE_NOTARY_PROFILE="glide-notary-profile"
./scripts/build/build_macos_app.sh
```
Without these variables, the script produces an ad-hoc signed local development build (`Glide.app` and `Glide-1.0.0-rc1-arm64.dmg`) and does **not** perform notarization.

---

## First-Launch Onboarding & Permissions (macOS)

Glide requests least-privilege permissions explicitly during onboarding:
1. **Accessibility** (`System Settings > Privacy & Security > Accessibility`): required for Priority 4 semantic UI inspection and control.
2. **Screen Recording** (`System Settings > Privacy & Security > Screen & System Audio Recording`): required only for Priority 6 OCR/visual fallback and changed-region screen monitoring.
3. **Microphone & Speech Recognition**: optional; required only for voice commands. Raw audio recordings are not persisted by default.
4. **Authorized Folders & Applications**: configured explicitly inside Glide Settings before any file or application mutations are allowed.

---

## Google Gemini Cloud AI Setup (Optional)

Glide integrates directly with the official Google Gemini Interactions API (`POST https://generativelanguage.googleapis.com/v1/interactions`):
1. Open [Google AI Studio API Keys](https://aistudio.google.com/apikey) and sign in with your Google account (AI Studio automatically creates a project and API key for new users, or click **Create API key**).
2. Open **Glide → Expand Dashboard → AI Models**.
3. Under **Google Gemini (Cloud AI)**, choose your preferred Gemini model (`gemini-helium` recommended default, `gemini-4-neon`, `gemini-4-carbon`, or `gemini-3.5-flash-lite`), paste your API key, and click **Save & Enable Gemini** (stored securely in macOS Keychain, never SQLite).
4. Click **Test Gemini** to verify live connectivity. Switch **Routing Policy** to `Local Only` or **Operating Mode** to `Private` at any time to block all external cloud requests.

---

## Local AI Model Setup (Optional, Zero Cloud Dependency)

Glide connects to any local OpenAI-compatible inference server (`SwiftLM` for native Apple Silicon MLX, `llama-server` from `llama.cpp`, or `Ollama`) without requiring cloud keys:
- **16 GB Mac:** Recommended Tier 1 `gemma-4-e2b-it-4bit-mlx`, Tier 2 `qwen-3.5-9b-instruct-4bit-mlx`.
- **24 GB Mac:** Recommended Tier 1 `gemma-4-e4b-it-4bit-mlx`, Tier 2 `qwen-3.5-14b-instruct-4bit-mlx`.
- **32 GB+ Mac:** Recommended Tier 2 `qwen-3.8-27b-instruct-4bit-mlx`, Tier 3 `gemma-4-12b-unified-4bit-mlx`.

---

## Uninstallation

1. Quit Glide from the menu bar (`Quit Glide`).
2. Remove `/Applications/Glide.app`.
3. Optionally remove local database and caches:
   ```bash
   rm -rf ~/.glide
   ```
4. Revoke Glide permissions in `System Settings > Privacy & Security` (Accessibility, Screen Recording, Microphone, Automation).

---

## Troubleshooting

- **macOS 27 / Command Line Tools Build Issues:** Glide avoids `@State` SwiftUI macros (which require full Xcode's `SwiftUIMacros` plugin) and imports `Combine` explicitly for Swift 6.2+/6.4 (SE-0444), so it builds with standalone Command Line Tools as well as full Xcode. If upgrading from an earlier commit, clear stale SwiftBuild cache with `rm -rf .build` before running `./scripts/build/build_macos_app.sh`.
- **Accessibility Permission Denied:** Open `System Settings > Privacy & Security > Accessibility`, toggle Glide off and back on after rebuilding a new local binary.
- **Playwright Browser Automation Fails:** Run `cd services/browser && npm install` and ensure Chromium is installed (`npx playwright install chromium`).
- **Database Integrity Warning:** Run `glide doctor` to execute `PRAGMA integrity_check` and verify all 25 tables.
- **Emergency Stop Triggered:** Press `Command + Control + Option + .` or click the red Stop button in the Floating Command Bar. Click Resume or reset to re-arm execution.
