# Project Glide `v1.0.0-rc1` — Morning Test Checklist (MacBook Air M4)

Good morning! Everything was built, tested (`28/28` Swift tests, `3/3` Rust release kernel tests, `28/28` benchmarked workloads `>=10x`), and verified on Apple Silicon `macos-15-arm64` CI overnight.

---

## Step 1 — Get Glide onto Your MacBook Air M4

### Option A: Pull & Build From Source (Recommended for Full CLI + Benchmarks)
```bash
git clone https://github.com/rkapadiaadm/Glide.git
# or if already cloned: cd Glide && git pull origin main
cd Glide
./scripts/setup/setup.sh
./scripts/test/run_tests.sh
./scripts/build/build_macos_app.sh
open dist/Glide.app
```

### Option B: Download Prebuilt DMG Directly from GitHub Actions
1. Open https://github.com/rkapadiaadm/Glide/actions
2. Click the latest green **`Glide CI (Apple Silicon macOS + Linux)`** run.
3. Download **`Glide-macOS-arm64-rc1-dmg`** (`Glide-1.0.0-rc1-arm64.dmg`).
4. Mount the DMG and drag `Glide.app` to Applications. *(Because it is ad-hoc signed without an Apple Developer ID certificate, right-click → **Open** the first time.)*

---

## Step 2 — 5-Minute End-to-End Test Walkthrough

1. **Floating Command Bar & Menu Bar:**
   - Look for the floating pill near the top-center of your screen (draggable!) and the wind icon in your macOS Menu Bar.
   - Press **`Option + Space`** to toggle visibility; click the expand button to open the full Dashboard.
2. **Tier 0 Deterministic Commands (Zero-LLM, <20 ms):**
   - Type `Calculate (125 * 4) + 50 / 2` → verifies `525.0` instantly.
   - Type `Create folder /tmp/glide_morning_test` → creates the real folder on disk.
   - Type `Undo the last change` → removes `/tmp/glide_morning_test` via the SQLite Operation Journal.
3. **Persistent Memory & Private Mode:**
   - Type `Remember that whenever I ask for a spreadsheet, use CAD as the default currency` → open the **Memory** tab and search `CAD` to see the FTS5 + semantic match.
   - Type `Switch to private mode` → confirm memory storage and cloud calls are blocked.
   - Type `Switch to act mode` to return to normal operation.
4. **Workflow Studio, Teach Glide & Background Scheduler:**
   - Open **Workflow Studio** → create a workflow (or click **Start Teach Glide Recording**, run a command, and click **Stop & Compile Recording**) → click **Run**.
   - Open **Scheduler** → schedule the workflow and click **Run Scheduler Tick Now**.
   - Quit `Glide.app` (`Cmd+Q`) and relaunch → confirm your permissions, memories, workflows, and scheduled jobs persist across restarts!
5. **Emergency Stop (<1 ms):**
   - Click the red **Stop** button or press **`Command + Control + Option + .`** → confirms immediate halt independent of AI models.
6. **Connect Local Apple Silicon AI (Optional, 100% Offline):**
   - Run `./services/inference/setup_local_ai.sh` to see your RAM-tailored MLX / Ollama / llama.cpp recommendations.
   - Start Ollama (`ollama serve`) or SwiftLM/MLX (`127.0.0.1:8000/v1`), then click **Probe Local Inference Servers** in the **AI Models** tab!
7. **Run Native M4 Benchmarks (Including Scenarios #1 Open Safari & #17 Switch Apps):**
   ```bash
   swift run glide hardware
   swift run glide benchmark
   ```
   Inspect the newly generated native M4 report at `benchmarks/reports/LATEST_BENCHMARK_REPORT.md`.
