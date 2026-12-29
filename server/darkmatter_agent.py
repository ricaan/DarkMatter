"""Streaming OpenAI-compatible agent loop for DarkMatter.

Connects to Splash's local `/v1/chat/completions` endpoint, preserves
`reasoning_content` for Qwen3.8/Qwen4, avoids sampling penalties on tool turns
(per Splash's docs/api.md), supports Ask/Auto/Read-Only approval modes, and
streams rich Antigravity-style events over SSE.
"""

from __future__ import annotations

import json
import os
import platform
import threading
import time
import urllib.error
import urllib.request
import uuid
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from .darkmatter_tools import ToolExecutor, get_tool_schemas, needs_approval

EmitFn = Callable[[str, dict[str, Any]], None]


@dataclass
class AgentConfig:
    splash_url: str = "http://127.0.0.1:8000"
    api_key: str = "darkmatter-local"
    model: str = ""
    workspace: Path = field(default_factory=Path.cwd)
    permission_mode: str = "ask"  # "ask" | "auto" | "readonly"
    enable_files: bool = True
    enable_shell: bool = True
    enable_web: bool = True
    enable_thinking: bool = True
    temperature: float = 0.2
    max_tokens: int = 8192
    max_steps: int = 16


@dataclass
class PendingApproval:
    approval_id: str
    tool_name: str
    arguments: dict[str, Any]
    event: threading.Event = field(default_factory=threading.Event)
    decision: str = "deny"  # "allow" | "allow_session" | "deny"


class AgentRun:
    """Tracks one active agent loop so the UI can approve or cancel it."""

    def __init__(self, run_id: str) -> None:
        self.run_id = run_id
        self.cancelled = threading.Event()
        self.allow_all = False
        self.pending: dict[str, PendingApproval] = {}
        self.lock = threading.Lock()

    def stop(self) -> None:
        self.cancelled.set()
        with self.lock:
            for item in self.pending.values():
                item.decision = "deny"
                item.event.set()

    def wait_for_approval(self, approval: PendingApproval, timeout: float = 600.0) -> str:
        with self.lock:
            if self.cancelled.is_set():
                return "deny"
            self.pending[approval.approval_id] = approval
        approval.event.wait(timeout=timeout)
        with self.lock:
            self.pending.pop(approval.approval_id, None)
        if approval.decision == "allow_session":
            self.allow_all = True
            return "allow"
        return approval.decision

    def resolve(self, approval_id: str, decision: str) -> bool:
        with self.lock:
            item = self.pending.get(approval_id)
            if item is None:
                return False
            item.decision = decision if decision in ("allow", "allow_session", "deny") else "deny"
            item.event.set()
            return True


def build_system_prompt(cfg: AgentConfig) -> str:
    caps = []
    if cfg.enable_files:
        if cfg.permission_mode == "readonly":
            caps.append("inspect/search workspace files (read-only)")
        else:
            caps.append("create, read, edit, search, and delete workspace files")
    if cfg.enable_shell and cfg.permission_mode != "readonly":
        caps.append("run zsh commands inside the workspace")
    if cfg.enable_web:
        caps.append("search the live internet (`web_search`) and fetch web pages (`fetch_url`)")
    caps_text = "; ".join(caps) if caps else "chat only (tools disabled)"

    return (
        "You are DarkMatter, a local agentic coding & research assistant running natively on Apple Silicon.\n"
        f"OS: macOS ({platform.machine()}) | Workspace: {cfg.workspace.resolve()}\n"
        f"Mode: {cfg.permission_mode} | Capabilities: {caps_text}\n\n"
        "Working guidelines:\n"
        "- For multi-step tasks, call `update_plan` first and update step statuses as you progress.\n"
        "- Inspect files with `list_dir`, `search_files`, or `read_file` before editing existing code.\n"
        "- Use `write_file` to create new files and `edit_file` for targeted changes to existing files.\n"
        "- When asked about current events, documentation, or external facts, use `web_search` and `fetch_url` and cite the URLs.\n"
        "- After making code changes, verify them with `run_command` when shell tools are enabled.\n"
        "- For long structured plans, research reports, or design docs, save them with `save_artifact`.\n"
        "- Be concise, accurate, and show clickable relative file paths."
    )


def _split_inline_think(text: str, in_think: bool) -> tuple[str, str, bool]:
    """Separate inline `<think>...</think>` tags if emitted in content."""
    reasoning_out = []
    visible_out = []
    i = 0
    n = len(text)
    while i < n:
        if in_think:
            end = text.find("</think>", i)
            if end == -1:
                reasoning_out.append(text[i:])
                i = n
            else:
                reasoning_out.append(text[i:end])
                in_think = False
                i = end + len("</think>")
        else:
            start = text.find("<think>", i)
            if start == -1:
                visible_out.append(text[i:])
                i = n
            else:
                visible_out.append(text[i:start])
                in_think = True
                i = start + len("<think>")
    return "".join(reasoning_out), "".join(visible_out), in_think


def _parse_json_args(raw: str) -> dict[str, Any]:
    raw = (raw or "").strip()
    if not raw:
        return {}
    try:
        parsed = json.loads(raw)
        return parsed if isinstance(parsed, dict) else {"value": parsed}
    except json.JSONDecodeError:
        return {"_raw": raw}


def run_agent_loop(
    messages: list[dict[str, Any]],
    cfg: AgentConfig,
    run: AgentRun,
    emit: EmitFn,
) -> list[dict[str, Any]]:
    """Run streaming chat + multi-step tool loop. Returns new messages appended."""
    executor = ToolExecutor(cfg.workspace)
    tools = get_tool_schemas(
        enable_files=cfg.enable_files,
        enable_shell=cfg.enable_shell,
        enable_web=cfg.enable_web,
        permission_mode=cfg.permission_mode,
    )

    working: list[dict[str, Any]] = [{"role": "system", "content": build_system_prompt(cfg)}]
    for msg in messages:
        role = msg.get("role")
        if role == "system":
            continue
        cleaned = dict(msg)
        working.append(cleaned)

    new_messages: list[dict[str, Any]] = []
    endpoint = cfg.splash_url.rstrip("/") + "/v1/chat/completions"

    for step in range(1, cfg.max_steps + 1):
        if run.cancelled.is_set():
            emit("status", {"text": "Stopped."})
            break

        emit("status", {"text": "Thinking..." if step == 1 else f"Step {step}: Thinking...", "step": step})

        payload: dict[str, Any] = {
            "messages": working,
            "stream": True,
            "stream_options": {"include_usage": True},
            "temperature": cfg.temperature,
            "max_tokens": cfg.max_tokens,
        }
        if cfg.model:
            payload["model"] = cfg.model
        if tools:
            # Fixed tool order, NO frequency/presence penalty (per Splash docs/api.md).
            payload["tools"] = tools
            payload["tool_choice"] = "auto"
        # Respect reasoning switch on models that support it
        if not cfg.enable_thinking:
            payload["reasoning_effort"] = "none"

        req = urllib.request.Request(
            endpoint,
            data=json.dumps(payload).encode("utf-8"),
            headers={
                "Content-Type": "application/json",
                "Accept": "text/event-stream",
                "Authorization": f"Bearer {cfg.api_key or 'local'}",
            },
            method="POST",
        )

        t_start = time.monotonic()
        t_first: float | None = None
        reasoning_buf = ""
        content_buf = ""
        in_inline_think = False
        tool_chunks: dict[int, dict[str, str]] = {}
        finish_reason = None
        usage: dict[str, Any] = {}
        approx_tokens = 0

        try:
            with urllib.request.urlopen(req, timeout=300) as resp:
                for raw_line in resp:
                    if run.cancelled.is_set():
                        emit("status", {"text": "Generation cancelled."})
                        break
                    line = raw_line.decode("utf-8", errors="replace").strip()
                    if not line or line.startswith(":"):
                        continue
                    if not line.startswith("data:"):
                        continue
                    data_str = line[5:].strip()
                    if data_str == "[DONE]":
                        break
                    try:
                        chunk = json.loads(data_str)
                    except json.JSONDecodeError:
                        continue
                    if chunk.get("usage"):
                        usage = chunk["usage"]
                    choices = chunk.get("choices") or []
                    if not choices:
                        continue
                    choice = choices[0]
                    if choice.get("finish_reason"):
                        finish_reason = choice["finish_reason"]
                    delta = choice.get("delta") or {}

                    rc = delta.get("reasoning_content")
                    if rc:
                        if t_first is None:
                            t_first = time.monotonic()
                        reasoning_buf += rc
                        approx_tokens += 1
                        emit("reasoning", {"text": rc, "step": step})

                    txt = delta.get("content")
                    if txt:
                        if t_first is None:
                            t_first = time.monotonic()
                        r_part, v_part, in_inline_think = _split_inline_think(txt, in_inline_think)
                        if r_part:
                            reasoning_buf += r_part
                            approx_tokens += 1
                            emit("reasoning", {"text": r_part, "step": step})
                        if v_part:
                            content_buf += v_part
                            approx_tokens += 1
                            emit("delta", {"text": v_part, "step": step})

                    for tc in delta.get("tool_calls") or []:
                        if t_first is None:
                            t_first = time.monotonic()
                        idx = int(tc.get("index", 0))
                        slot = tool_chunks.setdefault(idx, {"id": "", "name": "", "arguments": ""})
                        if tc.get("id"):
                            slot["id"] = tc["id"]
                        fn = tc.get("function") or {}
                        if fn.get("name"):
                            slot["name"] += fn["name"]
                        if fn.get("arguments"):
                            slot["arguments"] += fn["arguments"]
                            approx_tokens += 1
        except urllib.error.HTTPError as exc:
            detail = exc.read().decode("utf-8", errors="replace")[:800]
            emit("error", {"message": f"Splash returned HTTP {exc.code}: {detail}"})
            return new_messages
        except urllib.error.URLError as exc:
            emit(
                "error",
                {
                    "message": (
                        f"Cannot reach Splash at {cfg.splash_url} ({exc.reason}). "
                        "Start Splash.app or click 'Start Engine' in the Models & Engine panel."
                    )
                },
            )
            return new_messages

        elapsed = max(0.001, time.monotonic() - t_start)
        ttft_ms = int(((t_first - t_start) if t_first else elapsed) * 1000)
        comp_tokens = int(usage.get("completion_tokens") or approx_tokens)
        decode_secs = max(0.001, (time.monotonic() - t_first) if t_first else elapsed)
        tok_s = round(comp_tokens / decode_secs, 1) if comp_tokens else 0.0
        emit(
            "metrics",
            {
                "step": step,
                "ttft_ms": ttft_ms,
                "elapsed_ms": int(elapsed * 1000),
                "tok_s": tok_s,
                "prompt_tokens": int(usage.get("prompt_tokens") or 0),
                "completion_tokens": comp_tokens,
                "finish_reason": finish_reason,
            },
        )

        # Build assembled assistant message
        assembled_calls: list[dict[str, Any]] = []
        for idx in sorted(tool_chunks):
            slot = tool_chunks[idx]
            if not slot["name"]:
                continue
            call_id = slot["id"] or f"call_{uuid.uuid4().hex[:12]}"
            assembled_calls.append(
                {
                    "id": call_id,
                    "type": "function",
                    "function": {"name": slot["name"], "arguments": slot["arguments"] or "{}"},
                }
            )

        assistant_msg: dict[str, Any] = {"role": "assistant", "content": content_buf}
        # Preserve reasoning_content in history so Qwen3.8/Qwen4 keep reasoning across turns!
        if reasoning_buf:
            assistant_msg["reasoning_content"] = reasoning_buf
        if assembled_calls:
            assistant_msg["tool_calls"] = assembled_calls

        working.append(assistant_msg)
        new_messages.append(assistant_msg)

        if not assembled_calls or run.cancelled.is_set():
            break

        # Execute each tool call sequentially so approvals and diffs stay ordered.
        for call in assembled_calls:
            if run.cancelled.is_set():
                break
            call_id = call["id"]
            fn_name = call["function"]["name"]
            fn_args = _parse_json_args(call["function"]["arguments"])

            emit("tool_call", {"id": call_id, "name": fn_name, "arguments": fn_args, "step": step})

            if "_raw" in fn_args:
                outcome_content = json.dumps({"error": f"Invalid JSON arguments for {fn_name}: {fn_args['_raw'][:300]}"})
                emit(
                    "tool_result",
                    {"id": call_id, "name": fn_name, "ok": False, "summary": "Invalid JSON arguments", "meta": {"error": outcome_content}, "duration_ms": 0},
                )
            else:
                approved = True
                if needs_approval(fn_name, cfg.permission_mode) and not run.allow_all:
                    approval = PendingApproval(
                        approval_id=f"apr_{uuid.uuid4().hex[:10]}",
                        tool_name=fn_name,
                        arguments=fn_args,
                    )
                    emit(
                        "approval_required",
                        {
                            "approval_id": approval.approval_id,
                            "call_id": call_id,
                            "name": fn_name,
                            "arguments": fn_args,
                        },
                    )
                    emit("status", {"text": f"Waiting for approval: {fn_name}"})
                    decision = run.wait_for_approval(approval)
                    approved = decision == "allow"

                if not approved:
                    outcome_content = json.dumps({"error": "User denied permission to run this tool."})
                    emit(
                        "tool_result",
                        {
                            "id": call_id,
                            "name": fn_name,
                            "ok": False,
                            "summary": "Denied by user",
                            "meta": {"denied": True},
                            "duration_ms": 0,
                        },
                    )
                else:
                    emit("status", {"text": f"Running {fn_name}..."})
                    t_tool = time.monotonic()
                    outcome = executor.execute(fn_name, fn_args)
                    dur_ms = int((time.monotonic() - t_tool) * 1000)
                    outcome_content = outcome.content

                    if "plan" in outcome.meta:
                        emit("plan_update", {"steps": outcome.meta["plan"]})
                    if "artifact" in outcome.meta:
                        emit("artifact_saved", outcome.meta["artifact"])
                    emit(
                        "tool_result",
                        {
                            "id": call_id,
                            "name": fn_name,
                            "ok": outcome.ok,
                            "summary": outcome.summary,
                            "meta": outcome.meta,
                            "duration_ms": dur_ms,
                        },
                    )

            tool_msg = {"role": "tool", "tool_call_id": call_id, "name": fn_name, "content": outcome_content}
            working.append(tool_msg)
            new_messages.append(tool_msg)

    return new_messages
