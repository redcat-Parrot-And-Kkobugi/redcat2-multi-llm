#!/usr/bin/env bash
# =============================================================================
#  engines/qwen.sh — qwen-code CLI engine (Gemini-CLI lineage), native adapter.
#
#  qwen-code is NOT Claude Code: no Task sub-agents, no PreToolUse hook. redcat2 ports
#  what it can — the agent's output is piped through scripts/normalize_stream.py, which
#  rebuilds the canonical conv.jsonl (so watch.sh/conv_fmt.py render it) AND tools.jsonl
#  + logs/raw/ (so oversee/report/analyze/status work) — and a REACTIVE anti-DoS guard
#  (rc2_engine_guard_watch) replaces the pre-tool block. Sub-agent roles fold inline via
#  rc2_engine_capnote. The system prompt (doctrine) is written to QWEN.md in the run dir,
#  which qwen loads as project context.
#
#  Invocation is CONFIG-DRIVEN so you can match your installed qwen version without editing
#  code — override any of these in .env (defaults shown):
#    QWEN_BIN=qwen            QWEN_PROMPT_FLAG=-p      QWEN_MODEL_FLAG=-m
#    QWEN_YOLO_FLAG=--yolo    QWEN_OUTPUT_ARGS=        QWEN_EXTRA_ARGS=
#    QWEN_MODEL=qwen3-coder-plus
#  QWEN_OUTPUT_ARGS is empty by default (plain text — always runs; the normalizer captures
#  prose as assistant text). If your qwen supports structured streaming, set e.g.
#  QWEN_OUTPUT_ARGS="--output-format stream-json" for richer per-tool logging. Auth is
#  qwen's own (its OAuth login, or OPENAI_API_KEY/OPENAI_BASE_URL for an OpenAI endpoint).
# =============================================================================

ENGINE_ID="${ENGINE_ID:-qwen}"
ENGINE_KIND="qwen"
ENGINE_SUBAGENTS=0
ENGINE_HOOKS=0
ENGINE_DEFAULT_MODEL="${ENGINE_DEFAULT_MODEL:-${QWEN_MODEL:-qwen3-coder-plus}}"

engine_check() {
  local bin="${QWEN_BIN:-qwen}"
  command -v "$bin" >/dev/null 2>&1 || { echo "[engine:$ENGINE_ID] '$bin' not on PATH — install qwen-code (set QWEN_BIN to override)" >&2; return 1; }
  command -v python3 >/dev/null 2>&1 || { echo "[engine:$ENGINE_ID] python3 required for the output normalizer" >&2; return 1; }
  # qwen authenticates itself (cached OAuth login or OPENAI_API_KEY). Don't hard-fail on a
  # missing key — just note it, since a prior `qwen` login may already be in place.
  [ -n "${OPENAI_API_KEY:-}${DASHSCOPE_API_KEY:-}" ] || echo "[engine:$ENGINE_ID] no OPENAI_API_KEY/DASHSCOPE_API_KEY in env — relying on qwen's own cached login (run 'qwen' once to log in if needed)" >&2
  return 0
}

# qwen has no hooks/sub-agents to wire — context is written per-launch (needs the sysprompt).
engine_prepare() { :; }

engine_launch() {
  local prompt="$1" sys="$2" model="$3" conv="$4" log="$5"
  local PRETTY=(cat); [ -f "$RC2_ROOT/scripts/conv_fmt.py" ] && PRETTY=(python3 "$RC2_ROOT/scripts/conv_fmt.py")
  printf '%s\n' "$sys" > "$PWD/QWEN.md" 2>/dev/null || true   # qwen loads this as project context
  local bin="${QWEN_BIN:-qwen}" norm="${QWEN_NORMALIZE_AS:-qwen}"
  local -a oargs eargs; read -ra oargs <<< "${QWEN_OUTPUT_ARGS:-}"; read -ra eargs <<< "${QWEN_EXTRA_ARGS:-}"
  { set -o pipefail
    "$bin" "${QWEN_MODEL_FLAG:--m}" "$model" "${QWEN_YOLO_FLAG:---yolo}" \
         "${oargs[@]}" "${eargs[@]}" "${QWEN_PROMPT_FLAG:--p}" "$prompt" 2>&1 \
      | python3 "$RC2_ROOT/scripts/normalize_stream.py" --engine "$norm" --rundir "$PWD" \
      | tee -a "$conv" | "${PRETTY[@]}" >> "$log"; } &
  RUN_PID=$!
  local gpid=""
  [ "${ENGINE_GUARD:-1}" = "1" ] && { rc2_engine_guard_watch "$PWD" "$RUN_PID" & gpid=$!; }
  local rc=0; wait "$RUN_PID" || rc=$?
  [ -n "$gpid" ] && kill "$gpid" 2>/dev/null || true
  return $rc
}

# Read-only reviewer: NO --yolo, so tool/exec calls aren't auto-approved (effectively read-only
# in non-interactive mode); the digest is passed inline, which is all the reviewer needs.
engine_review() {
  local bin="${QWEN_BIN:-qwen}"
  local p="Per these OVERSEER instructions, review the hunt digest below and output ONLY the verdict in the specified format. Reason from the digest text; do not run tools.
# OVERSEER INSTRUCTIONS
$(cat "$2")
# HUNT DIGEST
$(cat)"
  timeout 300 "$bin" "${QWEN_MODEL_FLAG:--m}" "$1" "${QWEN_PROMPT_FLAG:--p}" "$p" 2>&1
}
