# Credits & Attributions

DarkMatter is an independent native macOS workspace built around existing open-source local AI infrastructure. Full credit goes to the projects and researchers below:

## Core Inference Engine
- **[Splash (`incoai/splash`)](https://github.com/incoai/splash)** — Apache License 2.0  
  Created by Inco AI. Provides the Apple Silicon Metal kernels, continuous batching, DFlash2 speculative decoding, prefix caching, and OpenAI-/Anthropic-compatible API server. The packaged `DarkMatter.app` includes an unmodified copy of Splash with its license and notices, and shares its model directories with `Splash.app` if you have it.

## Connections
- **[MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk)** and its dependencies (SwiftNIO, Swift Crypto, Yams and others) — their licenses are in `Contents/Resources/ThirdPartyLicenses.txt` of the packaged app.

## Tuning Research & Benchmarks
- **[Bart Explains Local AI](https://github.com/Barty-Bart/local-ai-resources/tree/main/youtube/2026-12-20-qwen-4-16gb-mac-mini)**  
  His 16 GB Mac Mini Qwen 4 benchmarks informed DarkMatter's starting M4 16 GB presets (`--language-only`, `--max-concurrent-requests 1`, `--state-format bf16`, `--kv-format nvfp4`, `--ple-memory 64M`).

## Compatible Models & Quantizations
- **[Unsloth](https://huggingface.co/unsloth)** — Dynamic GGUF quantizations (`UD-Q2_K_XL`, `UD-IQ4_XS`, etc.).
- **[Qwen](https://huggingface.co/Qwen)** — Qwen model families.
- **Inkling-2-Mini** — Compatible local reasoning model tested in DarkMatter's M4 16 GB benchmarks.

## Web Search & Document Rendering
- **DuckDuckGo HTML** & **Wikipedia MediaWiki public API** — Used client-side for live `web_search` queries (no CAPTCHA bypassing).
- **Google Chrome / Chromium / Brave / Edge headless** (optional, user-installed) & macOS `cupsfilter` — Used locally by `create_pdf`.
- **markdown-it** & **highlight.js** (optional Python studio UI) — Referenced when using the companion browser UI.

## DarkMatter Design, Branding & Code
- **Anderss Labs / Richard Anderson** — Native SwiftUI/AppKit macOS client (`DarkMatterApp/`), *Gravitational D* logo & `.icns`, native Swift tool engine, EN/ES localization, documentation, and website section at [andersslabs.com/apps/darkmatter](https://andersslabs.com/apps/darkmatter/).
