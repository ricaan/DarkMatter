"""Verification tests for DarkMatter tools, agent loop, and shared model paths."""

from __future__ import annotations

import json
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from typing import Any

from server.darkmatter_agent import AgentConfig, AgentRun, _split_inline_think, run_agent_loop
from server.darkmatter_server import (
    HF_HUB_CACHE_DIR,
    SHARED_MODELS_DIR,
    build_splash_serve_args,
    scan_shared_models,
)
from server.darkmatter_tools import (
    ToolError,
    ToolExecutor,
    _DDGParser,
    _TextExtractor,
    _validate_public_http_url,
    get_tool_schemas,
    needs_approval,
    resolve_workspace_path,
)


class ToolTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.ws = Path(self.tmp.name)
        self.exec = ToolExecutor(self.ws)

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_workspace_escape_blocked(self) -> None:
        with self.assertRaises(ToolError):
            resolve_workspace_path(self.ws, "../outside.txt")
        with self.assertRaises(ToolError):
            resolve_workspace_path(self.ws, "/etc/passwd")

    def test_file_lifecycle_and_diffs(self) -> None:
        w = self.exec.execute("write_file", {"path": "src/app.py", "content": "print('hi')\nprint('bye')\n"})
        self.assertTrue(w.ok)
        self.assertEqual(w.meta["change"], "created")
        self.assertIn("+print('hi')", w.meta["diff"])

        r = self.exec.execute("read_file", {"path": "src/app.py", "start_line": 1, "end_line": 10})
        self.assertTrue(r.ok)
        self.assertIn("1: print('hi')", json.loads(r.content)["content"])

        e = self.exec.execute("edit_file", {"path": "src/app.py", "target": "print('hi')", "replacement": "print('darkmatter')"})
        self.assertTrue(e.ok)
        self.assertIn("-print('hi')", e.meta["diff"])
        self.assertIn("+print('darkmatter')", e.meta["diff"])

        s = self.exec.execute("search_files", {"query": "darkmatter"})
        self.assertTrue(s.ok)
        self.assertEqual(len(json.loads(s.content)["matches"]), 1)

        lst = self.exec.execute("list_dir", {"path": ".", "max_depth": 2})
        self.assertTrue(lst.ok)
        paths = [x["path"] for x in json.loads(lst.content)["entries"]]
        self.assertIn("src/app.py", paths)

        d = self.exec.execute("delete_file", {"path": "src/app.py"})
        self.assertTrue(d.ok)
        self.assertFalse((self.ws / "src/app.py").exists())

    def test_edit_rejects_missing_or_ambiguous_target(self) -> None:
        self.exec.execute("write_file", {"path": "dup.txt", "content": "abc\nabc\n"})
        r_miss = self.exec.execute("edit_file", {"path": "dup.txt", "target": "zzz", "replacement": "x"})
        self.assertFalse(r_miss.ok)
        r_dup = self.exec.execute("edit_file", {"path": "dup.txt", "target": "abc", "replacement": "x"})
        self.assertFalse(r_dup.ok)

    def test_run_command(self) -> None:
        res = self.exec.execute("run_command", {"command": "echo hello_darkmatter && exit 0"})
        self.assertTrue(res.ok)
        self.assertEqual(res.meta["exit_code"], 0)
        self.assertIn("hello_darkmatter", res.meta["stdout"])

    def test_plan_and_artifact(self) -> None:
        p = self.exec.execute(
            "update_plan",
            {"steps": [{"title": "Step A", "status": "done"}, {"title": "Step B", "status": "in_progress"}]},
        )
        self.assertTrue(p.ok)
        self.assertEqual(len(p.meta["plan"]), 2)

        a = self.exec.execute(
            "save_artifact",
            {"title": "Design Notes", "filename": "design", "content": "# Hello\nWorld"},
        )
        self.assertTrue(a.ok)
        self.assertEqual(a.meta["artifact"]["path"], ".darkmatter/artifacts/design.md")
        self.assertTrue((self.ws / ".darkmatter/artifacts/design.md").is_file())

    def test_html_and_ddg_parsers_and_ssrf_guard(self) -> None:
        ext = _TextExtractor()
        ext.feed("<html><head><title>Test Page</title><style>body{}</style></head><body><h1>Hi</h1><script>x()</script><p>Hello <b>web</b>!</p></body></html>")
        title, text = ext.get_text()
        self.assertEqual(title, "Test Page")
        self.assertIn("# Hi", text)
        self.assertIn("Hello web", text)
        self.assertNotIn("x()", text)

        ddg = _DDGParser()
        ddg.feed(
            '<a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fdocs">Example Docs</a>'
            '<a class="result__snippet">Helpful snippet text.</a>'
        )
        self.assertEqual(len(ddg.results), 1)
        self.assertEqual(ddg.results[0]["url"], "https://example.com/docs")
        self.assertEqual(ddg.results[0]["snippet"], "Helpful snippet text.")

        with self.assertRaises(ToolError):
            _validate_public_http_url("http://127.0.0.1:8000/status")
        with self.assertRaises(ToolError):
            _validate_public_http_url("file:///etc/passwd")

    def test_permission_modes_and_schemas(self) -> None:
        self.assertTrue(needs_approval("write_file", "ask"))
        self.assertTrue(needs_approval("run_command", "ask"))
        self.assertFalse(needs_approval("web_search", "ask"))
        self.assertFalse(needs_approval("write_file", "auto"))

        ro_names = [t["function"]["name"] for t in get_tool_schemas(permission_mode="readonly")]
        self.assertIn("read_file", ro_names)
        self.assertIn("web_search", ro_names)
        self.assertNotIn("write_file", ro_names)
        self.assertNotIn("run_command", ro_names)


class AgentLoopTests(unittest.TestCase):
    def test_inline_think_splitter(self) -> None:
        r, v, in_t = _split_inline_think("hi <think>secret", False)
        self.assertEqual((r, v, in_t), ("secret", "hi ", True))
        r2, v2, in_t2 = _split_inline_think(" plan</think> done!", in_t)
        self.assertEqual((r2, v2, in_t2), (" plan", " done!", False))

    def test_multi_step_tool_loop_and_approval(self) -> None:
        captured_requests: list[dict[str, Any]] = []
        step_counter = {"n": 0}

        class MockSplash(BaseHTTPRequestHandler):
            def log_message(self, *args: Any) -> None:
                pass

            def do_POST(self) -> None:
                length = int(self.headers.get("Content-Length") or "0")
                req = json.loads(self.rfile.read(length).decode("utf-8"))
                captured_requests.append(req)
                step_counter["n"] += 1

                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.end_headers()

                def send(obj: dict[str, Any]) -> None:
                    self.wfile.write(f"data: {json.dumps(obj)}\n\n".encode("utf-8"))

                if step_counter["n"] == 1:
                    send({"choices": [{"delta": {"reasoning_content": "I should create demo.txt first."}}]})
                    send(
                        {
                            "choices": [
                                {
                                    "delta": {
                                        "tool_calls": [
                                            {
                                                "index": 0,
                                                "id": "call_1",
                                                "function": {"name": "write_file", "arguments": '{"path":"demo.txt",'},
                                            }
                                        ]
                                    }
                                }
                            ]
                        }
                    )
                    send(
                        {
                            "choices": [
                                {
                                    "delta": {"tool_calls": [{"index": 0, "function": {"arguments": '"content":"hello!"}'}}]},
                                    "finish_reason": "tool_calls",
                                }
                            ],
                            "usage": {"prompt_tokens": 50, "completion_tokens": 12},
                        }
                    )
                else:
                    send({"choices": [{"delta": {"content": "Created demo.txt successfully."}}]})
                    send({"choices": [{"delta": {}, "finish_reason": "stop"}], "usage": {"prompt_tokens": 80, "completion_tokens": 6}})
                self.wfile.write(b"data: [DONE]\n\n")

        srv = HTTPServer(("127.0.0.1", 0), MockSplash)
        port = srv.server_port
        t = threading.Thread(target=srv.serve_forever, daemon=True)
        t.start()

        events: list[tuple[str, dict[str, Any]]] = []
        run = AgentRun("test-run")

        def emit(ev: str, data: dict[str, Any]) -> None:
            events.append((ev, data))
            if ev == "approval_required":
                threading.Timer(0.02, lambda: run.resolve(data["approval_id"], "allow")).start()

        try:
            with tempfile.TemporaryDirectory() as td:
                ws = Path(td)
                cfg = AgentConfig(splash_url=f"http://127.0.0.1:{port}", workspace=ws, permission_mode="ask")
                msgs = run_agent_loop([{"role": "user", "content": "Create demo.txt"}], cfg, run, emit)

                # File was actually created after approval!
                self.assertEqual((ws / "demo.txt").read_text(encoding="utf-8"), "hello!")
                # Reasoning preserved in history on turn 2!
                self.assertEqual(captured_requests[1]["messages"][2]["reasoning_content"], "I should create demo.txt first.")
                # No sampling penalties sent on tool turns (Splash docs/api.md)!
                self.assertNotIn("frequency_penalty", captured_requests[0])
                self.assertNotIn("presence_penalty", captured_requests[0])
                # Events include approval, tool_result with diff, and final text
                ev_names = [e for e, _ in events]
                self.assertIn("approval_required", ev_names)
                self.assertIn("tool_result", ev_names)
                self.assertEqual(msgs[-1]["content"], "Created demo.txt successfully.")
        finally:
            srv.shutdown()
            srv.server_close()


class ServerHelpersTests(unittest.TestCase):
    def test_m4_16gb_preset_args(self) -> None:
        q4_args = build_splash_serve_args("unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL", preset="m4_16gb_chat")
        self.assertIn("--max-cache-disk", q4_args)
        self.assertIn("nvfp4", q4_args)
        self.assertIn("64M", q4_args)
        self.assertNotIn("--reasoning-effort", q4_args)

        q4_fast = build_splash_serve_args("unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL", preset="m4_16gb_fast")
        self.assertIn("--reasoning-effort", q4_fast)

        ink_args = build_splash_serve_args("unsloth/Inkling-2-Mini-GGUF:UD-Q2_K_XL", preset="m4_16gb_chat")
        self.assertNotIn("nvfp4", ink_args)
        self.assertNotIn("--ple-memory", ink_args)

    def test_shared_model_dirs_point_to_regular_splash(self) -> None:
        self.assertIn("Library/Application Support/Splash/models", str(SHARED_MODELS_DIR))
        self.assertIn(".cache/huggingface/hub", str(HF_HUB_CACHE_DIR))
        models = scan_shared_models()
        self.assertIsInstance(models, list)


if __name__ == "__main__":
    unittest.main()
