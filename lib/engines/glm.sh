#!/usr/bin/env bash
# =============================================================================
#  engines/glm.sh — Zhipu GLM preset over the Anthropic-compatible endpoint.
#  Thin wrapper over anthropic-compat.sh: it is still the `claude` binary (so hooks,
#  Task sub-agents, and stream-json are all intact — lossless), just pointed at GLM.
#
#  .env:
#    ENGINE=glm
#    GLM_API_KEY=...                    # your bigmodel.cn API key
#    # optional overrides:
#    GLM_BASE_URL=https://open.bigmodel.cn/api/anthropic
#    GLM_MODEL=glm-4.6
#  Then:  ./hunt <target>            # GLM-4.6 orchestrator by default
# =============================================================================

ENGINE_ID="glm"
: "${GLM_BASE_URL:=https://open.bigmodel.cn/api/anthropic}"
export ANTHROPIC_BASE_URL="${ANTHROPIC_BASE_URL:-$GLM_BASE_URL}"
export ANTHROPIC_AUTH_TOKEN="${ANTHROPIC_AUTH_TOKEN:-${GLM_API_KEY:-}}"
export ANTHROPIC_MODEL="${ANTHROPIC_MODEL:-${GLM_MODEL:-glm-4.6}}"

. "$RC2_ROOT/lib/engines/anthropic-compat.sh"

ENGINE_ID="glm"
ENGINE_DEFAULT_MODEL="${GLM_MODEL:-glm-4.6}"

# friendlier message when the GLM key is what's missing
engine_check() {
  command -v claude >/dev/null 2>&1 || { echo "[engine:glm] 'claude' not on PATH — install Claude Code" >&2; return 1; }
  [ -n "${ANTHROPIC_AUTH_TOKEN:-}" ] || { echo "[engine:glm] set GLM_API_KEY (or ANTHROPIC_AUTH_TOKEN) in .env" >&2; return 1; }
  export ANTHROPIC_BASE_URL ANTHROPIC_AUTH_TOKEN
  unset ANTHROPIC_API_KEY CLAUDE_CODE_OAUTH_TOKEN
  return 0
}
