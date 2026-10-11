#!/usr/bin/env bash
# =============================================================================
#  engines/gemini.sh — Google Gemini CLI engine (native adapter). qwen-code is a fork
#  of this CLI, so the adapter is the qwen one with Gemini's binary/context/env:
#  output is piped through scripts/normalize_stream.py (--engine gemini) to rebuild the
#  canonical conv.jsonl + tools.jsonl, the reactive anti-DoS guard replaces the pre-tool
#  block, and sub-agent roles fold inline (rc2_engine_capnote). The system prompt (doctrine)
#  is written to GEMINI.md in the run dir, which gemini loads as project context.
#
#  Config-driven (defaults shown; override in .env):
#    GEMINI_BIN=gemini   GEMINI_PROMPT_FLAG=-p   GEMINI_MODEL_FLAG=-m
#    GEMINI_YOLO_FLAG=--yolo   GEMINI_OUTPUT_ARGS=   GEMINI_EXTRA_ARGS=
#    GEMINI_MODEL=gemini-2.5-pro
#  Auth: gemini's own login, or GEMINI_API_KEY / GOOGLE_API_KEY in env.
# =============================================================================

ENGINE_ID="${ENGINE_ID:-gemini}"
ENGINE_KIND="gemini"
ENGINE_SUBAGENTS=0
ENGINE_HOOKS=0
ENGINE_DEFAULT_MODEL="${ENGINE_DEFAULT_MODEL:-${GEMINI_MODEL:-gemini-2.5-pro}}"

engine_check() {
  local bin="${GEMINI_BIN:-gemini}"
  command -v "$bin" >/dev/null 2>&1 || { echo "[engine:$ENGINE_ID] '$bin' not on PATH — install the Gemini CLI (set GEMINI_BIN to override)" >&2; return 1; }
  command -v python3 >/dev/null 2>&1 || { echo "[engine:$ENGINE_ID] python3 required for the output normalizer" >&2; return 1; }
  [ -n "${GEMINI_API_KEY:-}${GOOGLE_API_KEY:-}" ] || echo "[engine:$ENGINE_ID] no GEMINI_API_KEY/GOOGLE_API_KEY in env — relying on gemini's own cached login (run 'gemini' once to log in if needed)" >&2
  return 0
}

engine_prepare() { :; }

engine_launch() {
  local prompt="$1" sys="$2" model="$3" conv="$4" log="$5"
  local PRETTY=(cat); [ -f "$RC2_ROOT/scripts/conv_fmt.py" ] && PRETTY=(python3 "$RC2_ROOT/scripts/conv_fmt.py")
  printf '%s\n' "$sys" > "$PWD/GEMINI.md" 2>/dev/null || true   # gemini loads this as project context
  local bin="${GEMINI_BIN:-gemini}"
  local -a oargs eargs; read -ra oargs <<< "${GEMINI_OUTPUT_ARGS:-}"; read -ra eargs <<< "${GEMINI_EXTRA_ARGS:-}"
  { set -o pipefail
    "$bin" "${GEMINI_MODEL_FLAG:--m}" "$model" "${GEMINI_YOLO_FLAG:---yolo}" \
         "${oargs[@]}" "${eargs[@]}" "${GEMINI_PROMPT_FLAG:--p}" "$prompt" 2>&1 \
      | python3 "$RC2_ROOT/scripts/normalize_stream.py" --engine gemini --rundir "$PWD" \
      | tee -a "$conv" | "${PRETTY[@]}" >> "$log"; } &
  RUN_PID=$!
  local gpid=""
  [ "${ENGINE_GUARD:-1}" = "1" ] && { rc2_engine_guard_watch "$PWD" "$RUN_PID" & gpid=$!; }
  local rc=0; wait "$RUN_PID" || rc=$?
  [ -n "$gpid" ] && kill "$gpid" 2>/dev/null || true
  return $rc
}

engine_review() {
  local bin="${GEMINI_BIN:-gemini}"
  local p="Per these OVERSEER instructions, review the hunt digest below and output ONLY the verdict in the specified format. Reason from the digest text; do not run tools.
# OVERSEER INSTRUCTIONS
$(cat "$2")
# HUNT DIGEST
$(cat)"
  timeout 300 "$bin" "${GEMINI_MODEL_FLAG:--m}" "$1" "${GEMINI_PROMPT_FLAG:--p}" "$p" 2>&1
}
