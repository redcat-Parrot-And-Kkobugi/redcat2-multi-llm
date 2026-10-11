#!/usr/bin/env bash
# =============================================================================
#  engines/codex.sh — OpenAI Codex CLI engine (`codex exec`), native adapter.
#
#  Like qwen: no Task sub-agents, no PreToolUse hook. Codex's `--json` event stream is
#  piped through scripts/normalize_stream.py (--engine codex) to rebuild the canonical
#  conv.jsonl + tools.jsonl + logs/raw/, the reactive anti-DoS guard replaces the pre-tool
#  block, and sub-agent roles fold inline (rc2_engine_capnote). The system prompt (doctrine)
#  is written to AGENTS.md in the run dir, which codex loads as instructions.
#
#  Config-driven (defaults shown; override in .env):
#    CODEX_BIN=codex                 CODEX_MODEL_FLAG=-m        CODEX_MODEL=gpt-5-codex
#    CODEX_JSON_FLAG=--json          CODEX_CD_FLAG=-C
#    CODEX_AUTO_ARGS="--dangerously-bypass-approvals-and-sandbox --skip-git-repo-check"
#  CODEX_AUTO_ARGS matches this project's "authorized lab, nothing sandboxed" model (same
#  intent as Claude's --dangerously-skip-permissions). Use "--full-auto" instead for a
#  workspace-write sandbox. Auth: codex's own login or OPENAI_API_KEY in env.
# =============================================================================

ENGINE_ID="${ENGINE_ID:-codex}"
ENGINE_KIND="codex"
ENGINE_SUBAGENTS=0
ENGINE_HOOKS=0
ENGINE_DEFAULT_MODEL="${ENGINE_DEFAULT_MODEL:-${CODEX_MODEL:-gpt-5-codex}}"

engine_check() {
  local bin="${CODEX_BIN:-codex}"
  command -v "$bin" >/dev/null 2>&1 || { echo "[engine:$ENGINE_ID] '$bin' not on PATH — install the Codex CLI (set CODEX_BIN to override)" >&2; return 1; }
  command -v python3 >/dev/null 2>&1 || { echo "[engine:$ENGINE_ID] python3 required for the output normalizer" >&2; return 1; }
  [ -n "${OPENAI_API_KEY:-}" ] || echo "[engine:$ENGINE_ID] no OPENAI_API_KEY in env — relying on codex's own cached login (run 'codex login' if needed)" >&2
  return 0
}

engine_prepare() { :; }

engine_launch() {
  local prompt="$1" sys="$2" model="$3" conv="$4" log="$5"
  local PRETTY=(cat); [ -f "$RC2_ROOT/scripts/conv_fmt.py" ] && PRETTY=(python3 "$RC2_ROOT/scripts/conv_fmt.py")
  printf '%s\n' "$sys" > "$PWD/AGENTS.md" 2>/dev/null || true   # codex loads this as instructions
  local bin="${CODEX_BIN:-codex}"
  local -a aargs; read -ra aargs <<< "${CODEX_AUTO_ARGS:---dangerously-bypass-approvals-and-sandbox --skip-git-repo-check}"
  { set -o pipefail
    "$bin" exec "${CODEX_JSON_FLAG:---json}" "${CODEX_CD_FLAG:--C}" "$PWD" \
         "${CODEX_MODEL_FLAG:--m}" "$model" "${aargs[@]}" "$prompt" 2>&1 \
      | python3 "$RC2_ROOT/scripts/normalize_stream.py" --engine codex --rundir "$PWD" \
      | tee -a "$conv" | "${PRETTY[@]}" >> "$log"; } &
  RUN_PID=$!
  local gpid=""
  [ "${ENGINE_GUARD:-1}" = "1" ] && { rc2_engine_guard_watch "$PWD" "$RUN_PID" & gpid=$!; }
  local rc=0; wait "$RUN_PID" || rc=$?
  [ -n "$gpid" ] && kill "$gpid" 2>/dev/null || true
  return $rc
}

# Read-only reviewer: plain `codex exec` WITHOUT the bypass flags → no auto-exec (read-only-ish);
# the digest is passed inline. --skip-git-repo-check so it runs outside a git tree.
engine_review() {
  local bin="${CODEX_BIN:-codex}"
  local p="Per these OVERSEER instructions, review the hunt digest below and output ONLY the verdict in the specified format. Reason from the digest text; do not run tools.
# OVERSEER INSTRUCTIONS
$(cat "$2")
# HUNT DIGEST
$(cat)"
  timeout 300 "$bin" exec --skip-git-repo-check "${CODEX_MODEL_FLAG:--m}" "$1" "$p" 2>&1
}
