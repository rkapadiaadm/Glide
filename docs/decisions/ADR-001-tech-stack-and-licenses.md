# ADR-001: Technology Stack, Apple Silicon Compatibility, and Commercial License Audit

**Date:** 2026-12-30  
**Status:** Accepted

## Context

Glide requires ultra-low latency (<50 ms UI/dispatch, <20 ms deterministic intent), fanless thermal efficiency on MacBook Air M4 (16/24/32 GB unified memory), native macOS system integration, local-first AI inference, reliable browser automation, and clean commercial redistribution licensing.

## Verified Technology & License Matrix

| Component | Selected Technology | Apple Silicon Support | License | Commercial Redistribution |
|---|---|---|---|---|
| Core & macOS App | Swift 6.x, SwiftUI, AppKit, Swift Concurrency | Native ARM64 + Metal | Apache 2.0 (Swift runtime) / Apple System SDKs | Permitted |
| Database & FTS5 | System `libsqlite3` (C API wrapped in Swift) | Native ARM64 | Public Domain | Permitted, zero attribution burden |
| Local LLM / VLM (Primary macOS) | `ml-explore/mlx-swift` & `mlx-swift-lm` + OpenAI-compatible local server (`SwiftLM` / `ollama` / `llama-server`) | First-class Apple Silicon Metal & unified memory | MIT | Permitted (retain notice) |
| Local LLM (Cross-platform fallback) | `llama.cpp` (`llama-server`) | First-class Metal + ARM NEON | MIT | Permitted (retain notice) |
| Local Speech-to-Text | `whisper.cpp` (v1.9.x) + Apple `Speech` framework | Metal GPU + optional Core ML ANE encoder | MIT (`whisper.cpp`) / Apple SDK | Permitted (retain notice) |
| Local Text-to-Speech | Apple `AVSpeechSynthesizer` (native, zero RAM overhead) | Native ARM64 | Apple System SDK | Permitted |
| Screen Perception | `ScreenCaptureKit`, Apple `Vision` (`VNRecognizeTextRequest`), `AXUIElement` | Hardware-accelerated Apple Silicon | Apple System SDK | Permitted |
| Browser Automation | Playwright (`playwright-core` / Node.js 22 service) | Native ARM64 macOS & x86_64/ARM64 Linux | Apache 2.0 | Permitted (retain notice) |
| Performance-Critical Extensions | Rust (`rustc` 1.100+, optional FFI crates where profiled) | Native `aarch64-apple-darwin` | MIT / Apache 2.0 | Permitted |
| Testing | Swift Testing (`Testing`) & `XCTest` | Native Swift 6 | Apache 2.0 | Permitted |

## Local Open-Weight Model Families Evaluated (December 2026)

Model manifests are externalized in `models/manifests/models.json` rather than hardcoded in source code:

- **Qwen 3.5 / Qwen 3 (Alibaba):** Apache 2.0 for core open-weight releases; Qwen 3.5 9B (4-bit MLX, ~5.5 GB) is optimal Tier 2 on 16 GB M4 Macs (~18 tok/s); Qwen 3.5 1.7B/4B suitable for Tier 1.
- **Gemma 4 (Google):** Gemma Terms of Use (commercial use permitted subject to Prohibited Use Policy); Gemma 4 E2B (~1.5 GB) and E4B (~2.8 GB) excel for Tier 1 warm residency; Gemma 4 12B Unified supports multimodal vision/audio on 24 GB+ Macs.
- **Phi-4 (Microsoft):** MIT License; strong structured reasoning in compact footprint.
- **Llama 4 (Meta):** Llama 4 Community License (verify MAU threshold for commercial distribution).
- **Whisper Large v3 Turbo / Base.en (OpenAI / whisper.cpp):** MIT License; fast local multilingual transcription.

## Decision

1. Use a **zero-external-dependency SwiftPM core** linking directly to system `libsqlite3` so the entire core builds offline, fast, and deterministically on both macOS and Linux CI without third-party supply-chain fragility.
2. Connect to local inference runtimes (`mlx-swift` native binding on macOS, plus universal OpenAI-compatible HTTP client supporting `SwiftLM`, `llama-server`, `Ollama`, and optional user-configured cloud endpoints) through a unified `InferenceProvider` protocol.
3. Isolate browser automation in `services/browser` using Playwright (Apache 2.0) over newline-delimited JSON IPC so browser crashes or heavy DOM workloads never impact the native Glide process.
