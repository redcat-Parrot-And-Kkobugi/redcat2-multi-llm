#!/usr/bin/env bash
# =============================================================================
#  engines/claude.sh — Claude Code engine (the default; full fidelity).
#  Native stream-json, PreToolUse/PostToolUse hooks (force-log + anti-DoS/no-spoiler
#  guard via lib/hook_log.sh), and Task sub-agents from .claude/agents/*.md.
#  anthropic-compat.sh / glm.sh source THIS and only swap the auth env — the binary,
#  hooks, sub-agents and stream format are identical, so those paths are lossless.
# =============================================================================

ENGINE_ID="${ENGINE_ID:-claude}"
ENGINE_KIND="claude"
ENGINE_SUBAGENTS=1
ENGINE_HOOKS=1
ENGINE_DEFAULT_MODEL="${ENGINE_DEFAULT_MODEL:-claude-opus-4-8}"

# engine_check — need the `claude` binary and subscription auth. An API key would override
# the OAuth token and bill per-token, so drop it (unless an Anthropic-compatible endpoint is
# explicitly configured, which the anthropic-compat profile sets up before calling this).
engine_check() {
  command -v claude >/dev/null 2>&1 || { echo "[engine:claude] 'claude' not on PATH — install Claude Code" >&2; return 1; }
  if [ -n "${ANTHROPIC_BASE_URL:-}" ] && [ -n "${ANTHROPIC_AUTH_TOKEN:-}" ]; then
    return 0   # anthropic-compatible endpoint (set by glm/anthropic-compat) — token not required
  fi
  : "${CLAUDE_CODE_OAUTH_TOKEN:?[engine:claude] set CLAUDE_CODE_OAUTH_TOKEN (run: claude setup-token) in .env}"
  unset ANTHROPIC_API_KEY
  return 0
}

# engine_prepare <rundir> — Task sub-agents + per-run force-logging hook.
engine_prepare() {
  local rundir="$1" hook="$RC2_ROOT/lib/hook_log.sh"
  [ -e "$rundir/.claude/agents" ] || ln -s "$RC2_ROOT/.claude/agents" "$rundir/.claude/agents" 2>/dev/null || true
  [ -s "$rundir/.claude/settings.json" ] || cat > "$rundir/.claude/settings.json" <<JSON
{
  "hooks": {
    "PreToolUse":  [ { "matcher": "", "hooks": [ { "type": "command", "command": "$hook pre" } ] } ],
    "PostToolUse": [ { "matcher": "", "hooks": [ { "type": "command", "command": "$hook post" } ] } ]
  }
}
JSON
}

# engine_launch <prompt> <sys> <model> <conv> <log> — one headless session; sets RUN_PID.
engine_launch() {
  local prompt="$1" sys="$2" model="$3" conv="$4" log="$5"
  local PRETTY=(cat); [ -f "$RC2_ROOT/scripts/conv_fmt.py" ] && PRETTY=(python3 "$RC2_ROOT/scripts/conv_fmt.py")
  claude -p "$prompt" \
    --output-format stream-json \
    --model "$model" \
    --append-system-prompt "$sys" \
    --dangerously-skip-permissions \
    --verbose \
    > >(tee -a "$conv" | "${PRETTY[@]}" >> "$log") 2>&1 &
  RUN_PID=$!
  local rc=0; wait "$RUN_PID" || rc=$?
  return $rc
}

# engine_review <model> <sysfile> — read-only supervisor pass; digest on stdin, verdict on stdout.
engine_review() {
  timeout 300 claude -p \
    "This is a hunt digest to review. Per the OVERSEER instructions: first judge whether the trajectory is progressing from the logs + living files, then Read 2-4 relevant screenshots from '## recent images' (images render natively), Read raw logs if needed, synthesize, and output ONLY the verdict in the specified format. Read-only tools only (Read/Glob/Grep).
---
$(cat)" \
    --model "$1" --append-system-prompt "$(cat "$2")" \
    --allowedTools "Read Glob Grep" 2>&1
}
