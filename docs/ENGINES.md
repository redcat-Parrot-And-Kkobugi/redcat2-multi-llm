# Engines — swapping the LLM runtime

redcat2's methodology (`doctrine/`), memory (the three living files), oversight, retrospectives,
HTB/VPN plumbing and flag auto-submit are **engine-agnostic**. Only the headless agent runtime —
the thing that reads the prompt, thinks, and runs tools — is pluggable. Pick one with `ENGINE`
(env) or `./hunt --engine <id> …`. Default: `claude`.

```bash
./hunt Blizzard                       # claude (default)
./hunt --engine glm Blizzard          # GLM-4.6 via the claude binary (lossless)
ENGINE=qwen ./hunt 10.10.11.42        # qwen-code CLI
./hunt --engine codex Blizzard gpt-5-codex "web app on 443 looks custom"
```

Why it's a clean swap: **every downstream tool reads only two canonical files** —
`runs/<slug>/logs/conv.jsonl` (the reasoning/transcript stream, in Claude `stream-json` shape) and
`runs/<slug>/logs/tools.jsonl` (every tool call + result, in the `hook_log.sh` shape). So the
contract for an engine is simply: *produce those two files*. Claude does it natively (stream-json +
its PreToolUse/PostToolUse hooks); the other engines pipe their native output through
`scripts/normalize_stream.py`, which rebuilds both. `watch.sh`, `conv_fmt.py`, `oversee.sh`,
`report.sh`, `analyze_run.sh` and the status writer therefore work identically on any engine.

## Engines

| id | binary | backend | sub-agents | pre-tool guard | fidelity |
|---|---|---|---|---|---|
| `claude` *(default)* | `claude` | Anthropic (your Claude Code sub) | ✅ Task | ✅ hook (blocks) | full |
| `anthropic-compat` | `claude` | any Anthropic-compatible endpoint | ✅ Task | ✅ hook (blocks) | **lossless** |
| `glm` | `claude` | Zhipu GLM (bigmodel.cn) | ✅ Task | ✅ hook (blocks) | **lossless** |
| `qwen` | `qwen` | qwen-code (DashScope / OpenAI) | ➖ inline | ⚠️ reactive (kills) | native adapter |
| `gemini` | `gemini` | Google Gemini CLI | ➖ inline | ⚠️ reactive (kills) | native adapter |
| `codex` | `codex` | OpenAI Codex | ➖ inline | ⚠️ reactive (kills) | native adapter |
| `openai-generic` | `qwen` | any OpenAI-compatible endpoint | ➖ inline | ⚠️ reactive (kills) | native adapter |

### Named presets (no new engine file)

`ENGINE=<preset>` resolves through a small provider table (`lib/engines/_providers.sh`) onto the
generic `openai-generic` or `anthropic-compat` engine, picking the endpoint + a default model for
you — you only set that provider's key. Add a provider = one row in that table.

| preset | runs on | endpoint | key | default model |
|---|---|---|---|---|
| `openrouter` | openai-generic | openrouter.ai | `OPENROUTER_API_KEY` | `qwen/qwen-2.5-coder-32b-instruct` |
| `deepseek` | openai-generic | api.deepseek.com | `DEEPSEEK_API_KEY` | `deepseek-chat` |
| `dashscope` | openai-generic | dashscope-intl (Alibaba) | `DASHSCOPE_API_KEY` | `qwen3-coder-plus` |
| `groq` | openai-generic | api.groq.com | `GROQ_API_KEY` | `moonshotai/kimi-k2-instruct` |
| `together` | openai-generic | api.together.xyz | `TOGETHER_API_KEY` | `Qwen/Qwen2.5-Coder-32B-Instruct` |
| `mistral` | openai-generic | api.mistral.ai | `MISTRAL_API_KEY` | `codestral-latest` |
| `ollama` | openai-generic | localhost:11434 | `OLLAMA_API_KEY` (any value) | `qwen2.5-coder:7b` |
| `kimi` / `moonshot` | **anthropic-compat** | api.moonshot.ai | `MOONSHOT_API_KEY` | `kimi-k2-0905-preview` |

```bash
./hunt --engine openrouter Blizzard                 # OpenRouter (set OPENROUTER_API_KEY)
./hunt --engine deepseek Blizzard deepseek-reasoner # override the model as the 2nd arg
ENGINE=kimi ./hunt 10.10.11.42                       # Kimi via the claude binary (lossless)
```

Engine resolution order: `lib/engines/<id>.sh` if it exists, else a named preset, else an error
that lists both sets.

**Lossless** = still the `claude` binary, only the HTTP endpoint + token change, so hooks, Task
sub-agents and stream-json all keep working. This is the lowest-risk way to run a different model
(GLM, Kimi/Moonshot, DeepSeek-via-proxy, LiteLLM, claude-code-router, …).

### Capability differences (native-CLI engines: qwen / codex / openai-generic)

These CLIs are not Claude Code, so two Claude-Code features are **ported, not native**:

- **Sub-agents** → **folded inline.** There is no Task tool. `rc2_engine_capnote` injects a prompt
  note telling the model to perform the researcher / recon-analyst / exploit-dev / verifier /
  reverser roles itself, inline, keeping each role's discipline. The `.claude/agents/*.md` files
  are ignored by these engines.
- **Anti-DoS guard** → **reactive, not preventive.** Claude's hook blocks an identical-command/
  identical-result repeat *before* it runs (`lib/hook_log.sh`, PreToolUse exit 2). Native CLIs
  have no pre-tool hook, so `rc2_engine_guard_watch` tails the normalized `tools.jsonl` and *kills
  the session* once a guarded command (nmap/ffuf/hydra/…) repeats with identical output
  `REDCAT_REPEAT_LIMIT` times (default 3) — detect-then-stop. The run then relaunches and resumes
  from disk memory, as with any crash. Disable with `ENGINE_GUARD=0`. The no-spoiler block is
  claude-only; for other engines that discipline lives in `doctrine/00-prime-directive.md`.

Everything else — memory, oversight (`oversee.sh` runs its reviewer on the same engine),
retrospectives, flag submit, VPN, tmux — is identical across engines.

## Per-engine setup

Fill only the block for the engine you use (see `.env.example`). All keys are overridable in `.env`.

**claude** — `CLAUDE_CODE_OAUTH_TOKEN` (run `claude setup-token`). Default model `claude-opus-4-8`.

**anthropic-compat** — `ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`, optional `ANTHROPIC_MODEL`.
Any endpoint that speaks the Anthropic Messages API.

**glm** — `GLM_API_KEY`; optional `GLM_MODEL` (default `glm-4.6`), `GLM_BASE_URL`
(default `https://open.bigmodel.cn/api/anthropic`).

**qwen** — qwen-code's own login (`qwen` once to log in) or `OPENAI_API_KEY`/`DASHSCOPE_API_KEY`.
Optional `QWEN_MODEL` (default `qwen3-coder-plus`). Invocation is config-driven so you can match
your installed version without editing code:

| var | default | meaning |
|---|---|---|
| `QWEN_BIN` | `qwen` | binary |
| `QWEN_PROMPT_FLAG` | `-p` | how the prompt is passed |
| `QWEN_MODEL_FLAG` | `-m` | model flag |
| `QWEN_YOLO_FLAG` | `--yolo` | auto-approve tools (solver only; the reviewer omits it) |
| `QWEN_OUTPUT_ARGS` | *(empty)* | set e.g. `--output-format stream-json` if your qwen supports it, for richer per-tool logging; empty = plain text, always works |
| `QWEN_EXTRA_ARGS` | *(empty)* | any extra flags |

**gemini** — gemini login or `GEMINI_API_KEY`/`GOOGLE_API_KEY`. Optional `GEMINI_MODEL`
(default `gemini-2.5-pro`); same config-driven flags as qwen under the `GEMINI_*` prefix
(`GEMINI_BIN`, `GEMINI_PROMPT_FLAG`, `GEMINI_MODEL_FLAG`, `GEMINI_YOLO_FLAG`, `GEMINI_OUTPUT_ARGS`,
`GEMINI_EXTRA_ARGS`).

**codex** — codex login (`codex login`) or `OPENAI_API_KEY`. Optional `CODEX_MODEL`
(default `gpt-5-codex`).

| var | default | meaning |
|---|---|---|
| `CODEX_BIN` | `codex` | binary |
| `CODEX_MODEL_FLAG` | `-m` | model flag |
| `CODEX_JSON_FLAG` | `--json` | structured event stream (fed to the normalizer) |
| `CODEX_CD_FLAG` | `-C` | working-dir flag |
| `CODEX_AUTO_ARGS` | `--dangerously-bypass-approvals-and-sandbox --skip-git-repo-check` | the "authorized lab, nothing sandboxed" mode (same intent as Claude's `--dangerously-skip-permissions`); use `--full-auto` for a workspace-write sandbox |

**openai-generic** — `OAI_BASE_URL`, `OAI_API_KEY`, `OAI_MODEL`. Runs the `qwen` binary pointed at
your OpenAI-compatible endpoint (local vLLM / Ollama / LM Studio, DashScope, LiteLLM, OpenRouter).

## Adding an engine

Drop one file `lib/engines/<id>.sh` (it's picked up automatically — `rc2_engine_list` scans the
dir) defining the contract:

- vars: `ENGINE_ID` `ENGINE_KIND` `ENGINE_SUBAGENTS` `ENGINE_HOOKS` `ENGINE_DEFAULT_MODEL`
  (optionally `ENGINE_GUARD`)
- fns: `engine_check` (validate binary + auth), `engine_prepare <rundir>` (run-dir setup),
  `engine_launch <prompt> <sys> <model> <conv> <log>` (one headless session → canonical
  `conv.jsonl` + `tools.jsonl`; set `RUN_PID`; return the agent exit code), `engine_review
  <model> <sysfile>` (read-only reviewer; digest on stdin, verdict on stdout).

For an Anthropic-compatible backend, copy `glm.sh` (just env + a friendly `engine_check`). For a
new native CLI, copy `qwen.sh` and, if its event schema differs, add a branch to
`scripts/normalize_stream.py` (`--engine <id>`); its parser is defensive and falls back to plain
assistant text for unrecognized lines, so logging never fully breaks. The full contract is
documented at the top of `lib/engines.sh`.

## Notes / limits

- **Burp-over-MCP** (`scripts/burp.sh`) registers with Claude Code (`claude mcp add`), so it's
  wired for the `claude`/`anthropic-compat`/`glm` engines today. qwen/codex have their own MCP
  config; point them at the same Burp MCP endpoint manually if needed.
- **HTB / HAR / VPN / flag submit** are engine-independent — they run the same regardless of engine.
- The `claude` default behaves exactly as before this change; existing `.env` files keep working
  (no `ENGINE` line = `claude`).
