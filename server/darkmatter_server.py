"""DarkMatter Studio HTTP server & local Splash engine manager.

Runs as a standalone zero-dependency Python 3 server that:
- Reuses regular Splash's exact model directories:
    * ~/Library/Application Support/Splash/models
    * ~/.cache/huggingface/hub
- Connects to any running Splash server (default http://127.0.0.1:8000), OR
  launches Splash's prebuilt Metal engine from /Applications/Splash.app with
  M4 16GB tuned flags.
- Exposes workspace tools, live web access, diffs, artifacts, plan checklists,
  persistent conversations, and Ask/Auto/Read-Only approvals over SSE.
"""

from __future__ import annotations

import argparse
import atexit
import json
import mimetypes
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
import webbrowser
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

# Support running both as `python -m server.darkmatter_server` and directly.
if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
    from server.darkmatter_agent import AgentConfig, AgentRun, run_agent_loop
    from server.darkmatter_tools import SKIP_DIRS, ToolError, relative_display, resolve_workspace_path
else:
    from .darkmatter_agent import AgentConfig, AgentRun, run_agent_loop
    from .darkmatter_tools import SKIP_DIRS, ToolError, relative_display, resolve_workspace_path

SERVER_DIR = Path(__file__).resolve().parent
REPO_ROOT = SERVER_DIR.parent
STUDIO_HTML_PATH = SERVER_DIR / "darkmatter_studio.html"
CHAT_ASSETS_DIR = SERVER_DIR / "chat-assets"
PACKAGED_SPLASH_ROOT = Path("/Applications/Splash.app/Contents/Resources/splash")

SPLASH_SUPPORT_DIR = Path.home() / "Library/Application Support/Splash"
SHARED_MODELS_DIR = Path(os.environ.get("SPLASH_DATA_DIR") or SPLASH_SUPPORT_DIR) / "models"
HF_HUB_CACHE_DIR = Path(os.environ.get("HF_HUB_CACHE") or (Path.home() / ".cache/huggingface/hub"))
DM_STATE_DIR = SPLASH_SUPPORT_DIR / "DarkMatter"
CONVERSATIONS_DIR = DM_STATE_DIR / "conversations"
CONFIG_FILE = DM_STATE_DIR / "config.json"

ASSETS_DIR = REPO_ROOT / "assets"
LOGO_TILE_SVG = (ASSETS_DIR / "darkmatter-mark-tile.svg").read_bytes() if (ASSETS_DIR / "darkmatter-mark-tile.svg").is_file() else (
    b'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256"><rect width="256" height="256" rx="58" fill="#07090f"/>'
    b'<path fill="#8b5cf6" fill-rule="evenodd" d="M48 66Q48 46 68 46L126 46A82 82 0 1 1 126 210L68 210Q48 210 48 190ZM140 80A48 48 0 1 0 140 176A48 48 0 1 0 140 80Z"/></svg>'
)
FAVICON_SVG = LOGO_TILE_SVG


def _dir_size_bytes(path: Path) -> int:
    total = 0
    seen_inodes: set[int] = set()
    if not path.exists():
        return 0
    if path.is_file():
        try:
            return path.stat().st_size
        except OSError:
            return 0
    for root, _, files in os.walk(path, followlinks=False):
        for fname in files:
            fp = Path(root) / fname
            try:
                st = fp.lstat()
                if st.st_ino in seen_inodes:
                    continue
                seen_inodes.add(st.st_ino)
                if fp.is_symlink():
                    try:
                        total += fp.stat().st_size
                    except OSError:
                        pass
                else:
                    total += st.st_size
            except OSError:
                continue
    return total


def _human_size(n: int) -> str:
    val = float(n)
    for unit in ("B", "KiB", "MiB", "GiB", "TiB"):
        if val < 1024 or unit == "TiB":
            return f"{val:.1f} {unit}" if unit != "B" else f"{int(val)} B"
        val /= 1024
    return f"{n} B"


def scan_shared_models() -> list[dict[str, Any]]:
    """Discover models in regular Splash's shared directories (zero duplication)."""
    found: list[dict[str, Any]] = []
    seen_ids: set[str] = set()

    # 1. Prepared Splash models under ~/Library/Application Support/Splash/models/<owner>/<repo:variant>
    if SHARED_MODELS_DIR.is_dir():
        for owner_dir in sorted(SHARED_MODELS_DIR.iterdir()):
            if not owner_dir.is_dir() or owner_dir.name.startswith("."):
                continue
            for model_dir in sorted(owner_dir.iterdir()):
                if not model_dir.is_dir() or model_dir.name.startswith("."):
                    continue
                model_id = f"{owner_dir.name}/{model_dir.name}"
                # Check completeness: has resolved files / links
                size = _dir_size_bytes(model_dir)
                seen_ids.add(model_id)
                is_qwen4 = "qwen4" in model_id.lower()
                found.append(
                    {
                        "id": model_id,
                        "source": "splash_prepared",
                        "path": str(model_dir),
                        "size_bytes": size,
                        "size_human": _human_size(size),
                        "ready": True,
                        "supports_nvfp4": is_qwen4,
                        "supports_ple": is_qwen4 or "flash-next" in model_id.lower(),
                    }
                )

    # 2. Hugging Face cache under ~/.cache/huggingface/hub/models--*
    if HF_HUB_CACHE_DIR.is_dir():
        for repo_dir in sorted(HF_HUB_CACHE_DIR.glob("models--*")):
            if not repo_dir.is_dir():
                continue
            raw = repo_dir.name.removeprefix("models--")
            repo_id = raw.replace("--", "/")
            if "dflash" in repo_id.lower():
                continue  # companion draft model
            size = _dir_size_bytes(repo_dir)
            # Skip already-listed prepared repos that share the exact prefix
            if any(m["id"].startswith(repo_id) for m in found):
                # Attach disk size from HF cache if prepared symlink dir looked tiny
                for m in found:
                    if m["id"].startswith(repo_id) and m["size_bytes"] < size:
                        m["size_bytes"] = size
                        m["size_human"] = _human_size(size)
                continue
            if repo_id in seen_ids:
                continue
            seen_ids.add(repo_id)
            found.append(
                {
                    "id": repo_id,
                    "source": "hf_cache",
                    "path": str(repo_dir),
                    "size_bytes": size,
                    "size_human": _human_size(size),
                    "ready": size > 10 * 1024 * 1024,
                    "supports_nvfp4": "qwen4" in repo_id.lower(),
                    "supports_ple": "qwen4" in repo_id.lower() or "flash-next" in repo_id.lower(),
                }
            )
    return found


def build_splash_serve_args(model_id: str, port: int = 8000, preset: str = "m4_16gb_chat") -> list[str]:
    """Return optimal `splash serve` CLI arguments for the selected model & preset."""
    lower = model_id.lower()
    is_qwen4 = "qwen4" in lower
    is_flash = "flash-next" in lower
    args = ["--model", model_id, "--port", str(port), "--host", "127.0.0.1"]

    if preset in ("m4_16gb_chat", "m4_16gb_fast"):
        args += [
            "--language-only",
            "--max-concurrent-requests",
            "1",
            "--state-format",
            "bf16",
            "--max-context",
            "48K",
        ]
        if preset == "m4_16gb_fast":
            args += ["--max-cache-disk", "0", "--reasoning-effort", "none"]
        else:
            # Capped 2G SSD cache (20G/day write limit) keeps multi-turn checkpoints alive
            # under macOS 16GB memory_pressure while protecting SSD longevity.
            args += ["--max-cache-disk", "2G", "--max-cache-disk-writes", "20G"]
        if is_qwen4:
            args += ["--kv-format", "nvfp4"]
        if is_qwen4 or is_flash:
            args += ["--ple-memory", "64M"]
    elif preset == "m4_16gb_quiet":
        args += [
            "--language-only",
            "--max-concurrent-requests",
            "1",
            "--state-format",
            "bf16",
            "--max-cache-disk",
            "2G",
            "--max-cache-disk-writes",
            "20G",
            "--max-context",
            "48K",
            "--gpu-share",
            "75",
        ]
        if is_qwen4:
            args += ["--kv-format", "nvfp4", "--ple-memory", "64M"]
    return args


def resolve_splash_runtime() -> tuple[Path | None, Path | None]:
    """Return (python_executable, launcher_script) reusing Splash.app's prebuilt runtime."""
    # Prefer packaged Splash.app runtime (includes prebuilt Metal engine + Python 3.13 + deps)
    pkg_py = PACKAGED_SPLASH_ROOT / "python/bin/python3"
    pkg_launcher = PACKAGED_SPLASH_ROOT / "install/launcher.py"
    if pkg_py.is_file() and pkg_launcher.is_file():
        return pkg_py, pkg_launcher
    # Fallback to local source venv/build
    venv_py = REPO_ROOT / ".venv/bin/python"
    src_launcher = REPO_ROOT / "install/launcher.py"
    if venv_py.is_file() and src_launcher.is_file():
        return venv_py, src_launcher
    return None, None


class EngineManager:
    """Optionally starts/stops a tuned Splash server using the shared model dir."""

    def __init__(self) -> None:
        self.proc: subprocess.Popen[bytes] | None = None
        self.model: str = ""
        self.preset: str = ""
        self.port: int = 8000
        self.logs: list[str] = []
        self.lock = threading.Lock()
        self.started_at: float | None = None
        atexit.register(self.stop)

    def _append_log(self, line: str) -> None:
        with self.lock:
            self.logs.append(line.rstrip("\n"))
            if len(self.logs) > 200:
                self.logs = self.logs[-200:]

    def is_managed_running(self) -> bool:
        with self.lock:
            return self.proc is not None and self.proc.poll() is None

    def start(self, model_id: str, port: int = 8000, preset: str = "m4_16gb_chat") -> dict[str, Any]:
        if self.is_managed_running():
            return {"ok": False, "error": "DarkMatter engine is already running. Stop it first to switch models."}
        py_exe, launcher = resolve_splash_runtime()
        if not py_exe or not launcher:
            return {
                "ok": False,
                "error": "Could not find Splash's prebuilt runtime at /Applications/Splash.app/Contents/Resources/splash.",
            }
        serve_args = build_splash_serve_args(model_id, port=port, preset=preset)
        cmd = [str(py_exe), "-I", "-B", "-u", str(launcher), "serve", *serve_args]
        env = os.environ.copy()
        # Explicitly point Splash at regular Splash's shared data dir so zero models are duplicated.
        env["SPLASH_DATA_DIR"] = str(SPLASH_SUPPORT_DIR)
        env.setdefault("HF_HUB_CACHE", str(HF_HUB_CACHE_DIR))

        with self.lock:
            self.logs = [f"$ {' '.join(cmd)}"]
            self.model = model_id
            self.preset = preset
            self.port = port
            self.started_at = time.time()
            self.proc = subprocess.Popen(
                cmd,
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                start_new_session=True,
            )
            proc = self.proc

        def reader() -> None:
            assert proc.stdout is not None
            for raw in proc.stdout:
                self._append_log(raw.decode("utf-8", errors="replace"))
            self._append_log(f"[engine exited with code {proc.poll()}]")

        threading.Thread(target=reader, daemon=True).start()
        return {"ok": True, "command": "splash serve " + " ".join(serve_args), "pid": proc.pid}

    def stop(self) -> dict[str, Any]:
        with self.lock:
            proc = self.proc
            self.proc = None
        if proc is None or proc.poll() is not None:
            return {"ok": True, "stopped": False}
        try:
            os.killpg(os.getpgid(proc.pid), signal.SIGTERM)
            proc.wait(timeout=8)
        except Exception:
            try:
                os.killpg(os.getpgid(proc.pid), signal.SIGKILL)
            except Exception:
                pass
        self._append_log("[engine stopped by user]")
        return {"ok": True, "stopped": True}

    def info(self) -> dict[str, Any]:
        with self.lock:
            running = self.proc is not None and self.proc.poll() is None
            return {
                "managed_running": running,
                "pid": self.proc.pid if running and self.proc else None,
                "model": self.model,
                "preset": self.preset,
                "port": self.port,
                "logs": self.logs[-40:],
                "started_at": self.started_at if running else None,
            }


def _probe_splash(splash_url: str, api_key: str = "") -> dict[str, Any]:
    """Check whether a Splash server is reachable and return its live model info."""
    base = splash_url.rstrip("/")
    headers = {}
    if api_key:
        headers["Authorization"] = f"Bearer {api_key}"
    try:
        req = urllib.request.Request(f"{base}/v1/models", headers=headers)
        with urllib.request.urlopen(req, timeout=2.0) as resp:
            data = json.loads(resp.read().decode("utf-8", errors="replace"))
            models = data.get("data") or []
            return {"reachable": True, "models": models, "url": base}
    except Exception as exc:
        return {"reachable": False, "models": [], "url": base, "error": str(exc)}


class StudioState:
    """Shared server state: workspace, config, active runs, conversations."""

    def __init__(self, splash_url: str, workspace: Path, api_key: str = "") -> None:
        self.lock = threading.Lock()
        self.splash_url = splash_url.rstrip("/")
        self.api_key = api_key
        self.workspace = workspace.resolve()
        self.runs: dict[str, AgentRun] = {}
        self.engine = EngineManager()
        DM_STATE_DIR.mkdir(parents=True, exist_ok=True)
        CONVERSATIONS_DIR.mkdir(parents=True, exist_ok=True)
        self._load_config()

    def _load_config(self) -> None:
        if not CONFIG_FILE.is_file():
            return
        try:
            data = json.loads(CONFIG_FILE.read_text(encoding="utf-8"))
            if data.get("workspace"):
                ws = Path(os.path.expanduser(data["workspace"]))
                if ws.is_dir():
                    self.workspace = ws.resolve()
        except Exception:
            pass

    def save_config(self) -> None:
        try:
            CONFIG_FILE.write_text(
                json.dumps({"workspace": str(self.workspace), "splash_url": self.splash_url}, indent=2),
                encoding="utf-8",
            )
        except Exception:
            pass

    def list_conversations(self) -> list[dict[str, Any]]:
        items: list[dict[str, Any]] = []
        for fp in sorted(CONVERSATIONS_DIR.glob("*.json"), key=lambda p: p.stat().st_mtime, reverse=True):
            try:
                data = json.loads(fp.read_text(encoding="utf-8"))
                items.append(
                    {
                        "id": data.get("id", fp.stem),
                        "title": data.get("title", "New Chat"),
                        "updated_at": data.get("updated_at", fp.stat().st_mtime),
                        "message_count": len(data.get("messages") or []),
                        "workspace": data.get("workspace", str(self.workspace)),
                    }
                )
            except Exception:
                continue
        return items

    def get_conversation(self, conv_id: str) -> dict[str, Any] | None:
        safe = re.sub(r"[^a-zA-Z0-9_-]", "", conv_id)
        if not safe:
            return None
        fp = CONVERSATIONS_DIR / f"{safe}.json"
        if not fp.is_file():
            return None
        try:
            return json.loads(fp.read_text(encoding="utf-8"))
        except Exception:
            return None

    def save_conversation(self, conv: dict[str, Any]) -> dict[str, Any]:
        cid = re.sub(r"[^a-zA-Z0-9_-]", "", str(conv.get("id") or "")) or uuid.uuid4().hex[:12]
        conv["id"] = cid
        conv["updated_at"] = time.time()
        fp = CONVERSATIONS_DIR / f"{cid}.json"
        fp.write_text(json.dumps(conv, ensure_ascii=False, indent=2), encoding="utf-8")
        return conv

    def delete_conversation(self, conv_id: str) -> bool:
        safe = re.sub(r"[^a-zA-Z0-9_-]", "", conv_id)
        fp = CONVERSATIONS_DIR / f"{safe}.json"
        if fp.is_file():
            fp.unlink()
            return True
        return False


def _build_tree(root: Path, max_depth: int = 3, max_items: int = 400) -> list[dict[str, Any]]:
    items_count = 0

    def walk(cur: Path, depth: int) -> list[dict[str, Any]]:
        nonlocal items_count
        nodes: list[dict[str, Any]] = []
        if depth > max_depth or items_count >= max_items:
            return nodes
        try:
            children = sorted(cur.iterdir(), key=lambda p: (not p.is_dir(), p.name.lower()))
        except PermissionError:
            return nodes
        for child in children:
            if items_count >= max_items:
                break
            if child.name in SKIP_DIRS:
                continue
            items_count += 1
            rel = relative_display(root, child)
            if child.is_dir():
                nodes.append({"name": child.name, "path": rel, "type": "dir", "children": walk(child, depth + 1)})
            else:
                try:
                    sz = child.stat().st_size
                except OSError:
                    sz = 0
                nodes.append({"name": child.name, "path": rel, "type": "file", "size": sz})
        return nodes

    return walk(root, 1)


def _list_artifacts(workspace: Path) -> list[dict[str, Any]]:
    art_dir = workspace / ".darkmatter" / "artifacts"
    if not art_dir.is_dir():
        return []
    out: list[dict[str, Any]] = []
    for fp in sorted(art_dir.glob("*.md"), key=lambda p: p.stat().st_mtime, reverse=True):
        try:
            out.append(
                {
                    "title": fp.stem.replace("-", " ").title(),
                    "filename": fp.name,
                    "path": relative_display(workspace, fp),
                    "updated_at": fp.stat().st_mtime,
                    "size": fp.stat().st_size,
                }
            )
        except OSError:
            continue
    return out


class DarkMatterHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    state: StudioState  # attached on server class

    def log_message(self, format: str, *args: Any) -> None:
        if os.environ.get("DARKMATTER_VERBOSE"):
            super().log_message(format, *args)

    def _send_bytes(self, status: int, data: bytes, content_type: str) -> None:
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def _send_json(self, status: int, obj: Any) -> None:
        raw = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self._send_bytes(status, raw, "application/json; charset=utf-8")

    def _read_json(self) -> dict[str, Any]:
        length = int(self.headers.get("Content-Length") or "0")
        if length <= 0:
            return {}
        if length > 32 * 1024 * 1024:
            raise ValueError("Request body too large.")
        raw = self.rfile.read(length)
        return json.loads(raw.decode("utf-8"))

    def do_GET(self) -> None:
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        qs = urllib.parse.parse_qs(parsed.query)

        if path in ("/", "/index.html", "/studio"):
            html_bytes = STUDIO_HTML_PATH.read_bytes()
            self._send_bytes(200, html_bytes, "text/html; charset=utf-8")
            return
        if path == "/favicon.ico":
            self._send_bytes(200, FAVICON_SVG, "image/svg+xml")
            return
        if path.startswith("/chat-assets/"):
            name = os.path.basename(path)
            asset = CHAT_ASSETS_DIR / name
            if asset.is_file():
                mime = "text/css; charset=utf-8" if name.endswith(".css") else "text/javascript; charset=utf-8"
                self._send_bytes(200, asset.read_bytes(), mime)
                return
            self._send_json(404, {"error": "asset not found"})
            return

        if path == "/dm/api/status":
            probe = _probe_splash(self.state.splash_url, self.state.api_key)
            shared_models = scan_shared_models()
            disk = shutil.disk_usage(Path.home())
            py_exe, launcher = resolve_splash_runtime()
            self._send_json(
                200,
                {
                    "app": "DarkMatter",
                    "workspace": str(self.state.workspace),
                    "splash": probe,
                    "engine": self.state.engine.info(),
                    "runtime_available": bool(py_exe and launcher),
                    "shared_dirs": {
                        "splash_models": str(SHARED_MODELS_DIR),
                        "hf_cache": str(HF_HUB_CACHE_DIR),
                        "darkmatter_state": str(DM_STATE_DIR),
                    },
                    "installed_models_count": len(shared_models),
                    "disk_free_gib": round(disk.free / (1024**3), 1),
                },
            )
            return

        if path == "/dm/api/models":
            probe = _probe_splash(self.state.splash_url, self.state.api_key)
            local = scan_shared_models()
            self._send_json(
                200,
                {
                    "live_models": probe.get("models") or [],
                    "live_reachable": probe["reachable"],
                    "local_models": local,
                    "shared_dirs": {
                        "splash_models": str(SHARED_MODELS_DIR),
                        "hf_cache": str(HF_HUB_CACHE_DIR),
                    },
                },
            )
            return

        if path == "/dm/api/workspace":
            self._send_json(
                200,
                {
                    "workspace": str(self.state.workspace),
                    "name": self.state.workspace.name,
                    "suggestions": [
                        str(REPO_ROOT),
                        str(Path.home() / ".gemini/antigravity/scratch"),
                        str(Path.home() / "Desktop"),
                        str(Path.home() / "Documents"),
                    ],
                },
            )
            return

        if path == "/dm/api/tree":
            ws = self.state.workspace
            self._send_json(200, {"workspace": str(ws), "tree": _build_tree(ws)})
            return

        if path == "/dm/api/artifacts":
            self._send_json(200, {"artifacts": _list_artifacts(self.state.workspace)})
            return

        if path == "/dm/api/file":
            rel = (qs.get("path") or [""])[0]
            try:
                target = resolve_workspace_path(self.state.workspace, rel)
                if not target.is_file():
                    self._send_json(404, {"error": f"File not found: {rel}"})
                    return
                raw = target.read_bytes()
                if b"\x00" in raw[:4096]:
                    self._send_json(415, {"error": "Binary file cannot be previewed."})
                    return
                content = raw[:512 * 1024].decode("utf-8", errors="replace")
                mime, _ = mimetypes.guess_type(str(target))
                self._send_json(
                    200,
                    {
                        "path": relative_display(self.state.workspace, target),
                        "content": content,
                        "size": len(raw),
                        "truncated": len(raw) > 512 * 1024,
                        "mime": mime or "text/plain",
                    },
                )
            except ToolError as exc:
                self._send_json(400, {"error": str(exc)})
            return

        if path == "/dm/api/conversations":
            self._send_json(200, {"conversations": self.state.list_conversations()})
            return

        if path.startswith("/dm/api/conversations/"):
            cid = path.removeprefix("/dm/api/conversations/")
            conv = self.state.get_conversation(cid)
            if conv is None:
                self._send_json(404, {"error": "Conversation not found"})
                return
            self._send_json(200, conv)
            return

        self._send_json(404, {"error": "Not found"})

    def do_DELETE(self) -> None:
        path = urllib.parse.urlparse(self.path).path
        if path.startswith("/dm/api/conversations/"):
            cid = path.removeprefix("/dm/api/conversations/")
            ok = self.state.delete_conversation(cid)
            self._send_json(200 if ok else 404, {"ok": ok})
            return
        self._send_json(404, {"error": "Not found"})

    def do_POST(self) -> None:
        path = urllib.parse.urlparse(self.path).path
        try:
            body = self._read_json()
        except Exception as exc:
            self._send_json(400, {"error": f"Invalid JSON: {exc}"})
            return

        if path == "/dm/api/workspace":
            raw_ws = str(body.get("workspace") or "").strip()
            if not raw_ws:
                self._send_json(400, {"error": "workspace is required"})
                return
            candidate = Path(os.path.expanduser(raw_ws))
            if body.get("create"):
                candidate.mkdir(parents=True, exist_ok=True)
            if not candidate.is_dir():
                self._send_json(400, {"error": f"Directory does not exist: {candidate}"})
                return
            with self.state.lock:
                self.state.workspace = candidate.resolve()
                self.state.save_config()
            self._send_json(200, {"ok": True, "workspace": str(self.state.workspace)})
            return

        if path == "/dm/api/settings":
            new_url = str(body.get("splash_url") or "").strip()
            if new_url:
                with self.state.lock:
                    self.state.splash_url = new_url.rstrip("/")
                    if "api_key" in body:
                        self.state.api_key = str(body["api_key"] or "")
                    self.state.save_config()
            self._send_json(200, {"ok": True, "splash_url": self.state.splash_url})
            return

        if path == "/dm/api/file":
            rel = str(body.get("path") or "").strip()
            content = str(body.get("content") if body.get("content") is not None else "")
            try:
                target = resolve_workspace_path(self.state.workspace, rel)
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(content, encoding="utf-8")
                self._send_json(200, {"ok": True, "path": relative_display(self.state.workspace, target)})
            except ToolError as exc:
                self._send_json(400, {"error": str(exc)})
            return

        if path == "/dm/api/conversations":
            saved = self.state.save_conversation(body)
            self._send_json(200, saved)
            return

        if path == "/dm/api/approve":
            run_id = str(body.get("run_id") or "")
            approval_id = str(body.get("approval_id") or "")
            decision = str(body.get("decision") or "deny")
            with self.state.lock:
                run = self.state.runs.get(run_id)
            if not run:
                self._send_json(404, {"error": "Run not found or already finished"})
                return
            ok = run.resolve(approval_id, decision)
            self._send_json(200 if ok else 404, {"ok": ok})
            return

        if path == "/dm/api/stop":
            run_id = str(body.get("run_id") or "")
            with self.state.lock:
                if run_id and run_id in self.state.runs:
                    self.state.runs[run_id].stop()
                    stopped = True
                elif not run_id:
                    for r in self.state.runs.values():
                        r.stop()
                    stopped = True
                else:
                    stopped = False
            self._send_json(200, {"ok": stopped})
            return

        if path == "/dm/api/engine/start":
            model_id = str(body.get("model") or "").strip()
            preset = str(body.get("preset") or "m4_16gb_chat")
            port = int(body.get("port") or 8000)
            if not model_id:
                self._send_json(400, {"error": "model is required"})
                return
            res = self.state.engine.start(model_id, port=port, preset=preset)
            if res.get("ok"):
                with self.state.lock:
                    self.state.splash_url = f"http://127.0.0.1:{port}"
            self._send_json(200 if res.get("ok") else 400, res)
            return

        if path == "/dm/api/engine/stop":
            self._send_json(200, self.state.engine.stop())
            return

        if path == "/dm/api/chat":
            self._handle_chat_sse(body)
            return

        self._send_json(404, {"error": "Not found"})

    def _handle_chat_sse(self, body: dict[str, Any]) -> None:
        messages = body.get("messages") or []
        if not isinstance(messages, list):
            self._send_json(400, {"error": "messages must be a list"})
            return

        run_id = uuid.uuid4().hex[:12]
        run = AgentRun(run_id)
        with self.state.lock:
            self.state.runs[run_id] = run

        cfg = AgentConfig(
            splash_url=str(body.get("splash_url") or self.state.splash_url),
            api_key=str(body.get("api_key") or self.state.api_key or "darkmatter-local"),
            model=str(body.get("model") or ""),
            workspace=self.state.workspace,
            permission_mode=str(body.get("permission_mode") or "ask"),
            enable_files=True if body.get("enable_files") is None else bool(body["enable_files"]),
            enable_shell=True if body.get("enable_shell") is None else bool(body["enable_shell"]),
            enable_web=True if body.get("enable_web") is None else bool(body["enable_web"]),
            enable_thinking=True if body.get("enable_thinking") is None else bool(body["enable_thinking"]),
            temperature=float(body.get("temperature") if body.get("temperature") is not None else 0.2),
            max_tokens=int(body.get("max_tokens") or 8192),
            max_steps=int(body.get("max_steps") or 16),
        )

        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "close")
        self.send_header("X-Accel-Buffering", "no")
        self.end_headers()

        write_lock = threading.Lock()
        client_gone = threading.Event()

        def emit(event: str, data: dict[str, Any]) -> None:
            if client_gone.is_set():
                return
            frame = f"event: {event}\ndata: {json.dumps(data, ensure_ascii=False)}\n\n".encode("utf-8")
            with write_lock:
                try:
                    self.wfile.write(frame)
                    self.wfile.flush()
                except (BrokenPipeError, ConnectionResetError, OSError):
                    client_gone.set()
                    run.stop()

        emit("start", {"run_id": run_id, "workspace": str(cfg.workspace)})
        try:
            new_messages = run_agent_loop(messages, cfg, run, emit)
            emit("done", {"run_id": run_id, "new_messages": new_messages})
        except Exception as exc:
            emit("error", {"message": f"{type(exc).__name__}: {exc}"})
        finally:
            with self.state.lock:
                self.state.runs.pop(run_id, None)


def main() -> None:
    parser = argparse.ArgumentParser(description="DarkMatter Studio — local Antigravity-style UI & agent runtime for Splash")
    parser.add_argument("--host", default="127.0.0.1", help="Host to bind (default: 127.0.0.1)")
    parser.add_argument("--port", type=int, default=8090, help="Port to serve Studio UI (default: 8090)")
    parser.add_argument("--splash-url", default="http://127.0.0.1:8000", help="Running Splash API base URL")
    parser.add_argument("--api-key", default=os.environ.get("SPLASH_API_KEY", ""), help="Optional Splash API key")
    parser.add_argument("--workspace", default=str(REPO_ROOT), help="Initial workspace folder")
    parser.add_argument("--open", action="store_true", help="Open DarkMatter Studio in your default browser")
    parser.add_argument("--auto-start-model", default="", help="Auto-start a model using Splash.app's prebuilt engine")
    parser.add_argument("--preset", default="m4_16gb_chat", choices=["m4_16gb_chat", "m4_16gb_fast", "m4_16gb_quiet"])
    parser.add_argument("--splash-port", type=int, default=8000, help="Port when auto-starting Splash engine")
    args = parser.parse_args()

    state = StudioState(args.splash_url, Path(os.path.expanduser(args.workspace)), api_key=args.api_key)
    DarkMatterHandler.state = state

    if args.auto_start_model:
        res = state.engine.start(args.auto_start_model, port=args.splash_port, preset=args.preset)
        if res.get("ok"):
            state.splash_url = f"http://127.0.0.1:{args.splash_port}"
            print(f"Starting Splash engine: {res['command']}")
        else:
            print(f"Warning: {res.get('error')}", file=sys.stderr)

    server = ThreadingHTTPServer((args.host, args.port), DarkMatterHandler)
    url = f"http://{args.host}:{args.port}"
    print(f"DarkMatter Studio ready at {url}")
    print(f"  Splash API endpoint : {state.splash_url}")
    print(f"  Shared model dir    : {SHARED_MODELS_DIR}")
    print(f"  Shared HF cache     : {HF_HUB_CACHE_DIR}")
    print(f"  Active workspace    : {state.workspace}")
    print(f"  Shared models found : {len(scan_shared_models())}")

    if args.open:
        threading.Timer(0.4, lambda: webbrowser.open(url)).start()

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nShutting down DarkMatter...")
    finally:
        state.engine.stop()
        server.server_close()


if __name__ == "__main__":
    main()
