# Project Glide — Reproducible Benchmark Report

- **Generated At:** 2026-12-31T07:32:58.270Z
- **Host OS:** Linux (Ubuntu 24.04.5 LTS)
- **Architecture:** x86_64 — Intel(R) Xeon(R) CPU @ 2.30GHz
- **Logical CPUs:** 4 | **RAM:** 15.6 GB (`16gb`)
- **GPU:** CPU / No Metal GPU (Linux Host)

> [!NOTE]
> All timings below are real wall-clock measurements taken on the host above. Scenarios requiring macOS-exclusive UI/AppKit/AXUIElement/Metal hardware are explicitly marked `awaiting_macos_hardware` and never fabricated.

| # | Scenario | Status | Cold (ms) | Warm p50 (ms) | Warm p95 (ms) | Warm p99 (ms) | Baseline (ms) | Speedup | AI Calls | Verified |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | Open Safari | `awaiting_macos_hardware` | — | — | — | — | — | — | 0 | Pending Mac |
| 2 | Open a website | `passed` | 1136.158 | 257.725 | 260.218 | 260.440 | 4500.00 | 17.5x | 0 | Yes |
| 3 | Create a folder | `passed` | 2.474 | 2.670 | 4.841 | 5.256 | 1200.00 | 449.4x | 0 | Yes |
| 4 | Rename a file | `passed` | 11.402 | 10.522 | 12.166 | 12.304 | 1800.00 | 171.1x | 0 | Yes |
| 5 | Organize 100 test files | `passed` | 773.640 | 749.734 | 751.773 | 751.954 | 25000.00 | 33.3x | 0 | Yes |
| 6 | Search for a document | `passed` | 16.513 | 15.545 | 21.200 | 22.046 | 1500.00 | 96.5x | 0 | Yes |
| 7 | Create a text document | `passed` | 9.394 | 9.216 | 9.580 | 9.632 | 2200.00 | 238.7x | 0 | Yes |
| 8 | Populate a spreadsheet | `passed` | 9.038 | 8.899 | 9.446 | 9.456 | 5000.00 | 561.9x | 0 | Yes |
| 9 | Generate a chart | `passed` | 17.178 | 15.147 | 16.419 | 16.447 | 6000.00 | 396.1x | 0 | Yes |
| 10 | Export a PDF | `passed` | 9.148 | 9.400 | 10.381 | 10.567 | 3500.00 | 372.4x | 0 | Yes |
| 11 | Create a reminder | `passed` | 9.028 | 9.886 | 11.676 | 11.851 | 2500.00 | 252.9x | 0 | Yes |
| 12 | Prepare a calendar event | `passed` | 9.352 | 10.516 | 11.465 | 11.566 | 4000.00 | 380.4x | 0 | Yes |
| 13 | Draft an email | `passed` | 10.970 | 9.558 | 10.173 | 10.174 | 3200.00 | 334.8x | 0 | Yes |
| 14 | Extract information from a PDF | `passed` | 10.301 | 10.137 | 10.669 | 10.696 | 3000.00 | 296.0x | 0 | Yes |
| 15 | Summarize multiple documents | `passed` | 33.248 | 37.118 | 37.347 | 37.375 | 4200.00 | 113.2x | 0 | Yes |
| 16 | Complete a local test form | `passed` | 430.754 | 456.038 | 477.688 | 479.613 | 5500.00 | 12.1x | 0 | Yes |
| 17 | Switch applications | `awaiting_macos_hardware` | — | — | — | — | — | — | 0 | Pending Mac |
| 18 | Process a CSV | `passed` | 8.766 | 9.241 | 9.849 | 9.942 | 3800.00 | 411.2x | 0 | Yes |
| 19 | Compare two documents | `passed` | 13.544 | 14.299 | 14.551 | 14.600 | 2800.00 | 195.8x | 0 | Yes |
| 20 | Create a project folder structure | `passed` | 1.869 | 1.558 | 1.793 | 1.821 | 3500.00 | 2247.1x | 0 | Yes |
| 21 | Execute a saved workflow | `passed` | 10.374 | 11.153 | 13.204 | 13.377 | 6500.00 | 582.8x | 0 | Yes |
| 22 | Locate a UI control | `passed` | 1.263 | 0.881 | 0.922 | 0.930 | 1200.00 | 1361.5x | 0 | Yes |
| 23 | Respond to an interrupted command | `passed` | 0.253 | 0.032 | 0.038 | 0.039 | 1500.00 | 46244.9x | 0 | Yes |
| 24 | Recover from an unexpected dialog | `passed` | 0.886 | 0.849 | 0.916 | 0.929 | 2500.00 | 2944.0x | 0 | Yes |
| 25 | Handle a missing file | `passed` | 0.387 | 0.077 | 0.161 | 0.177 | 1000.00 | 12974.2x | 0 | Yes |
| 26 | Undo a reversible operation | `passed` | 11.219 | 9.557 | 10.150 | 10.151 | 2400.00 | 251.1x | 0 | Yes |
| 27 | Cancel a running task | `passed` | 0.146 | 0.001 | 0.002 | 0.002 | 500.00 | 556792.4x | 0 | Yes |
| 28 | Process a batch of images | `passed` | 0.318 | 0.276 | 0.351 | 0.365 | 400.00 | 1450.7x | 0 | Yes |
| 29 | Produce a weekly report from test data | `passed` | 17.703 | 16.278 | 19.031 | 19.349 | 12000.00 | 737.2x | 0 | Yes |
| 30 | Complete a multi-application workflow | `passed` | 31.988 | 34.272 | 34.949 | 35.019 | 18000.00 | 525.2x | 0 | Yes |

## Summary
- **Executed & Passed:** 28 / 30
- **Failed:** 0
- **Awaiting Apple Silicon macOS Hardware:** 2
- **Workloads Demonstrating >=10x Speedup vs Measured Reference Baseline:** 28
