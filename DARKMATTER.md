# DarkMatter

Your in-house, Antigravity-style local AI workspace built on **Splash** (`incoai/splash`), designed for Apple Silicon (**M4 16 GB** friendly) with **zero model duplication**.

## Why zero duplication?

DarkMatter explicitly points at the exact same storage directories used by `/Applications/Splash.app`:

- **Prepared models:** `~/Library/Application Support/Splash/models` (`SPLASH_DATA_DIR`)
- **Hugging Face cache:** `~/.cache/huggingface/hub` (`HF_HUB_CACHE`)
- **Engine runtime:** `/Applications/Splash.app/Contents/Resources/splash` (no Xcode/Metal recompile, no Homebrew, no Node needed!)
- **DarkMatter conversations & config:** kept separately in `~/Library/Application Support/Splash/DarkMatter/` so Splash's own `Chats/` folder stays untouched.

## Quick start

```bash
cd /Users/ricanderss/.gemini/antigravity/scratch/darkmatter

# List models already shared with Splash.app
./darkmatter models

# Launch DarkMatter Studio UI (opens http://127.0.0.1:8090)
# Auto-connects if Splash.app is already serving on http://127.0.0.1:8000
./darkmatter

# Or launch a model directly with M4 16GB tuned flags + Studio UI
./darkmatter serve --model unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL --preset m4_16gb_chat
```

### M4 16 GB presets
- `m4_16gb_chat` *(default)*: `--language-only --max-concurrent-requests 1 --state-format bf16 --max-cache-disk 0 --max-context 48K` (+ `--kv-format nvfp4 --ple-memory 64M` for Qwen4-35B-A3B). Leaves `--expert-memory` on **Auto** so RAM prompt caching stays fast across turns, and disables disk caching to cut SSD writes by ~98%.
- `m4_16gb_fast`: Same as above + `--reasoning-effort none` for maximum speed when you don't need hidden thinking tokens.
- `m4_16gb_quiet`: Same as `m4_16gb_chat` + `--gpu-share 75` to keep your MacBook Pro cooler and quieter.

## Native Antigravity-style capabilities

| Capability | Tools | Notes |
| --- | --- | --- |
| **Internet access** | `web_search`, `fetch_url` | Live DuckDuckGo search (with Wikipedia API fallback) + clean HTML-to-text webpage reader. Blocks loopback/private IPs and never bypasses CAPTCHAs. |
| **File & workspace tools** | `list_dir`, `read_file`, `search_files`, `write_file`, `edit_file`, `delete_file` | Strictly confined to the active workspace folder. `write_file` and `edit_file` emit live unified diffs in both chat and the **Changes** tab. |
| **Terminal** | `run_command` | Runs `zsh` commands in the active workspace with timeout and captured stdout/stderr/exit code. |
| **Planning & artifacts** | `update_plan`, `save_artifact` | Live task checklist banner above the chat + markdown artifacts saved to `.darkmatter/artifacts/` and previewed in the right pane. |
| **Safety modes** | `Ask` / `Auto` / `Read` | `Ask` pauses for inline **Allow Once / Allow All This Turn / Deny** before file writes, deletes, or shell commands. |
| **Thinking preservation** | OpenAI SSE streaming | Streams `reasoning_content` / `<think>` blocks into collapsible panels and preserves them in history for Qwen3.8/Qwen4. Leaves sampling penalties off on tool turns per Splash's API docs. |

## Running the test suite

```bash
python3 -m unittest server.test_darkmatter
```
