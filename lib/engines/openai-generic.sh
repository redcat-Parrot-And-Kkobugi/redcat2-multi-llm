#!/usr/bin/env bash
# =============================================================================
#  engines/openai-generic.sh — any OpenAI-compatible endpoint driven through the
#  qwen-code CLI. Use this to point the agent at a local vLLM / Ollama / LM Studio
#  server, DashScope, LiteLLM, OpenRouter, or any gateway that speaks the OpenAI API.
#  It reuses qwen.sh's launch + normalizer + reactive guard and just injects the
#  endpoint env that qwen-code reads.
#
#  .env:
#    ENGINE=openai-generic
#    OAI_BASE_URL=http://localhost:8000/v1      # your OpenAI-compatible base URL
#    OAI_API_KEY=sk-...                          # key (use any non-empty value for local servers)
#    OAI_MODEL=qwen2.5-coder-32b-instruct        # model id the endpoint serves
#  Then:  ./hunt <target>
#  (Prefer this over editing qwen.sh when the only difference is the endpoint.)
# =============================================================================

ENGINE_ID="openai-generic"

# Map our OAI_* knobs onto the env qwen-code / OpenAI SDK reads.
export OPENAI_BASE_URL="${OPENAI_BASE_URL:-${OAI_BASE_URL:-}}"
export OPENAI_API_KEY="${OPENAI_API_KEY:-${OAI_API_KEY:-}}"
export QWEN_MODEL="${QWEN_MODEL:-${OAI_MODEL:-}}"

. "$RC2_ROOT/lib/engines/qwen.sh"

ENGINE_ID="openai-generic"
ENGINE_DEFAULT_MODEL="${OAI_MODEL:-${ENGINE_DEFAULT_MODEL}}"

engine_check() {
  local bin="${QWEN_BIN:-qwen}"
  command -v "$bin" >/dev/null 2>&1 || { echo "[engine:openai-generic] '$bin' not on PATH — install qwen-code (set QWEN_BIN to override)" >&2; return 1; }
  command -v python3 >/dev/null 2>&1 || { echo "[engine:openai-generic] python3 required for the normalizer" >&2; return 1; }
  : "${OPENAI_BASE_URL:?[engine:openai-generic] set OAI_BASE_URL to your OpenAI-compatible endpoint in .env}"
  [ -n "${OPENAI_API_KEY:-}" ] || echo "[engine:openai-generic] OAI_API_KEY empty — fine for most local servers, required for hosted ones" >&2
  export OPENAI_BASE_URL OPENAI_API_KEY
  return 0
}
