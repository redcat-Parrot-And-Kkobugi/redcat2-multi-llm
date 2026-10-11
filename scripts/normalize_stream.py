#!/usr/bin/env python3
# normalize_stream.py — turn a NON-Claude engine's native output stream into the two
# canonical artifacts the rest of redcat2 reads, so every downstream tool (watch.sh,
# conv_fmt.py, oversee.sh, report.sh, analyze_run.sh, status) keeps working unchanged:
#
#   1. stdout  -> canonical conv.jsonl events (the subset conv_fmt.py understands:
#                 assistant text/thinking/tool_use, user tool_result, result).
#   2. <rundir>/logs/tools.jsonl  -> the SAME schema the Claude hook (hook_log.sh) writes
#                 (pre/post events: ts/event/tool/command/input/exit/out_bytes/out_file),
#                 with each tool's full output dumped to <rundir>/logs/raw/<ts>.out.
#
# So the engine adapter runs:  <engine> ... | normalize_stream.py --engine qwen --rundir .
# and tees that stdout into conv.jsonl exactly like the Claude adapter tees claude's
# stream-json. The Claude adapter does NOT use this — Claude emits the canonical conv.jsonl
# natively and its hook writes tools.jsonl.
#
# Engine stream schemas drift between CLI versions, so this is deliberately defensive:
#   - every line is tried as JSON; a non-JSON line becomes a plain assistant-text event
#     (the session is always captured, even if the CLI printed prose instead of events);
#   - known event shapes for `qwen`/`gemini` (OpenAI/Gemini-ish) and `codex` (msg/item
#     protocol) are mapped explicitly; anything unrecognized falls back to text.
# It NEVER raises on a bad line — a parser error degrades to dim passthrough.
#
#   --engine  qwen | gemini | codex | auto   (auto = shape-detect per line; default auto)
#   --rundir  run dir whose logs/ gets tools.jsonl + raw/  (default: .)
import sys, os, json, argparse, hashlib
from datetime import datetime, timezone

ap = argparse.ArgumentParser()
ap.add_argument("--engine", default="auto")
ap.add_argument("--rundir", default=".")
args = ap.parse_args()

LOGS = os.path.join(args.rundir, "logs")
RAW = os.path.join(LOGS, "raw")
os.makedirs(RAW, exist_ok=True)
TOOLS = os.path.join(LOGS, "tools.jsonl")


def ts_now():
    t = datetime.now(timezone.utc)
    return t.strftime("%Y%m%dT%H%M%S.") + f"{t.microsecond // 1000:03d}"


def emit(obj):
    """One canonical conv.jsonl event to stdout (line-buffered live feed)."""
    try:
        sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
        sys.stdout.flush()
    except Exception:
        pass


def conv_text(text, kind="text"):
    if text is None or str(text).strip() == "":
        return
    emit({"type": "assistant", "message": {"content": [{"type": kind, kind: str(text)}]}})


def conv_tool_use(name, inp):
    emit({"type": "assistant", "message": {"content": [{"type": "tool_use", "name": name, "input": inp or {}}]}})


def conv_tool_result(out):
    emit({"type": "user", "message": {"content": [{"type": "tool_result", "content": str(out)}]}})


def tools_jsonl(rec):
    try:
        with open(TOOLS, "a") as f:
            f.write(json.dumps(rec, ensure_ascii=False) + "\n")
    except Exception:
        pass


def write_raw(text):
    ts = ts_now()
    rel = os.path.join("raw", f"{ts}_{os.getpid()}.out")
    path = os.path.join(LOGS, rel)
    data = text if isinstance(text, str) else json.dumps(text, ensure_ascii=False)
    try:
        with open(path, "w") as f:
            f.write(data)
        n = len(data.encode("utf-8", "replace"))
    except Exception:
        n = 0
    return rel, n


def log_pre(tool, command, inp):
    tools_jsonl({"ts": ts_now(), "event": "pre", "tool": tool, "command": command, "input": inp or {}})


def log_post(tool, command, out, exit_code=None, duration_ms=None):
    rel, n = write_raw(out)
    tools_jsonl({"ts": ts_now(), "event": "post", "tool": tool, "command": command,
                 "duration_ms": duration_ms, "exit": exit_code, "out_bytes": n, "out_file": rel})


# in-flight tool calls keyed by the engine's call id, so a begin/end pair across lines
# becomes one pre + one post with the right command string.
PENDING = {}


def cmd_of(blk):
    """Best-effort human command string from a tool-call input dict."""
    if isinstance(blk, str):
        return blk
    if not isinstance(blk, dict):
        return None
    for k in ("command", "cmd", "file_path", "path", "url", "pattern", "query"):
        v = blk.get(k)
        if isinstance(v, list):
            return " ".join(str(x) for x in v)
        if v:
            return str(v)
    return None


def handle_codex(ev):
    # Two codex shapes: the `msg` proto and the newer `item.*` events.
    msg = ev.get("msg") if isinstance(ev.get("msg"), dict) else None
    if msg:
        t = msg.get("type", "")
        if t in ("agent_message", "assistant_message"):
            conv_text(msg.get("message") or msg.get("text")); return True
        if t in ("agent_reasoning", "reasoning"):
            conv_text(msg.get("text") or msg.get("message"), "thinking"); return True
        if t == "exec_command_begin":
            cid = msg.get("call_id") or msg.get("id") or ""
            command = cmd_of({"command": msg.get("command")}) or cmd_of(msg)
            PENDING[cid] = command
            conv_tool_use("Bash", {"command": command})
            log_pre("Bash", command, {"command": command}); return True
        if t == "exec_command_end":
            cid = msg.get("call_id") or msg.get("id") or ""
            command = PENDING.pop(cid, None)
            out = (msg.get("stdout") or "") + (msg.get("stderr") or "")
            if not out:
                out = msg.get("aggregated_output") or msg.get("output") or ""
            conv_tool_result(out)
            log_post("Bash", command, out, msg.get("exit_code"), msg.get("duration_ms")); return True
        if t in ("mcp_tool_call_begin", "tool_call", "function_call"):
            name = msg.get("tool") or msg.get("name") or "tool"
            inp = msg.get("arguments") or msg.get("args") or msg.get("input") or {}
            cid = msg.get("call_id") or msg.get("id") or ""
            PENDING[cid] = (name, cmd_of(inp))
            conv_tool_use(name, inp); log_pre(name, cmd_of(inp), inp); return True
        if t in ("mcp_tool_call_end", "tool_result", "function_result"):
            cid = msg.get("call_id") or msg.get("id") or ""
            name, command = PENDING.pop(cid, ("tool", None))
            out = msg.get("result") or msg.get("output") or msg.get("content") or ""
            conv_tool_result(out); log_post(name, command, out, msg.get("exit_code")); return True
        if t in ("task_complete", "shutdown_complete"):
            emit({"type": "result", "subtype": t}); return True
        if t in ("token_count", "task_started", "session_configured"):
            return True  # bookkeeping; ignore quietly
        return False
    # newer item.* events
    typ = ev.get("type", "")
    item = ev.get("item") if isinstance(ev.get("item"), dict) else None
    if typ.startswith("item.") and item:
        it = item.get("type", "")
        if it in ("agent_message", "assistant_message"):
            if typ == "item.completed":
                conv_text(item.get("text") or item.get("message"))
            return True
        if it in ("reasoning",):
            if typ == "item.completed":
                conv_text(item.get("text"), "thinking")
            return True
        if it in ("command_execution", "command"):
            command = cmd_of(item) or item.get("command")
            if typ == "item.started":
                conv_tool_use("Bash", {"command": command}); log_pre("Bash", command, {"command": command})
            elif typ == "item.completed":
                out = item.get("aggregated_output") or item.get("output") or ""
                conv_tool_result(out); log_post("Bash", command, out, item.get("exit_code"))
            return True
        return True
    return False


def handle_openai_gemini(ev):
    # OpenAI/Gemini/qwen-ish shapes: {type: content|text|thinking|tool_call|tool_result ...},
    # a final {response: "..."} object, or a raw Gemini {candidates:[...]} chunk.
    if "response" in ev and isinstance(ev["response"], str):
        conv_text(ev["response"]); return True
    t = ev.get("type", "")
    if t in ("content", "text", "assistant", "message", "content_block_delta"):
        conv_text(ev.get("text") or ev.get("content") or ev.get("delta") or ev.get("message")); return True
    if t in ("thought", "thinking", "reasoning"):
        conv_text(ev.get("text") or ev.get("content"), "thinking"); return True
    if t in ("tool_call", "tool_use", "function_call"):
        name = ev.get("name") or ev.get("tool") or "tool"
        inp = ev.get("input") or ev.get("args") or ev.get("arguments") or {}
        if isinstance(inp, str):
            try:
                inp = json.loads(inp)
            except Exception:
                inp = {"raw": inp}
        cid = ev.get("id") or ev.get("call_id") or ""
        PENDING[cid] = (name, cmd_of(inp))
        conv_tool_use(name, inp); log_pre(name, cmd_of(inp), inp); return True
    if t in ("tool_result", "function_response", "tool_output"):
        cid = ev.get("id") or ev.get("call_id") or ""
        name, command = PENDING.pop(cid, (ev.get("name") or "tool", None))
        out = ev.get("output") or ev.get("result") or ev.get("content") or ev.get("response") or ""
        conv_tool_result(out); log_post(name, command, out, ev.get("exit_code")); return True
    if t in ("result", "done", "finish", "end", "turn_complete"):
        emit({"type": "result", "subtype": t or "end"}); return True
    # raw Gemini generateContent chunk
    cands = ev.get("candidates")
    if isinstance(cands, list):
        for cnd in cands:
            for part in (cnd.get("content", {}) or {}).get("parts", []) or []:
                if "text" in part:
                    conv_text(part["text"])
                fc = part.get("functionCall")
                if fc:
                    conv_tool_use(fc.get("name", "tool"), fc.get("args", {}))
                    log_pre(fc.get("name", "tool"), cmd_of(fc.get("args", {})), fc.get("args", {}))
        return True
    return False


def dispatch(ev):
    eng = args.engine
    if eng == "codex":
        return handle_codex(ev)
    if eng in ("qwen", "gemini", "openai", "openai-generic"):
        return handle_openai_gemini(ev)
    # auto: try codex shape (it has a distinctive msg/item wrapper) then the generic one.
    if (isinstance(ev.get("msg"), dict)) or ev.get("type", "").startswith("item."):
        if handle_codex(ev):
            return True
    return handle_openai_gemini(ev)


for raw in sys.stdin:
    raw = raw.rstrip("\n")
    if not raw.strip():
        continue
    try:
        ev = json.loads(raw)
    except Exception:
        # not JSON — the CLI printed prose (banner, plain-text answer). Keep it visible.
        conv_text(raw)
        continue
    try:
        if not isinstance(ev, dict) or not dispatch(ev):
            # recognized as JSON but not a shape we map — show it dim rather than drop it.
            conv_text(json.dumps(ev, ensure_ascii=False))
    except Exception as e:
        conv_text(f"[normalize_stream] {e}")

emit({"type": "result", "subtype": "end"})
