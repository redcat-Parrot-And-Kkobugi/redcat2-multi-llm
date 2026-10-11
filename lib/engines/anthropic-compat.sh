#!/usr/bin/env bash
# =============================================================================
#  engines/anthropic-compat.sh — the `claude` binary pointed at ANY Anthropic-
#  compatible endpoint. LOSSLESS: hooks, Task sub-agents, and stream-json all keep
#  working because it is still Claude Code — only the HTTP endpoint + token change.
#  Use this for GLM (see glm.sh), Kimi/Moonshot, DeepSeek-via-proxy, LiteLLM, or
#  claude-code-router — anything that speaks the Anthropic Messages API.
#
#  .env:
#    ENGINE=anthropic-compat
#    ANTHROPIC_BASE_URL=https://your-endpoint/anthropic   # provider's Anthropic-compatible URL
#    ANTHROPIC_AUTH_TOKEN=sk-...                           # that provider's key
#    ANTHROPIC_MODEL=...                                   # optional default model id
#  Then:  ./hunt <target> [model]
# =============================================================================

ENGINE_ID="${ENGINE_ID:-anthropic-compat}"
. "$RC2_ROOT/lib/engines/claude.sh"          # inherit launch/prepare/review (the claude binary)
ENGINE_ID="${ENGINE_ID:-anthropic-compat}"   # claude.sh keeps our id (it uses := on ENGINE_ID)

# When reached via a named preset (ENGINE=kimi/…), take the endpoint + model + key from the preset
# (rc2_provider_lookup), unless the user set the ANTHROPIC_* vars explicitly (those win).
export ANTHROPIC_BASE_URL="${ANTHROPIC_BASE_URL:-${RC2_PRESET_BASE:-}}"
if [ -z "${ANTHROPIC_AUTH_TOKEN:-}" ] && [ -n "${RC2_PRESET_KEYENV:-}" ]; then
  export ANTHROPIC_AUTH_TOKEN="${!RC2_PRESET_KEYENV:-}"
fi
ENGINE_DEFAULT_MODEL="${ANTHROPIC_MODEL:-${RC2_PRESET_MODEL:-${ENGINE_DEFAULT_MODEL}}}"

# Override auth: route the claude binary to the compatible endpoint. An OAuth token or a bare
# ANTHROPIC_API_KEY would hijack this, so clear them and use ANTHROPIC_AUTH_TOKEN.
engine_check() {
  command -v claude >/dev/null 2>&1 || { echo "[engine:$ENGINE_ID] 'claude' not on PATH — install Claude Code" >&2; return 1; }
  : "${ANTHROPIC_BASE_URL:?[engine:$ENGINE_ID] set ANTHROPIC_BASE_URL to the provider Anthropic-compatible endpoint in .env}"
  : "${ANTHROPIC_AUTH_TOKEN:?[engine:$ENGINE_ID] set ANTHROPIC_AUTH_TOKEN to the provider key in .env}"
  export ANTHROPIC_BASE_URL ANTHROPIC_AUTH_TOKEN
  unset ANTHROPIC_API_KEY CLAUDE_CODE_OAUTH_TOKEN
  return 0
}
