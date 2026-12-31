# Project Glide — Reproducible Benchmark Report

- **Generated At:** 2026-12-31T07:01:48.732Z
- **Host OS:** Linux (Ubuntu 24.04.5 LTS)
- **Architecture:** x86_64 — Intel(R) Xeon(R) CPU @ 2.30GHz
- **Logical CPUs:** 4 | **RAM:** 15.6 GB (`16gb`)
- **GPU:** CPU / No Metal GPU (Linux Host)

> [!NOTE]
> All timings below are real wall-clock measurements taken on the host above. Scenarios requiring macOS-exclusive UI/AppKit/AXUIElement/Metal hardware are explicitly marked `awaiting_macos_hardware` and never fabricated.

| # | Scenario | Status | Cold (ms) | Warm p50 (ms) | Warm p95 (ms) | Warm p99 (ms) | Baseline (ms) | Speedup | AI Calls | Verified |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | Open Safari | `awaiting_macos_hardware` | — | — | — | — | — | — | 0 | Pending Mac |
| 2 | Open a website | `passed` | 1358.408 | 1380.311 | 1390.899 | 1391.840 | 4500.00 | 3.3x | 0 | Yes |
| 3 | Create a folder | `passed` | 1.948 | 1.788 | 1.862 | 1.871 | 1200.00 | 671.0x | 0 | Yes |
| 4 | Rename a file | `passed` | 11.121 | 8.313 | 9.124 | 9.217 | 1800.00 | 216.5x | 0 | Yes |
| 5 | Organize 100 test files | `passed` | 606.369 | 621.303 | 623.747 | 623.965 | 25000.00 | 40.2x | 0 | Yes |
| 6 | Search for a document | `passed` | 14.838 | 14.034 | 14.629 | 14.743 | 1500.00 | 106.9x | 0 | Yes |
| 7 | Create a text document | `passed` | 8.136 | 8.307 | 9.969 | 10.271 | 2200.00 | 264.8x | 0 | Yes |
| 8 | Populate a spreadsheet | `passed` | 7.786 | 7.908 | 8.494 | 8.608 | 5000.00 | 632.2x | 0 | Yes |
| 9 | Generate a chart | `passed` | 13.703 | 15.093 | 17.383 | 17.648 | 6000.00 | 397.5x | 0 | Yes |
| 10 | Export a PDF | `passed` | 7.852 | 7.404 | 7.894 | 7.986 | 3500.00 | 472.7x | 0 | Yes |
| 11 | Create a reminder | `passed` | 8.377 | 7.808 | 8.533 | 8.669 | 2500.00 | 320.2x | 0 | Yes |
| 12 | Prepare a calendar event | `passed` | 7.661 | 7.753 | 8.698 | 8.760 | 4000.00 | 515.9x | 0 | Yes |
| 13 | Draft an email | `passed` | 7.014 | 7.288 | 8.119 | 8.162 | 3200.00 | 439.1x | 0 | Yes |
| 14 | Extract information from a PDF | `passed` | 10.152 | 9.254 | 10.330 | 10.485 | 3000.00 | 324.2x | 0 | Yes |
| 15 | Summarize multiple documents | `passed` | 31.194 | 32.839 | 35.622 | 35.813 | 4200.00 | 127.9x | 0 | Yes |
| 16 | Complete a local test form | `passed` | 1447.138 | 1627.805 | 1647.911 | 1649.699 | 5500.00 | 3.4x | 0 | Yes |
| 17 | Switch applications | `awaiting_macos_hardware` | — | — | — | — | — | — | 0 | Pending Mac |
| 18 | Process a CSV | `passed` | 11.017 | 9.036 | 11.827 | 12.205 | 3800.00 | 420.6x | 0 | Yes |
| 19 | Compare two documents | `passed` | 14.552 | 14.802 | 15.082 | 15.132 | 2800.00 | 189.2x | 0 | Yes |
| 20 | Create a project folder structure | `passed` | 1.452 | 1.490 | 3.745 | 4.187 | 3500.00 | 2349.6x | 0 | Yes |
| 21 | Execute a saved workflow | `passed` | 11.227 | 9.611 | 10.533 | 10.558 | 6500.00 | 676.3x | 0 | Yes |
| 22 | Locate a UI control | `passed` | 1.181 | 0.827 | 0.907 | 0.919 | 1200.00 | 1450.7x | 0 | Yes |
| 23 | Respond to an interrupted command | `passed` | 0.161 | 0.033 | 0.042 | 0.043 | 1500.00 | 45569.2x | 0 | Yes |
| 24 | Recover from an unexpected dialog | `passed` | 0.851 | 0.844 | 0.930 | 0.943 | 2500.00 | 2960.5x | 0 | Yes |
| 25 | Handle a missing file | `passed` | 0.368 | 0.082 | 0.109 | 0.112 | 1000.00 | 12209.7x | 0 | Yes |
| 26 | Undo a reversible operation | `passed` | 9.887 | 12.534 | 12.799 | 12.831 | 2400.00 | 191.5x | 0 | Yes |
| 27 | Cancel a running task | `passed` | 0.195 | 0.001 | 0.002 | 0.002 | 500.00 | 552486.1x | 0 | Yes |
| 28 | Process a batch of images | `passed` | 0.313 | 0.283 | 0.316 | 0.318 | 400.00 | 1411.7x | 0 | Yes |
| 29 | Produce a weekly report from test data | `passed` | 19.233 | 18.032 | 19.080 | 19.148 | 12000.00 | 665.5x | 0 | Yes |
| 30 | Complete a multi-application workflow | `passed` | 31.640 | 36.440 | 39.305 | 39.574 | 18000.00 | 494.0x | 0 | Yes |

## Summary
- **Executed & Passed:** 28 / 30
- **Failed:** 0
- **Awaiting Apple Silicon macOS Hardware:** 2
- **Workloads Demonstrating >=10x Speedup vs Measured Reference Baseline:** 26
