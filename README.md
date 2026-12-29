<p align="center">
  <img src="assets/renders/darkmatter-mark-tile.png" width="108" height="108" alt="DarkMatter logo">
</p>

<h1 align="center">DarkMatter</h1>

<p align="center">
  <strong>Native macOS agentic AI workspace built on <a href="https://github.com/incoai/splash">Splash</a>.</strong><br>
  Pure black SwiftUI UI · Zero model duplication · Local web search, files, PDF generation &amp; terminal tools.
</p>

<p align="center">
  <a href="https://github.com/ricaan/DarkMatter/releases/tag/v1.0.0"><img src="https://img.shields.io/badge/release-v1.0.0-ff6b2c?style=flat-square" alt="Release v1.0.0"></a>
  <img src="https://img.shields.io/badge/platform-Apple%20Silicon%20(arm64)-0a0a0d?style=flat-square" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/macOS-15.0%2B-38bdf8?style=flat-square" alt="macOS 15+">
  <img src="https://img.shields.io/badge/license-Apache--2.0-34d399?style=flat-square" alt="Apache-2.0">
</p>

---

**DarkMatter** is a native **SwiftUI / AppKit** macOS desktop app (`DarkMatter.app`) by **[Anderss Labs](https://andersslabs.com/apps/darkmatter/)** that turns **[Splash](https://github.com/incoai/splash)**'s blazing-fast Apple Silicon inference engine into a clean, ChatGPT-inspired local agentic workspace.

> **Important:** DarkMatter does **not** redistribute Splash's compiled Metal engine or weights. It connects to your existing **`/Applications/Splash.app`** installation (or any OpenAI-compatible local endpoint) and reuses the **exact same model folders** with zero duplication.

## Highlights

- **Ultra-clean ChatGPT-inspired dark UI** — Pure obsidian black (`#050507`) with a neon-orange → electric-blue accent gradient, compact **model switcher** and **thinking effort selector** right inside the chat bubble, minimal sidebar (`New chat`, `Recents`, `Settings`), and automatic **English / Spanish** system localization.
- **Zero model duplication** — Reads directly from Splash's shared directories (`~/Library/Application Support/Splash/models` and `~/.cache/huggingface/hub`). Conversations stay cleanly separated in `~/Library/Application Support/Splash/DarkMatter/`.
- **Collapsible right panel** (hidden by default) — Live `tok/s` & `TTFT` telemetry, Prefix Cache hit rate, memory-pressure warnings, active task plan, workspace file explorer, editable code preview, unified diffs, and saved artifacts.
- **Native agentic tools (100% pure Swift)**
  - **Internet access:** `web_search` (DuckDuckGo + Wikipedia public API fallback; never bypasses CAPTCHAs) & `fetch_url` (HTML → clean text with SSRF protection & boilerplate stripping)
  - **Workspace files:** `list_dir`, `read_file`, `search_files`, `write_file`, `edit_file`, `delete_file` (strictly confined to the active workspace with live unified diffs)
  - **One-step PDF creation:** `create_pdf` renders styled Markdown/HTML PDFs locally via headless Chrome (with macOS `cupsfilter` fallback), plus inline **Open PDF** & **Finder** buttons
  - **Terminal & planning:** `run_command`, `update_plan`, `save_artifact`
- **Compact, non-cluttered thinking controls** — Explicit `reasoning_effort` control (`Off / Min / Low / Med / High / Max`, defaulting to **`Low`** so models like `Inkling-2-Mini` don't overthink simple turns), and all intermediate tool steps in a turn collapse into **one clean expandable row** with live elapsed timer.
- **Permission modes** — `Ask` (inline Allow Once / Allow All This Turn / Deny before writes, deletes & shell), `Auto`, and `Read`.
- **Technical controls up top in Settings (`⌘,`)** — Shared storage paths, disk free space, Splash endpoint, **M4 16 GB engine presets**, model launcher, and live engine logs.

## Download & Install (macOS Apple Silicon)

1. Download **`DarkMatter-1.0.0-macOS-arm64.zip`** from **[GitHub Releases](https://github.com/ricaan/DarkMatter/releases/tag/v1.0.0)** (or **[andersslabs.com/apps/darkmatter](https://andersslabs.com/apps/darkmatter/)**).
2. Unzip and drag **`DarkMatter.app`** into `/Applications/`.
3. Make sure **[Splash.app](https://github.com/incoai/splash)** is installed (DarkMatter auto-connects if Splash is running on `http://127.0.0.1:8000`, or launches Splash's engine directly from Settings / the chat model menu).

**First launch note:** This build is ad-hoc signed (not notarized with an Apple Developer ID). On first open, right-click **`DarkMatter.app` → Open**, or run:

```bash
xattr -dr com.apple.quarantine /Applications/DarkMatter.app
```

**SHA-256 (`DarkMatter-1.0.0-macOS-arm64.zip`):**
```text
79daf2c9df7044c2de66c149c7c93676540c4f7ed320431e9cf8ab6a37c33a00
```

## M4 16 GB Benchmark (`Inkling-2-Mini-GGUF:UD-Q2_K_XL`)

Measured on a base **16 GB Apple M4 MacBook Pro** (10-core GPU, macOS 27.3) using [`dev/bench_darkmatter_vs_splash.py`](dev/bench_darkmatter_vs_splash.py):

| Metric | Regular Splash defaults | DarkMatter M4 16 GB preset |
| --- | ---: | ---: |
| Warm startup to `/ready` | `15.47 s` | **`4.93 s`** (`3.1×` faster) |
| `prose` decode / TTFT | `27.04 tok/s` / `848 ms` | `23.33 tok/s` / `895 ms` |
| `json` decode / TTFT | `25.66 tok/s` / `1,895 ms` | `22.82 tok/s` / `1,495 ms` |
| `code` decode / TTFT | `29.41 tok/s` / `1,626 ms` | **`29.65 tok/s`** / `1,742 ms` |
| Multi-turn prefix cache | — | **`2,400 / 2,439` tokens reused (`5.4×` TTFT: `7,997 → 1,477 ms`)** |

**Why `--max-cache-disk 2G --max-cache-disk-writes 20G`?** On a real 16 GB Mac with desktop apps open (`memory_pressure: warning`), setting `--max-cache-disk 0` caused Splash to drop checkpoints (`checkpoint_publication_failures: 4`, ~41 s follow-up TTFT). A capped 2 GiB SSD cache with a 20 GiB/day write budget drops follow-up TTFT back to **`1.48 s`** while protecting SSD longevity.

## Requirements

- Mac with **Apple Silicon** (`arm64`, M3 or newer recommended for Splash)
- **macOS 15.0+** (macOS 26.4+ recommended for Splash.app)
- **[Splash](https://github.com/incoai/splash)** installed in `/Applications/Splash.app` (or any OpenAI-compatible server)
- Optional: Google Chrome / Chromium / Brave / Edge for styled PDF rendering via `create_pdf` (falls back to built-in `cupsfilter`)

## Build from Source

```bash
git clone https://github.com/ricaan/DarkMatter.git
cd DarkMatter/DarkMatterApp

# Run unit tests (including real PDF creation)
swift test

# Build optimized release binary
swift build -c release
```

You can also open `DarkMatterApp/Package.swift` directly in **Xcode**.

### Optional Python Companion (Web Studio)

If you want the lightweight browser-based companion (`server/darkmatter_studio.html`), run:

```bash
./darkmatter          # http://127.0.0.1:8090
./darkmatter models   # verify shared Splash model directories
python3 -m unittest server.test_darkmatter
```

## Credits & License

DarkMatter is released under the **[Apache License 2.0](LICENSE)**.

See **[CREDITS.md](CREDITS.md)** and **[NOTICE](NOTICE)** for full attribution — special thanks to:

- **[Inco AI — Splash](https://github.com/incoai/splash)** (`Apache-2.0`) for the incredible Apple Silicon local inference engine, Metal kernels, and DFlash2 speculative decoding.
- **[Bart Explains Local AI](https://github.com/Barty-Bart/local-ai-resources)** for the 16 GB Mac tuning experiments that informed DarkMatter's M4 16 GB presets.
- **[Unsloth](https://huggingface.co/unsloth)**, the **Qwen** team, and the **Inkling-2-Mini** authors for local GGUF quantizations and open weights.

Built independently by **[Anderss Labs](https://andersslabs.com)** (Richard Anderson) — Made with love from Honduras 🇭🇳.
