# Third-Party Notices

Project Glide is an original implementation. The following open-source libraries, runtimes, and toolchains are integrated or supported by Glide under their respective commercial-friendly licenses:

| Component | License | Usage in Glide |
|---|---|---|
| Swift Standard Library & Foundation | Apache License 2.0 | Core application and packages |
| SQLite 3 (system `libsqlite3`) | Public Domain | Local relational storage, FTS5 full-text search, migrations, undo journal |
| Playwright (`playwright-core`) | Apache License 2.0 | Isolated browser DOM automation service (`services/browser`) |
| `ml-explore/mlx-swift` & `mlx-swift-lm` | MIT License | Optional native Apple Silicon MLX local inference backend |
| `ggml-org/llama.cpp` | MIT License | Optional local GGUF LLM inference runtime (`llama-server`) |
| `ggml-org/whisper.cpp` | MIT License | Optional local speech-to-text transcription runtime |
| Open-weight model families (Qwen / Apache 2.0, Phi-4 / MIT, Gemma 4 / Gemma Terms of Use) | Model-specific | User-downloaded local models declared in `models/manifests/models.json` |

No proprietary source code, branding, or protected assets from third-party assistants are used in Glide.
