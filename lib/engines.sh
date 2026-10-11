#!/usr/bin/env bash
# =============================================================================
#  engines.sh — the pluggable LLM-engine layer. redcat2's "brain" (doctrine) and
#  all its plumbing (memory, oversight, retrospectives, HTB/VPN, flag submit) are
#  engine-agnostic; only the headless agent runtime changes. This file picks an
#  engine PROFILE and exposes a uniform contract the launcher/oversee call.
#
#  Pick the engine with ENGINE (env or `./hunt --engine <id> …`). Default: claude.
#    claude            Claude Code (claude -p). Full fidelity: native stream-json,
#                      PreToolUse/PostToolUse hooks (force-log + anti-DoS guard),
#                      Task sub-agents.
#    anthropic-compat  Still the `claude` binary, but pointed at ANY Anthropic-
#                      compatible endpoint via ANTHROPIC_BASE_URL + ANTHROPIC_AUTH_TOKEN.
#                      LOSSLESS — hooks/sub-agents/stream-json all keep working.
#    glm               anthropic-compat preset for Zhipu GLM (open.bigmodel.cn).
#    qwen              qwen-code CLI (Gemini-CLI lineage). Native adapter: output is
#                      normalized into the canonical conv.jsonl + tools.jsonl.
#    codex             OpenAI Codex CLI (`codex exec`). Native adapter + normalizer.
#    openai-generic    qwen-code (or any OpenAI-compatible CLI) pointed at a custom
#                      OpenAI endpoint (local vLLM, DashScope, LiteLLM, …) via OAI_*.
#
#  CAPABILITY TRUTH: Task sub-agents and PRE-tool hook BLOCKING (the anti-DoS /
#  no-spoiler guard that aborts a call BEFORE it runs) are Claude-Code features. For
#  native-CLI engines (qwen/codex/openai-generic) redcat2 PORTS what it can:
#    - full tool LOGGING parity (normalize_stream.py rebuilds tools.jsonl + raw/),
#    - a REACTIVE anti-DoS guard (a watchdog that KILLS the run on a confirmed
#      identical-command/identical-result repeat loop — detect-then-stop, not
#      block-before-run), toggle with ENGINE_GUARD (default 1 for non-claude),
#    - sub-agent roles folded INLINE via a prompt note (rc2_engine_capnote).
#  See docs/ENGINES.md for the full matrix and how to add an engine.
#
#  Contract a profile (lib/engines/<id>.sh) must define:
#    vars: ENGINE_ID ENGINE_KIND ENGINE_SUBAGENTS ENGINE_HOOKS ENGINE_DEFAULT_MODEL
#    fns:  engine_check            validate binary + auth (nonzero + message if missing)
#          engine_prepare <rundir> engine-specific run-dir setup (context files, hooks)
#          engine_launch  <prompt> <sys> <model> <conv> <log>
#                         run ONE headless session to completion; MUST produce canonical
#                         conv.jsonl (to <conv>, pretty-mirrored to <log>) + tools.jsonl;
#                         set global RUN_PID; return the agent exit code.
#          engine_review  <model> <sysfile>   read-only reviewer pass; digest on stdin,
#                         verdict on stdout (used by scripts/oversee.sh).
#  Needs $RC2_ROOT. Sourced via bootstrap.sh (after common/env).
# =============================================================================

# Named API presets (openrouter/deepseek/kimi/…) — a table, not one file each.
. "$RC2_ROOT/lib/engines/_providers.sh"

# rc2_engine_list — space-separated ids of the installed engine profiles (helpers hidden).
rc2_engine_list() { ls -1 "$RC2_ROOT"/lib/engines/*.sh 2>/dev/null | sed 's#.*/##; s#\.sh$##' | grep -v '^_' | paste -sd' ' - ; }

# rc2_engine_select [id] — resolve + source the active engine. id defaults to $ENGINE, then claude.
# Resolution order: a profile file lib/engines/<id>.sh, else a named preset (rc2_provider_lookup)
# that loads the generic anthropic-compat / openai-generic engine with that provider's settings.
rc2_engine_select() {
  local id="${1:-${ENGINE:-claude}}"
  id="$(printf '%s' "$id" | tr 'A-Z' 'a-z')"
  # contract defaults (a profile overrides what it needs); reset fns so a missing one is caught.
  ENGINE_ID="" ENGINE_KIND="" ENGINE_SUBAGENTS=1 ENGINE_HOOKS=0 ENGINE_DEFAULT_MODEL="" ENGINE_GUARD=""
  unset -f engine_check engine_prepare engine_launch engine_review 2>/dev/null || true
  unset RC2_PRESET_ID RC2_PRESET_BASE RC2_PRESET_MODEL RC2_PRESET_KEYENV 2>/dev/null || true
  local f="$RC2_ROOT/lib/engines/$id.sh" prov kind base model keyenv
  if [ "${id#_}" = "$id" ] && [ -f "$f" ]; then
    . "$f"
  elif prov="$(rc2_provider_lookup "$id" 2>/dev/null)" && [ -n "$prov" ]; then
    IFS='|' read -r kind base model keyenv <<<"$prov"
    export RC2_PRESET_ID="$id" RC2_PRESET_BASE="$base" RC2_PRESET_MODEL="$model" RC2_PRESET_KEYENV="$keyenv"
    if [ "$kind" = anthropic ]; then . "$RC2_ROOT/lib/engines/anthropic-compat.sh"
    else . "$RC2_ROOT/lib/engines/openai-generic.sh"; fi
    ENGINE_ID="$id"
  else
    { echo "[engine] unknown ENGINE='$id'"
      echo "  engines:  $(rc2_engine_list)"
      echo "  presets:  $(rc2_provider_list)"; } >&2
    return 1
  fi
  : "${ENGINE_ID:?engine profile must set ENGINE_ID}"
  # default the reactive guard on for non-hook engines, off when native hooks already guard.
  [ -z "$ENGINE_GUARD" ] && { [ "$ENGINE_HOOKS" = "1" ] && ENGINE_GUARD=0 || ENGINE_GUARD=1; }
  export RC2_ENGINE="$ENGINE_ID"
  return 0
}

# rc2_engine_capnote — a prompt fragment that degrades missing capabilities gracefully.
# Appended to the launch prompt by rc2_build_prompt. Empty when the engine has the feature.
rc2_engine_capnote() {
  [ "${ENGINE_SUBAGENTS:-1}" = "1" ] && return 0
  printf '%s' " ENGINE NOTE: this runtime has no Task sub-agent tool. Do NOT try to delegate or call Task. \
Instead perform every specialist role YOURSELF, inline, in this one session — switch hats explicitly in \
your reasoning (recon-analyst: distill walls of output to facts; researcher: web research & dorking; \
exploit-dev: write/adapt exploit code; verifier: adversarially re-check every claimed win before you \
record it; reverser: export-first binary analysis) and keep each role's discipline."
}

# rc2_engine_delegate_clause — the "Delegate: …" sentence for the prompt, only when sub-agents exist.
rc2_engine_delegate_clause() {
  [ "${ENGINE_SUBAGENTS:-1}" = "1" ] || return 0
  printf '%s' "Delegate: web research & dorking -> researcher; walls of output -> recon-analyst; exploit \
code -> exploit-dev; binaries to reverse -> reverser (export-first); verifying a win or a \
risky/one-shot action -> verifier (use the Task tool). "
}

# ── reactive anti-DoS guard (non-hook engines) ──────────────────────────────────
# Claude blocks an identical-command/identical-result repeat BEFORE it runs (lib/hook_log.sh,
# PreToolUse exit 2). Native-CLI engines have no such pre-hook, so this watchdog tails the
# normalized tools.jsonl and, on a confirmed guarded-command repeat loop (same command stem +
# same output bytes N times in a row), writes logs/.guard_trip and kills the run — detect-then-
# stop rather than block-before-run. Best-effort; ENGINE_GUARD=0 disables it.
rc2_engine_guard_watch() {
  local rundir="$1" pid="$2" tj="$1/logs/tools.jsonl"
  local lim="${REDCAT_REPEAT_LIMIT:-3}"
  local GUARD_RE='nmap|masscan|rustscan|gobuster|ffuf|feroxbuster|nikto|nuclei|wpscan|nxc |netexec|crackmapexec|evil-winrm| hydra|medusa|xfreerdp|kerbrute'
  local last_sig="" consec=0 seen=0
  while [ ! -f "$rundir/logs/.stop" ]; do
    sleep 5
    [ -f "$tj" ] || continue
    # look only at post events (command + out_bytes) we haven't scored yet
    local total; total="$(grep -c '"event":"post"' "$tj" 2>/dev/null || echo 0)"
    [ "$total" -gt "$seen" ] 2>/dev/null || continue
    local line sig cmd bytes
    while IFS= read -r line; do
      cmd="$(printf '%s' "$line" | jq -r 'select(.event=="post") | .command // empty' 2>/dev/null)"
      [ -n "$cmd" ] || continue
      printf '%s' "$cmd" | grep -qiE "$GUARD_RE" || { last_sig=""; consec=0; continue; }
      bytes="$(printf '%s' "$line" | jq -r '.out_bytes // 0' 2>/dev/null)"
      sig="$(printf '%s|%s' "$(printf '%s' "$cmd" | tr -s ' ' ' ')" "$bytes" | md5sum | cut -c1-16)"
      if [ "$sig" = "$last_sig" ]; then consec=$((consec+1)); else last_sig="$sig"; consec=1; fi
      if [ "$consec" -ge "$lim" ]; then
        echo "redcat2 target-safety (reactive guard): '$cmd' returned the SAME result ${consec}x — killing the session to break a stuck/throttle loop. Change approach on resume." \
          | tee -a "$rundir/logs/.guard_trip" >&2
        [ -n "$pid" ] && { pkill -TERM -P "$pid" 2>/dev/null || true; kill -TERM "$pid" 2>/dev/null || true; }
        return 0
      fi
    done < <(grep '"event":"post"' "$tj" 2>/dev/null | tail -n +"$((seen+1))")
    seen="$total"
  done
}
