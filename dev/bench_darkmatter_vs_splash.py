"""Head-to-head benchmark: Regular Splash defaults vs DarkMatter M4 16GB preset.

Runs matched streaming requests against unsloth/Inkling-2-Mini-GGUF:UD-Q2_K_XL
using Splash's exact prebuilt runtime and shared model directory.
"""

from __future__ import annotations

import json
import os
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

PY = "/Applications/Splash.app/Contents/Resources/splash/python/bin/python3"
LAUNCHER = "/Applications/Splash.app/Contents/Resources/splash/install/launcher.py"
MODEL = "unsloth/Inkling-2-Mini-GGUF:UD-Q2_K_XL"
PORT = 8000
BASE = f"http://127.0.0.1:{PORT}"

PROMPTS = [
    ("prose", "Explain how speculative decoding speeds up local LLM inference in about 180 words."),
    (
        "json",
        "Return ONLY a valid JSON object containing an array named 'models' with 6 objects, "
        "each having keys: name, params_b, context_k, quant, best_for. No markdown fences.",
    ),
    (
        "code",
        "Write a clean Python function `merge_intervals(intervals: list[tuple[int, int]]) -> list[tuple[int, int]]` "
        "with type hints, docstring, edge-case handling, and 3 quick assert tests.",
    ),
]


def wait_ready(proc: subprocess.Popen, timeout: int = 180) -> float:
    t0 = time.monotonic()
    while time.monotonic() - t0 < timeout:
        if proc.poll() is not None:
            raise RuntimeError(f"Server exited early with code {proc.poll()}")
        try:
            with urllib.request.urlopen(f"{BASE}/ready", timeout=2) as r:
                if r.status == 200:
                    return time.monotonic() - t0
        except Exception:
            time.sleep(0.5)
    raise TimeoutError("Timed out waiting for /ready")


def get_status() -> dict:
    try:
        with urllib.request.urlopen(f"{BASE}/status", timeout=3) as r:
            return json.loads(r.read().decode("utf-8"))
    except Exception:
        return {}


def run_prompt(name: str, prompt: str, salt: str, max_tokens: int = 320) -> dict:
    payload = {
        "model": MODEL,
        "messages": [{"role": "user", "content": prompt}],
        "stream": True,
        "stream_options": {"include_usage": True},
        "temperature": 0,
        "max_tokens": max_tokens,
        "cache_salt": salt,
    }
    req = urllib.request.Request(
        f"{BASE}/v1/chat/completions",
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json", "Accept": "text/event-stream"},
        method="POST",
    )
    t0 = time.monotonic()
    t_first = None
    chunks = 0
    comp_tokens = 0
    prompt_tokens = 0
    reasoning_chars = 0
    content_chars = 0
    finish_reason = None

    with urllib.request.urlopen(req, timeout=180) as resp:
        for raw in resp:
            line = raw.decode("utf-8", errors="replace").strip()
            if not line.startswith("data:"):
                continue
            ds = line[5:].strip()
            if ds == "[DONE]":
                break
            try:
                obj = json.loads(ds)
            except json.JSONDecodeError:
                continue
            if obj.get("usage"):
                comp_tokens = int(obj["usage"].get("completion_tokens") or 0)
                prompt_tokens = int(obj["usage"].get("prompt_tokens") or 0)
            choices = obj.get("choices") or []
            if not choices:
                continue
            if choices[0].get("finish_reason"):
                finish_reason = choices[0]["finish_reason"]
            delta = choices[0].get("delta") or {}
            rc = delta.get("reasoning_content") or ""
            ct = delta.get("content") or ""
            if rc or ct:
                if t_first is None:
                    t_first = time.monotonic()
                chunks += 1
                reasoning_chars += len(rc)
                content_chars += len(ct)

    t_end = time.monotonic()
    ttft_ms = int(((t_first or t_end) - t0) * 1000)
    decode_s = max(0.001, t_end - (t_first or t0))
    tok_s = round(comp_tokens / decode_s, 2) if comp_tokens else 0.0
    return {
        "prompt": name,
        "ttft_ms": ttft_ms,
        "total_s": round(t_end - t0, 2),
        "prompt_tokens": prompt_tokens,
        "completion_tokens": comp_tokens,
        "decode_tok_s": tok_s,
        "reasoning_chars": reasoning_chars,
        "content_chars": content_chars,
        "finish_reason": finish_reason,
    }


def start_server(extra_args: list[str], log_path: Path) -> subprocess.Popen:
    env = os.environ.copy()
    env["SPLASH_DATA_DIR"] = str(Path.home() / "Library/Application Support/Splash")
    env["HF_HUB_CACHE"] = str(Path.home() / ".cache/huggingface/hub")
    cmd = [PY, "-I", "-B", "-u", LAUNCHER, "serve", "--model", MODEL, "--port", str(PORT), "--host", "127.0.0.1", *extra_args]
    lf = open(log_path, "w")
    return subprocess.Popen(cmd, env=env, stdout=lf, stderr=subprocess.STDOUT, start_new_session=True)


def stop_server(proc: subprocess.Popen) -> None:
    try:
        os.killpg(os.getpgid(proc.pid), signal.SIGTERM)
        proc.wait(timeout=15)
    except Exception:
        try:
            os.killpg(os.getpgid(proc.pid), signal.SIGKILL)
        except Exception:
            pass
    time.sleep(2)


def main() -> None:
    mode = sys.argv[1] if len(sys.argv) > 1 else "regular"
    keep_alive = "--keep" in sys.argv
    extra: list[str] = []
    if mode == "darkmatter":
        extra = ["--language-only", "--max-concurrent-requests", "1", "--state-format", "bf16", "--max-context", "48K", "--max-cache-disk", "2G", "--max-cache-disk-writes", "20G"]
    elif mode == "darkmatter_fast":
        extra = ["--language-only", "--max-concurrent-requests", "1", "--state-format", "bf16", "--max-cache-disk", "0", "--max-context", "48K", "--reasoning-effort", "none"]
    elif mode == "darkmatter_auto_disk":
        extra = ["--language-only", "--max-concurrent-requests", "1", "--state-format", "bf16", "--max-context", "48K"]

    log_path = Path(f"/Users/ricanderss/.gemini/antigravity/brain/dd92131e-9bb4-4afc-9a90-c81bac9dcc59/scratch/bench-{mode}.log")
    print(f"=== Starting [{mode}] with args: {extra} ===")
    proc = start_server(extra, log_path)
    try:
        load_s = wait_ready(proc, timeout=180)
        print(f"READY in {load_s:.2f}s (pid={proc.pid})")
        st = get_status()
        mp = st.get("memory_plan") or {}
        print("memory_plan:", json.dumps(mp)[:500])

        # Warmup 1 tiny call so Metal kernels are settled before timing
        _ = run_prompt("warmup", "Reply with just: OK", f"warmup-{mode}", max_tokens=16)

        results = []
        for idx, (name, prompt) in enumerate(PROMPTS):
            r = run_prompt(name, prompt, f"{mode}-{idx}-{int(time.time())}", max_tokens=360)
            results.append(r)
            print(f"  [{name:5s}] TTFT={r['ttft_ms']:5d}ms  decode={r['decode_tok_s']:6.2f} tok/s  comp={r['completion_tokens']:3d} tok  total={r['total_s']:5.2f}s  reason_ch={r['reasoning_chars']}  out_ch={r['content_chars']}  finish={r['finish_reason']}")

        summary = {
            "mode": mode,
            "extra_args": extra,
            "load_s": round(load_s, 2),
            "memory_plan": mp,
            "results": results,
            "median_tok_s": sorted(x["decode_tok_s"] for x in results)[len(results) // 2],
            "median_ttft_ms": sorted(x["ttft_ms"] for x in results)[len(results) // 2],
            "server_pid": proc.pid,
        }
        out_file = Path(f"/Users/ricanderss/.gemini/antigravity/brain/dd92131e-9bb4-4afc-9a90-c81bac9dcc59/scratch/bench-{mode}.json")
        out_file.write_text(json.dumps(summary, indent=2))
        print(f"Saved {out_file}")
    finally:
        if not keep_alive:
            print(f"Stopping [{mode}]...")
            stop_server(proc)
        else:
            print(f"Keeping [{mode}] alive on {BASE} (pid={proc.pid})")


if __name__ == "__main__":
    main()
