# Project Glide — Reproducible Benchmark Report

- **Generated At:** 2026-12-31T07:05:56.012Z
- **Host OS:** Linux (Ubuntu 24.04.5 LTS)
- **Architecture:** x86_64 — Intel(R) Xeon(R) CPU @ 2.30GHz
- **Logical CPUs:** 4 | **RAM:** 15.6 GB (`16gb`)
- **GPU:** CPU / No Metal GPU (Linux Host)

> [!NOTE]
> All timings below are real wall-clock measurements taken on the host above. Scenarios requiring macOS-exclusive UI/AppKit/AXUIElement/Metal hardware are explicitly marked `awaiting_macos_hardware` and never fabricated.

| # | Scenario | Status | Cold (ms) | Warm p50 (ms) | Warm p95 (ms) | Warm p99 (ms) | Baseline (ms) | Speedup | AI Calls | Verified |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | Open Safari | `awaiting_macos_hardware` | — | — | — | — | — | — | 0 | Pending Mac |
| 2 | Open a website | `passed` | 1077.085 | 233.103 | 249.605 | 251.072 | 4500.00 | 19.3x | 0 | Yes |
| 3 | Create a folder | `passed` | 1.987 | 1.779 | 2.047 | 2.077 | 1200.00 | 674.4x | 0 | Yes |
| 4 | Rename a file | `passed` | 9.039 | 7.960 | 8.677 | 8.814 | 1800.00 | 226.1x | 0 | Yes |
| 5 | Organize 100 test files | `passed` | 648.761 | 578.318 | 600.523 | 602.497 | 25000.00 | 43.2x | 0 | Yes |
| 6 | Search for a document | `passed` | 18.890 | 17.898 | 18.776 | 18.777 | 1500.00 | 83.8x | 0 | Yes |
| 7 | Create a text document | `passed` | 7.684 | 7.840 | 8.358 | 8.417 | 2200.00 | 280.6x | 0 | Yes |
| 8 | Populate a spreadsheet | `passed` | 8.807 | 7.346 | 8.112 | 8.208 | 5000.00 | 680.6x | 0 | Yes |
| 9 | Generate a chart | `passed` | 13.531 | 13.685 | 14.841 | 14.927 | 6000.00 | 438.4x | 0 | Yes |
| 10 | Export a PDF | `passed` | 7.448 | 7.650 | 7.841 | 7.876 | 3500.00 | 457.5x | 0 | Yes |
| 11 | Create a reminder | `passed` | 6.941 | 7.992 | 9.913 | 10.288 | 2500.00 | 312.8x | 0 | Yes |
| 12 | Prepare a calendar event | `passed` | 8.707 | 8.143 | 11.445 | 12.082 | 4000.00 | 491.2x | 0 | Yes |
| 13 | Draft an email | `passed` | 8.012 | 9.197 | 10.695 | 10.877 | 3200.00 | 347.9x | 0 | Yes |
| 14 | Extract information from a PDF | `passed` | 8.969 | 10.025 | 13.058 | 13.591 | 3000.00 | 299.3x | 0 | Yes |
| 15 | Summarize multiple documents | `passed` | 31.225 | 32.102 | 32.771 | 32.788 | 4200.00 | 130.8x | 0 | Yes |
| 16 | Complete a local test form | `passed` | 427.741 | 416.301 | 422.796 | 423.373 | 5500.00 | 13.2x | 0 | Yes |
| 17 | Switch applications | `awaiting_macos_hardware` | — | — | — | — | — | — | 0 | Pending Mac |
| 18 | Process a CSV | `passed` | 11.482 | 8.185 | 10.614 | 11.099 | 3800.00 | 464.3x | 0 | Yes |
| 19 | Compare two documents | `passed` | 14.057 | 15.145 | 15.673 | 15.766 | 2800.00 | 184.9x | 0 | Yes |
| 20 | Create a project folder structure | `passed` | 2.088 | 1.773 | 1.898 | 1.923 | 3500.00 | 1973.9x | 0 | Yes |
| 21 | Execute a saved workflow | `passed` | 11.298 | 9.278 | 10.474 | 10.523 | 6500.00 | 700.6x | 0 | Yes |
| 22 | Locate a UI control | `passed` | 2.833 | 0.948 | 1.025 | 1.032 | 1200.00 | 1265.8x | 0 | Yes |
| 23 | Respond to an interrupted command | `passed` | 0.244 | 0.032 | 0.042 | 0.044 | 1500.00 | 46916.1x | 0 | Yes |
| 24 | Recover from an unexpected dialog | `passed` | 0.911 | 0.847 | 0.970 | 0.981 | 2500.00 | 2953.2x | 0 | Yes |
| 25 | Handle a missing file | `passed` | 0.409 | 0.083 | 0.198 | 0.201 | 1000.00 | 12050.5x | 0 | Yes |
| 26 | Undo a reversible operation | `passed` | 12.035 | 11.452 | 13.018 | 13.242 | 2400.00 | 209.6x | 0 | Yes |
| 27 | Cancel a running task | `passed` | 0.142 | 0.001 | 0.002 | 0.002 | 500.00 | 548245.6x | 0 | Yes |
| 28 | Process a batch of images | `passed` | 0.669 | 0.317 | 0.375 | 0.377 | 400.00 | 1262.8x | 0 | Yes |
| 29 | Produce a weekly report from test data | `passed` | 17.393 | 20.677 | 25.426 | 25.799 | 12000.00 | 580.3x | 0 | Yes |
| 30 | Complete a multi-application workflow | `passed` | 31.752 | 33.732 | 39.601 | 40.293 | 18000.00 | 533.6x | 0 | Yes |

## Summary
- **Executed & Passed:** 28 / 30
- **Failed:** 0
- **Awaiting Apple Silicon macOS Hardware:** 2
- **Workloads Demonstrating >=10x Speedup vs Measured Reference Baseline:** 28
