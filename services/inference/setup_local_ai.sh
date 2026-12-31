#!/usr/bin/env bash
set -euo pipefail

echo "==> Project Glide — Local Apple Silicon AI Inference Setup"

RAM_BYTES=0
if [[ "$(uname -s)" == "Darwin" ]]; then
  RAM_BYTES=$(sysctl -n hw.memsize)
  RAM_GB=$((RAM_BYTES / 1073741824))
  echo "Detected macOS Unified Memory: ${RAM_GB} GB ($(uname -m))"
else
  RAM_KB=$(awk '/MemTotal/ {print $2}' /proc/meminfo)
  RAM_GB=$((RAM_KB / 1048576))
  echo "Detected Linux RAM: ${RAM_GB} GB ($(uname -m))"
fi

if (( RAM_GB >= 32 )); then
  TIER1="gemma-4-e4b-it-4bit-mlx"
  TIER2="qwen-3.8-27b-instruct-4bit-mlx"
  OLLAMA_MODEL="qwen3:30b-a3b"
elif (( RAM_GB >= 24 )); then
  TIER1="gemma-4-e4b-it-4bit-mlx"
  TIER2="qwen-3.5-14b-instruct-4bit-mlx"
  OLLAMA_MODEL="qwen3:14b"
else
  TIER1="gemma-4-e2b-it-4bit-mlx"
  TIER2="qwen-3.5-9b-instruct-4bit-mlx"
  OLLAMA_MODEL="qwen3:8b"
fi

echo ""
echo "Recommended Local Models for your ${RAM_GB} GB configuration:"
echo "  - Tier 1 (Warm Intent/Fast):  ${TIER1}"
echo "  - Tier 2 (Local Reasoning):   ${TIER2}"
echo "  - Optional Ollama quickstart: ${OLLAMA_MODEL}"
echo ""
echo "Supported Local OpenAI-Compatible Endpoints auto-discovered by Glide:"
echo "  1. SwiftLM / MLX Server:   http://127.0.0.1:8000/v1"
echo "  2. llama.cpp llama-server: http://127.0.0.1:8080/v1"
echo "  3. Ollama OpenAI API:      http://127.0.0.1:11434/v1"
echo ""
if command -v ollama >/dev/null 2>&1; then
  echo "Ollama is installed! To pull and serve locally with zero cloud dependency:"
  echo "  ollama pull ${OLLAMA_MODEL}"
  echo "  ollama serve"
else
  echo "Tip: On your MacBook Air M4, install Ollama (https://ollama.com) or SwiftLM/llama.cpp via Homebrew:"
  echo "  brew install llama.cpp whisper-cpp"
fi
