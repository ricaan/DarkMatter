# Changelog

All notable changes to **DarkMatter** are documented here.

## v2.0.0 — 2026-12-29

### Added
- **Freefall (Beta Integration)** — Native Swift computer-use companion inspired by [`walidboulanouar/freefall`](https://github.com/walidboulanouar/freefall) (MIT License):
  - **Dry Run**, **Guide**, and **Drive** modes with a click-through pulsing highlight overlay.
  - Runs directly against your local **Splash** model (`/v1/chat/completions`) — **Vision + AX** for multimodal models, or **AX Text Mode** for text-only local models (no cloud API keys required).
  - **Strict lazy permissions** — zero macOS permission prompts on startup; Accessibility, Screen Recording, and Microphone/Speech are only requested when you explicitly press Allow or the mic button inside Freefall.
  - **Double-`Esc` kill switch** (installed only while running) and automatic `<think>...</think>` stripping before JSON action parsing.
  - Accessible from the sidebar footer's floating context card (`Freefall` · `Beta Integration`) and **Settings → Freefall**.
- **Automatic Light / Dark Mode** — Follows macOS system appearance live by default, with a `System / Light / Dark` override in **Settings → General & Permissions**.
- **Real frosted behind-window sidebar** — Translucent `NSVisualEffectView` (`.sidebar`, `.behindWindow`) paired with seamless `.hiddenTitleBar` edge-to-edge layout and a continuous hairline divider.
- **Two-column Settings workspace** — Clean ChatGPT macOS-inspired Settings with frosted category rail (`← Back to app`, live search, `Engine & Models`, `Shared Storage`, `General & Permissions`, `Freefall`, `Engine Logs`) and hairline-separated rows. All technical controls remain at the top.
- **Floating frosted context card** — Clicking `DarkMatter` in the sidebar footer opens a rounded glass popover with quick actions and shortcuts (`Live Performance`, `Freefall · Beta Integration`, `Open workspace ⌘O`, `Toggle panel ⇧⌘I`, `Settings ⌘,`, `Refresh models`, `New chat ⌘N`).

### Changed
- Restored crisp native **Apple SF Pro** UI typography across the entire app (monospace reserved for code, diffs, paths, and telemetry).
- Replaced the bottom-right sidebar Freefall button with a quick **Settings** gear button (`⌘,`), keeping Freefall organized under the context card as a Beta Integration.
- Removed duplicate macOS menu chevrons on borderless dropdowns.

### Fixed
- **Guaranteed process-tree cleanup on quit** — DarkMatter now tracks and terminates any Splash server and Metal worker subprocess tree it launched (plus active tool subprocesses and Freefall listeners/audio/overlays) via `SIGTERM`/`SIGINT`, `applicationWillTerminate`, and stale `engine.pid` cleanup so port `8000` is always freed for `Splash.app`.
- Fixed the vertical hairline gap between the sidebar and chat pane near the top window edge.

## v1.0.0 — 2026-12-29
- Initial public native SwiftUI/AppKit macOS release (`DarkMatter.app`) built on Splash with zero model duplication, live web search, sandboxed file tools, one-step `create_pdf`, compact reasoning effort picker, EN/ES localization, and tuned M4 16 GB presets.
