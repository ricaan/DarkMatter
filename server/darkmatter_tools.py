"""Native tool execution engine for DarkMatter.

Provides pure-stdlib workspace file tools, shell execution, live web search,
webpage fetching, task planning, and artifact saving with strict workspace
path confinement and unified diffs.
"""

from __future__ import annotations

import difflib
import fnmatch
import gzip
import html
import ipaddress
import json
import os
import re
import socket
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from html.parser import HTMLParser
from pathlib import Path
from typing import Any

SKIP_DIRS = {
    ".git",
    ".hg",
    ".svn",
    "node_modules",
    "__pycache__",
    ".pytest_cache",
    ".mypy_cache",
    ".ruff_cache",
    ".venv",
    "venv",
    "dist",
    "build",
    ".next",
    ".DS_Store",
}

MAX_READ_BYTES = 512 * 1024
MAX_OUTPUT_CHARS = 24000
MAX_WEB_CHARS = 20000
HTTP_TIMEOUT = 15
USER_AGENT = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)


class ToolError(Exception):
    """Raised when a tool call fails validation or execution."""


# ---------------------------------------------------------------------------
# Tool classification & deterministic OpenAI schemas (stable for KV cache)
# ---------------------------------------------------------------------------

TOOL_GROUPS: dict[str, str] = {
    "update_plan": "plan",
    "save_artifact": "files_write",
    "list_dir": "files_read",
    "read_file": "files_read",
    "search_files": "files_read",
    "write_file": "files_write",
    "edit_file": "files_write",
    "delete_file": "files_write",
    "run_command": "shell",
    "web_search": "web",
    "fetch_url": "web",
}


def classify_tool(name: str) -> str:
    return TOOL_GROUPS.get(name, "shell")


def needs_approval(name: str, permission_mode: str) -> bool:
    """Return True if executing `name` requires explicit user approval."""
    group = classify_tool(name)
    if permission_mode == "auto":
        return False
    if permission_mode == "readonly":
        return False  # readonly strips write/shell tools before calling model
    # "ask" mode: auto-allow reads/plans/web, prompt for writes & shell
    return group in ("files_write", "shell")


def _tool_spec(name: str, description: str, properties: dict[str, Any], required: list[str] | None = None) -> dict[str, Any]:
    return {
        "type": "function",
        "function": {
            "name": name,
            "description": description,
            "parameters": {
                "type": "object",
                "properties": properties,
                "required": required or [],
                "additionalProperties": False,
            },
        },
    }


ALL_TOOL_SCHEMAS: list[dict[str, Any]] = [
    _tool_spec(
        "list_dir",
        "List files and subdirectories inside the active workspace.",
        {
            "path": {"type": "string", "description": "Relative path within workspace (default '.')."},
            "max_depth": {"type": "integer", "description": "Directory recursion depth (1-4, default 2)."},
        },
    ),
    _tool_spec(
        "read_file",
        "Read a text file from the workspace with line numbers.",
        {
            "path": {"type": "string", "description": "Relative path within workspace."},
            "start_line": {"type": "integer", "description": "1-based start line (default 1)."},
            "end_line": {"type": "integer", "description": "1-based inclusive end line (default 250)."},
        },
        required=["path"],
    ),
    _tool_spec(
        "search_files",
        "Search for text or regex across files in the workspace.",
        {
            "query": {"type": "string", "description": "Literal text or regular expression to find."},
            "path": {"type": "string", "description": "Subdirectory to search (default '.')."},
            "file_pattern": {"type": "string", "description": "Glob pattern like '*.py' or '*.js' (default '*')."},
            "is_regex": {"type": "boolean", "description": "Treat query as a regex (default false)."},
        },
        required=["query"],
    ),
    _tool_spec(
        "write_file",
        "Create a new file or overwrite an existing file in the workspace. Parent directories are created automatically.",
        {
            "path": {"type": "string", "description": "Relative file path within workspace."},
            "content": {"type": "string", "description": "Full text content to write."},
            "overwrite": {"type": "boolean", "description": "Allow replacing an existing file (default true)."},
        },
        required=["path", "content"],
    ),
    _tool_spec(
        "edit_file",
        "Edit an existing workspace file by replacing an exact text snippet with new text.",
        {
            "path": {"type": "string", "description": "Relative file path within workspace."},
            "target": {"type": "string", "description": "Exact existing text to replace (must match uniquely)."},
            "replacement": {"type": "string", "description": "Replacement text."},
        },
        required=["path", "target", "replacement"],
    ),
    _tool_spec(
        "delete_file",
        "Delete a file inside the workspace.",
        {
            "path": {"type": "string", "description": "Relative file path within workspace."},
        },
        required=["path"],
    ),
    _tool_spec(
        "run_command",
        "Run a shell command (zsh) inside the active workspace directory and return stdout, stderr, and exit code.",
        {
            "command": {"type": "string", "description": "Shell command to execute."},
            "timeout": {"type": "integer", "description": "Timeout in seconds (1-120, default 30)."},
        },
        required=["command"],
    ),
    _tool_spec(
        "web_search",
        "Search the live internet and return titles, URLs, and snippets.",
        {
            "query": {"type": "string", "description": "Search query."},
            "max_results": {"type": "integer", "description": "Maximum results (1-10, default 6)."},
        },
        required=["query"],
    ),
    _tool_spec(
        "fetch_url",
        "Fetch a public HTTP/HTTPS webpage or API endpoint and return clean readable text.",
        {
            "url": {"type": "string", "description": "Full http:// or https:// URL."},
            "max_chars": {"type": "integer", "description": "Maximum characters to return (default 16000)."},
        },
        required=["url"],
    ),
    _tool_spec(
        "update_plan",
        "Update the visible task checklist in the DarkMatter UI for multi-step tasks.",
        {
            "steps": {
                "type": "array",
                "description": "Ordered list of plan steps.",
                "items": {
                    "type": "object",
                    "properties": {
                        "title": {"type": "string", "description": "Short imperative step title."},
                        "status": {
                            "type": "string",
                            "enum": ["pending", "in_progress", "done", "failed", "skipped"],
                        },
                    },
                    "required": ["title", "status"],
                    "additionalProperties": False,
                },
            }
        },
        required=["steps"],
    ),
    _tool_spec(
        "save_artifact",
        "Save a structured markdown document (plan, report, spec, summary) to .darkmatter/artifacts/ and display it in the Inspector pane.",
        {
            "title": {"type": "string", "description": "Human-readable title."},
            "filename": {"type": "string", "description": "Filename ending in .md (e.g. 'plan.md')."},
            "content": {"type": "string", "description": "Markdown content."},
        },
        required=["title", "filename", "content"],
    ),
]


def get_tool_schemas(
    *,
    enable_files: bool = True,
    enable_shell: bool = True,
    enable_web: bool = True,
    permission_mode: str = "ask",
) -> list[dict[str, Any]]:
    """Return enabled tool schemas in a fixed deterministic order."""
    out: list[dict[str, Any]] = []
    readonly = permission_mode == "readonly"
    for schema in ALL_TOOL_SCHEMAS:
        name = schema["function"]["name"]
        group = classify_tool(name)
        if group == "plan":
            out.append(schema)
        elif group == "files_read" and enable_files:
            out.append(schema)
        elif group == "files_write" and enable_files and not readonly:
            out.append(schema)
        elif group == "shell" and enable_shell and not readonly:
            out.append(schema)
        elif group == "web" and enable_web:
            out.append(schema)
    return out


# ---------------------------------------------------------------------------
# Workspace path safety
# ---------------------------------------------------------------------------

def resolve_workspace_path(workspace: Path, raw_path: str) -> Path:
    """Resolve `raw_path` safely inside `workspace` (blocks traversal & escapes)."""
    ws_root = workspace.resolve()
    rel = (raw_path or ".").strip()
    if rel.startswith("~"):
        candidate = Path(os.path.expanduser(rel))
    elif os.path.isabs(rel):
        candidate = Path(rel)
    else:
        candidate = ws_root / rel
    resolved = candidate.resolve()
    try:
        resolved.relative_to(ws_root)
    except ValueError as exc:
        raise ToolError(f"Path '{raw_path}' escapes workspace '{ws_root}'.") from exc
    return resolved


def relative_display(workspace: Path, path: Path) -> str:
    try:
        rel = path.resolve().relative_to(workspace.resolve())
        return "." if str(rel) == "" else rel.as_posix()
    except ValueError:
        return str(path)


def _unified_diff(rel_path: str, old: str, new: str, max_lines: int = 180) -> str:
    lines = list(
        difflib.unified_diff(
            old.splitlines(keepends=False),
            new.splitlines(keepends=False),
            fromfile=f"a/{rel_path}",
            tofile=f"b/{rel_path}",
            lineterm="",
            n=3,
        )
    )
    if len(lines) > max_lines:
        extra = len(lines) - max_lines
        lines = lines[:max_lines] + [f"... ({extra} more diff lines truncated)"]
    return "\n".join(lines)


def _truncate(text: str, limit: int = MAX_OUTPUT_CHARS) -> tuple[str, bool]:
    if len(text) <= limit:
        return text, False
    return text[:limit] + f"\n... [truncated {len(text) - limit} chars]", True


# ---------------------------------------------------------------------------
# HTML -> clean readable text & DuckDuckGo HTML search parsing
# ---------------------------------------------------------------------------

class _TextExtractor(HTMLParser):
    """Lightweight HTML-to-text converter preserving basic structure."""

    _SKIP_TAGS = {"script", "style", "noscript", "svg", "template", "head", "nav", "footer", "aside", "form"}
    _BLOCK_TAGS = {"p", "div", "section", "article", "header", "footer", "li", "tr", "br", "h1", "h2", "h3", "h4", "h5", "h6", "pre", "blockquote"}

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.parts: list[str] = []
        self._skip_depth = 0
        self._title: list[str] = []
        self._in_title = False

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        t = tag.lower()
        if t == "title":
            self._in_title = True
        if t in self._SKIP_TAGS:
            self._skip_depth += 1
            return
        if self._skip_depth == 0:
            if t in ("h1", "h2", "h3"):
                self.parts.append("\n\n" + ("#" * int(t[1])) + " ")
            elif t == "li":
                self.parts.append("\n- ")
            elif t in self._BLOCK_TAGS:
                self.parts.append("\n")

    def handle_endtag(self, tag: str) -> None:
        t = tag.lower()
        if t == "title":
            self._in_title = False
        if t in self._SKIP_TAGS and self._skip_depth > 0:
            self._skip_depth -= 1
            return
        if self._skip_depth == 0 and t in self._BLOCK_TAGS:
            self.parts.append("\n")

    def handle_data(self, data: str) -> None:
        if self._in_title:
            self._title.append(data)
        if self._skip_depth > 0:
            return
        cleaned = re.sub(r"[ \t\r\f\v]+", " ", data)
        if cleaned:
            self.parts.append(cleaned)

    def get_text(self) -> tuple[str, str]:
        raw = "".join(self.parts)
        raw = re.sub(r"[ \t]+\n", "\n", raw)
        raw = re.sub(r"\n{3,}", "\n\n", raw).strip()
        title = " ".join(self._title).strip()
        return title, raw


class _DDGParser(HTMLParser):
    """Parse DuckDuckGo HTML search results without external dependencies."""

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.results: list[dict[str, str]] = []
        self._in_title = False
        self._in_snippet = False
        self._current_url = ""
        self._current_title: list[str] = []
        self._current_snippet: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        attr_map = dict(attrs)
        cls = attr_map.get("class") or ""
        if tag == "a" and "result__a" in cls:
            self._in_title = True
            self._current_url = _unwrap_ddg_url(attr_map.get("href") or "")
            self._current_title = []
        elif tag in ("a", "div", "span") and "result__snippet" in cls:
            self._in_snippet = True
            self._current_snippet = []

    def handle_endtag(self, tag: str) -> None:
        if tag == "a" and self._in_title:
            self._in_title = False
            title = " ".join("".join(self._current_title).split())
            if self._current_url and title:
                self.results.append({"title": title, "url": self._current_url, "snippet": ""})
        elif tag in ("a", "div", "span") and self._in_snippet:
            self._in_snippet = False
            snippet = " ".join("".join(self._current_snippet).split())
            if self.results and not self.results[-1]["snippet"]:
                self.results[-1]["snippet"] = snippet

    def handle_data(self, data: str) -> None:
        if self._in_title:
            self._current_title.append(data)
        elif self._in_snippet:
            self._current_snippet.append(data)


def _unwrap_ddg_url(href: str) -> str:
    if href.startswith("//"):
        href = "https:" + href
    parsed = urllib.parse.urlparse(href)
    if "duckduckgo.com" in parsed.netloc and parsed.path.startswith("/l/"):
        qs = urllib.parse.parse_qs(parsed.query)
        if "uddg" in qs and qs["uddg"]:
            return qs["uddg"][0]
    return href


def _validate_public_http_url(url: str) -> None:
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme not in ("http", "https"):
        raise ToolError(f"Only http:// and https:// URLs are allowed (got '{parsed.scheme}').")
    host = parsed.hostname
    if not host:
        raise ToolError("URL is missing a hostname.")
    if host.lower() in ("localhost", "127.0.0.1", "::1", "0.0.0.0"):
        raise ToolError(f"Refusing to fetch loopback host '{host}'.")
    try:
        ip = ipaddress.ip_address(host)
        if ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_reserved:
            raise ToolError(f"Refusing to fetch private/reserved IP '{host}'.")
    except ValueError:
        # Hostname, resolve safely
        try:
            infos = socket.getaddrinfo(host, parsed.port or (443 if parsed.scheme == "https" else 80), type=socket.SOCK_STREAM)
            for info in infos:
                resolved_ip = ipaddress.ip_address(info[4][0])
                if resolved_ip.is_private or resolved_ip.is_loopback or resolved_ip.is_link_local:
                    raise ToolError(f"Refusing to fetch host '{host}' resolving to private IP '{resolved_ip}'.")
        except socket.gaierror:
            pass


def _http_get(url: str, *, accept: str = "text/html,application/json,text/plain;q=0.9,*/*;q=0.5", timeout: int = HTTP_TIMEOUT) -> tuple[str, str, str]:
    """Perform HTTP GET returning (final_url, content_type, decoded_text)."""
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": USER_AGENT,
            "Accept": accept,
            "Accept-Encoding": "gzip, identity",
            "Accept-Language": "en-US,en;q=0.9",
        },
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        final_url = resp.geturl()
        ctype = (resp.headers.get("Content-Type") or "text/plain").lower()
        encoding = (resp.headers.get("Content-Encoding") or "").lower()
        raw = resp.read(2 * 1024 * 1024)  # 2 MB cap
        if "gzip" in encoding:
            try:
                raw = gzip.decompress(raw)
            except OSError:
                pass
        charset_match = re.search(r"charset=([\w\-]+)", ctype)
        charset = charset_match.group(1) if charset_match else "utf-8"
        try:
            text = raw.decode(charset, errors="replace")
        except LookupError:
            text = raw.decode("utf-8", errors="replace")
        return final_url, ctype, text


# ---------------------------------------------------------------------------
# Tool Executor
# ---------------------------------------------------------------------------

@dataclass
class ToolOutcome:
    ok: bool
    content: str  # JSON string returned to the LLM
    summary: str  # Short label for UI card
    meta: dict[str, Any]  # Structured extras (diff, sources, plan, artifact, exit_code)


class ToolExecutor:
    """Executes DarkMatter native tools within a workspace directory."""

    def __init__(self, workspace: Path) -> None:
        self.workspace = workspace.resolve()

    def set_workspace(self, workspace: Path) -> None:
        self.workspace = workspace.resolve()

    def execute(self, name: str, args: dict[str, Any]) -> ToolOutcome:
        handlers = {
            "list_dir": self._list_dir,
            "read_file": self._read_file,
            "search_files": self._search_files,
            "write_file": self._write_file,
            "edit_file": self._edit_file,
            "delete_file": self._delete_file,
            "run_command": self._run_command,
            "web_search": self._web_search,
            "fetch_url": self._fetch_url,
            "update_plan": self._update_plan,
            "save_artifact": self._save_artifact,
        }
        fn = handlers.get(name)
        if fn is None:
            return self._error(f"Unknown tool: {name}")
        try:
            return fn(args or {})
        except ToolError as exc:
            return self._error(str(exc))
        except Exception as exc:
            return self._error(f"{type(exc).__name__}: {exc}")

    @staticmethod
    def _ok(payload: dict[str, Any], summary: str, meta: dict[str, Any] | None = None) -> ToolOutcome:
        return ToolOutcome(
            ok=True,
            content=json.dumps(payload, ensure_ascii=False),
            summary=summary,
            meta=meta or {},
        )

    @staticmethod
    def _error(message: str) -> ToolOutcome:
        return ToolOutcome(
            ok=False,
            content=json.dumps({"error": message}, ensure_ascii=False),
            summary=message[:120],
            meta={"error": message},
        )

    def _list_dir(self, args: dict[str, Any]) -> ToolOutcome:
        target = resolve_workspace_path(self.workspace, str(args.get("path") or "."))
        if not target.exists():
            raise ToolError(f"Directory does not exist: {relative_display(self.workspace, target)}")
        if not target.is_dir():
            raise ToolError(f"Not a directory: {relative_display(self.workspace, target)}")
        max_depth = max(1, min(4, int(args.get("max_depth") or 2)))
        entries: list[dict[str, Any]] = []
        cap = 250

        def walk(cur: Path, depth: int) -> None:
            if len(entries) >= cap:
                return
            try:
                children = sorted(cur.iterdir(), key=lambda p: (not p.is_dir(), p.name.lower()))
            except PermissionError:
                return
            for child in children:
                if len(entries) >= cap:
                    break
                if child.name in SKIP_DIRS:
                    continue
                is_dir = child.is_dir()
                item: dict[str, Any] = {
                    "path": relative_display(self.workspace, child),
                    "type": "dir" if is_dir else "file",
                }
                if not is_dir:
                    try:
                        item["size"] = child.stat().st_size
                    except OSError:
                        pass
                entries.append(item)
                if is_dir and depth < max_depth:
                    walk(child, depth + 1)

        walk(target, 1)
        rel = relative_display(self.workspace, target)
        return self._ok(
            {"directory": rel, "entries": entries, "truncated": len(entries) >= cap},
            f"Listed {len(entries)} items in {rel}",
        )

    def _read_file(self, args: dict[str, Any]) -> ToolOutcome:
        raw_path = str(args.get("path") or "")
        if not raw_path:
            raise ToolError("'path' is required.")
        target = resolve_workspace_path(self.workspace, raw_path)
        if not target.exists():
            raise ToolError(f"File not found: {raw_path}")
        if not target.is_file():
            raise ToolError(f"Not a file: {raw_path}")
        size = target.stat().st_size
        if size > MAX_READ_BYTES * 4:
            raise ToolError(f"File is too large to read directly ({size} bytes).")
        raw = target.read_bytes()
        if b"\x00" in raw[:4096]:
            raise ToolError(f"File appears to be binary: {raw_path}")
        text = raw.decode("utf-8", errors="replace")
        all_lines = text.splitlines()
        total = len(all_lines)
        start = max(1, int(args.get("start_line") or 1))
        end = min(total, int(args.get("end_line") or (start + 249)))
        if end < start and total > 0:
            end = start
        sliced = all_lines[start - 1 : end]
        numbered = "\n".join(f"{start + i}: {line}" for i, line in enumerate(sliced))
        numbered, truncated = _truncate(numbered)
        rel = relative_display(self.workspace, target)
        return self._ok(
            {
                "path": rel,
                "start_line": start,
                "end_line": end,
                "total_lines": total,
                "content": numbered,
                "truncated": truncated or end < total,
            },
            f"Read {rel} (L{start}–{end} of {total})",
            meta={"path": rel},
        )

    def _search_files(self, args: dict[str, Any]) -> ToolOutcome:
        query = str(args.get("query") or "")
        if not query:
            raise ToolError("'query' is required.")
        root = resolve_workspace_path(self.workspace, str(args.get("path") or "."))
        if not root.exists():
            raise ToolError(f"Path not found: {args.get('path')}")
        file_pattern = str(args.get("file_pattern") or "*")
        is_regex = bool(args.get("is_regex"))
        pattern = re.compile(query, re.IGNORECASE) if is_regex else None
        needle = query.lower()

        matches: list[dict[str, Any]] = []
        max_matches = 80
        files_scanned = 0

        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
            for fname in sorted(filenames):
                if not fnmatch.fnmatch(fname, file_pattern):
                    continue
                fpath = Path(dirpath) / fname
                files_scanned += 1
                if files_scanned > 2000 or len(matches) >= max_matches:
                    break
                try:
                    if fpath.stat().st_size > MAX_READ_BYTES:
                        continue
                    raw = fpath.read_bytes()
                    if b"\x00" in raw[:2048]:
                        continue
                    lines = raw.decode("utf-8", errors="replace").splitlines()
                except OSError:
                    continue
                rel = relative_display(self.workspace, fpath)
                for idx, line in enumerate(lines, start=1):
                    hit = bool(pattern.search(line)) if pattern else (needle in line.lower())
                    if hit:
                        matches.append({"path": rel, "line": idx, "text": line[:240]})
                        if len(matches) >= max_matches:
                            break
            if files_scanned > 2000 or len(matches) >= max_matches:
                break

        return self._ok(
            {
                "query": query,
                "matches": matches,
                "files_scanned": files_scanned,
                "truncated": len(matches) >= max_matches,
            },
            f"Found {len(matches)} matches for '{query}'",
        )

    def _write_file(self, args: dict[str, Any]) -> ToolOutcome:
        raw_path = str(args.get("path") or "")
        if not raw_path:
            raise ToolError("'path' is required.")
        content = str(args.get("content") if args.get("content") is not None else "")
        overwrite = True if args.get("overwrite") is None else bool(args.get("overwrite"))
        target = resolve_workspace_path(self.workspace, raw_path)
        if target == self.workspace:
            raise ToolError("Cannot overwrite workspace root directory.")
        existed = target.exists()
        if existed and target.is_dir():
            raise ToolError(f"Path is a directory: {raw_path}")
        if existed and not overwrite:
            raise ToolError(f"File already exists and overwrite=false: {raw_path}")
        old_content = target.read_text(encoding="utf-8", errors="replace") if existed else ""
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8")
        rel = relative_display(self.workspace, target)
        diff = _unified_diff(rel, old_content, content)
        action = "Updated" if existed else "Created"
        line_count = len(content.splitlines())
        return self._ok(
            {"path": rel, "created": not existed, "bytes": len(content.encode("utf-8")), "lines": line_count},
            f"{action} {rel} ({line_count} lines)",
            meta={"path": rel, "diff": diff, "change": "modified" if existed else "created"},
        )

    def _edit_file(self, args: dict[str, Any]) -> ToolOutcome:
        raw_path = str(args.get("path") or "")
        target_text = str(args.get("target") if args.get("target") is not None else "")
        replacement = str(args.get("replacement") if args.get("replacement") is not None else "")
        if not raw_path or not target_text:
            raise ToolError("'path' and 'target' are required.")
        fpath = resolve_workspace_path(self.workspace, raw_path)
        if not fpath.is_file():
            raise ToolError(f"File not found: {raw_path}")
        old_content = fpath.read_text(encoding="utf-8", errors="replace")
        count = old_content.count(target_text)
        if count == 0:
            raise ToolError(f"Target snippet not found in {raw_path}. Read the file first to match exact text.")
        if count > 1:
            raise ToolError(f"Target snippet matched {count} times in {raw_path}. Provide more surrounding context.")
        new_content = old_content.replace(target_text, replacement, 1)
        fpath.write_text(new_content, encoding="utf-8")
        rel = relative_display(self.workspace, fpath)
        diff = _unified_diff(rel, old_content, new_content)
        return self._ok(
            {"path": rel, "edited": True},
            f"Edited {rel}",
            meta={"path": rel, "diff": diff, "change": "modified"},
        )

    def _delete_file(self, args: dict[str, Any]) -> ToolOutcome:
        raw_path = str(args.get("path") or "")
        if not raw_path:
            raise ToolError("'path' is required.")
        target = resolve_workspace_path(self.workspace, raw_path)
        if target == self.workspace:
            raise ToolError("Cannot delete workspace root.")
        if not target.exists():
            raise ToolError(f"File not found: {raw_path}")
        if target.is_dir():
            raise ToolError(f"Refusing to delete directory with delete_file: {raw_path}")
        rel = relative_display(self.workspace, target)
        target.unlink()
        return self._ok({"path": rel, "deleted": True}, f"Deleted {rel}", meta={"path": rel, "change": "deleted"})

    def _run_command(self, args: dict[str, Any]) -> ToolOutcome:
        command = str(args.get("command") or "").strip()
        if not command:
            raise ToolError("'command' is required.")
        timeout = max(1, min(120, int(args.get("timeout") or 30)))
        t0 = time.monotonic()
        try:
            proc = subprocess.run(
                ["/bin/zsh", "-c", command],
                cwd=str(self.workspace),
                capture_output=True,
                text=True,
                timeout=timeout,
            )
            elapsed_ms = int((time.monotonic() - t0) * 1000)
            stdout, out_trunc = _truncate(proc.stdout or "", 14000)
            stderr, err_trunc = _truncate(proc.stderr or "", 6000)
            ok = proc.returncode == 0
            return ToolOutcome(
                ok=ok,
                content=json.dumps(
                    {
                        "command": command,
                        "exit_code": proc.returncode,
                        "stdout": stdout,
                        "stderr": stderr,
                        "duration_ms": elapsed_ms,
                        "truncated": out_trunc or err_trunc,
                    },
                    ensure_ascii=False,
                ),
                summary=f"Exit {proc.returncode} ({elapsed_ms} ms): {command[:60]}",
                meta={"command": command, "exit_code": proc.returncode, "stdout": stdout, "stderr": stderr, "duration_ms": elapsed_ms},
            )
        except subprocess.TimeoutExpired:
            return self._error(f"Command timed out after {timeout}s: {command}")

    def _web_search(self, args: dict[str, Any]) -> ToolOutcome:
        query = str(args.get("query") or "").strip()
        if not query:
            raise ToolError("'query' is required.")
        max_results = max(1, min(10, int(args.get("max_results") or 6)))
        url = "https://html.duckduckgo.com/html/?" + urllib.parse.urlencode({"q": query})
        try:
            _, _, body = _http_get(url, accept="text/html", timeout=HTTP_TIMEOUT)
        except urllib.error.URLError as exc:
            raise ToolError(f"Web search failed: {exc}") from exc

        # Never attempt to bypass CAPTCHAs or anti-bot gates.
        lowered = body.lower()
        if "anomaly-modal" in lowered or "verify you are human" in lowered or "captcha" in lowered and "result__a" not in lowered:
            raise ToolError("Search engine requested human verification (CAPTCHA). Try fetch_url on a direct URL instead.")

        parser = _DDGParser()
        parser.feed(body)
        results = parser.results[:max_results]
        if not results:
            # Fallback to Wikipedia API if DDG returned no parseable HTML results
            try:
                wiki_url = (
                    "https://en.wikipedia.org/w/api.php?action=query&list=search&format=json"
                    f"&srlimit={min(max_results, 5)}&srsearch={urllib.parse.quote(query)}"
                )
                _, _, wbody = _http_get(wiki_url, accept="application/json", timeout=10)
                wdata = json.loads(wbody)
                for item in wdata.get("query", {}).get("search", []):
                    title = item.get("title", "")
                    snippet = html.unescape(re.sub(r"<[^>]+>", "", item.get("snippet", "")))
                    results.append(
                        {
                            "title": title,
                            "url": f"https://en.wikipedia.org/wiki/{urllib.parse.quote(title.replace(' ', '_'))}",
                            "snippet": snippet,
                        }
                    )
            except Exception:
                pass
        return self._ok(
            {"query": query, "results": results, "count": len(results)},
            f"Searched '{query}' ({len(results)} results)",
            meta={"sources": results, "query": query},
        )

    def _fetch_url(self, args: dict[str, Any]) -> ToolOutcome:
        url = str(args.get("url") or "").strip()
        if not url:
            raise ToolError("'url' is required.")
        _validate_public_http_url(url)
        max_chars = max(1000, min(MAX_WEB_CHARS, int(args.get("max_chars") or 6000)))
        try:
            final_url, ctype, body = _http_get(url, timeout=HTTP_TIMEOUT)
        except urllib.error.URLError as exc:
            raise ToolError(f"Failed to fetch URL: {exc}") from exc
        if "html" in ctype:
            extractor = _TextExtractor()
            extractor.feed(body)
            title, text = extractor.get_text()
        elif "json" in ctype:
            title = final_url
            try:
                text = json.dumps(json.loads(body), indent=2, ensure_ascii=False)
            except json.JSONDecodeError:
                text = body
        else:
            title = final_url
            text = body.strip()
        text, truncated = _truncate(text, max_chars)
        return self._ok(
            {"url": final_url, "title": title, "content_type": ctype, "content": text, "truncated": truncated},
            f"Fetched {urllib.parse.urlparse(final_url).netloc} ({len(text)} chars)",
            meta={"url": final_url, "title": title},
        )

    def _update_plan(self, args: dict[str, Any]) -> ToolOutcome:
        raw_steps = args.get("steps")
        if not isinstance(raw_steps, list):
            raise ToolError("'steps' must be a list.")
        allowed = {"pending", "in_progress", "done", "failed", "skipped"}
        steps = []
        for s in raw_steps[:20]:
            if isinstance(s, dict) and s.get("title"):
                st = str(s.get("status") or "pending")
                steps.append({"title": str(s["title"])[:120], "status": st if st in allowed else "pending"})
        done = sum(1 for s in steps if s["status"] == "done")
        return self._ok(
            {"steps": steps, "completed": done, "total": len(steps)},
            f"Updated plan ({done}/{len(steps)} done)",
            meta={"plan": steps},
        )

    def _save_artifact(self, args: dict[str, Any]) -> ToolOutcome:
        title = str(args.get("title") or "Artifact").strip()
        filename = str(args.get("filename") or "artifact.md").strip()
        content = str(args.get("content") or "")
        safe_name = re.sub(r"[^a-zA-Z0-9._-]+", "-", os.path.basename(filename)).strip(".-") or "artifact.md"
        if not safe_name.endswith(".md"):
            safe_name += ".md"
        rel = f".darkmatter/artifacts/{safe_name}"
        target = resolve_workspace_path(self.workspace, rel)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8")
        return self._ok(
            {"title": title, "path": rel, "bytes": len(content.encode("utf-8"))},
            f"Saved artifact: {title}",
            meta={"artifact": {"title": title, "path": rel, "content": content}},
        )
