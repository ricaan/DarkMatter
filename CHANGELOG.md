# Changelog

All notable changes to **DarkMatter** are documented here.

## v3.1.0 — 2026-12-29

### Added
- **Image Generation (Beta · On-Demand, 0 MB Idle):**
  - Marked **Image Generation** with a clear **`BETA`** badge in the Settings sidebar rail, section header, and master toggle.
  - Lazy local **`mflux` (4-bit MLX)** runtime inside an isolated Python 3.12 environment (`~/Library/Application Support/Splash/DarkMatter/image-gen-venv`) — schema-gated so `generate_image` is only sent when you ask to draw or generate a raster image/photo, and releases Splash RAM via `POST /v1/memory/release` before spawning.
  - Pre-quantized ungated **4-bit `mflux-community/*` models** downloadable directly into `~/Library/Application Support/Splash/models/image-gen/` (`FLUX.2-klein-4B · 4.3 GB`, `Z-Image-Turbo · 5.5 GB`, `FLUX.1-schnell · 9.0 GB`) with direct 4-stream HTTPS download + live byte-rate & ETA progress.
  - Optional Cloud Image APIs (**OpenAI `gpt-image-1`**, **Google Gemini `gemini-2.5-flash-image`**, and **Custom OpenAI-compatible**) backed by **macOS Keychain**.
  - Neutral gray dot-matrix **`Creating image`** animation card with floating `%` pill, accurate linear progress bar, and live remaining-time estimate (`~Xs left` / `~Xm Ys rest.`).
- **Dynamic Thinking Levels + Magnetic Haptic Slider + Adaptive `Auto` Mode:**
  - 6 tiers (`Off` / `Min` / `Low` / `Med` / `High` / `Max`) dynamically scaling `reasoning_effort`, `thinking_token_budget`, `max_tokens`, `preserve_thinking`, and `--max-context` (`32K` / `48K` / `64K` / `96K`).
  - Custom 6-detent magnetic slider popover with Force Touch `NSHapticFeedbackManager` haptic feedback.
  - **Adaptive `Auto` mode** escalates mid-turn for PDFs, classes, SwiftUI projects, or tool errors and automatically cools down afterward.
- **First-Boot Onboarding & Official Splash Model Catalog (`FirstBootOnboardingView`, `SplashCatalog`):**
  - Frosted 2-step welcome screen summarizing DarkMatter capabilities and listing Splash's official `suggested-models.tsv` filtered for your Mac's RAM, with direct downloads and a **Show Guide** launcher in **Settings → General**.
- **In-Window Downloads Popover (`DownloadManager`):**
  - Pure SwiftUI `.regularMaterial` dropdown anchored cleanly inside the top-right corner with instant dismiss (`X`, `Esc`, or outside click), live circular toolbar progress ring, and cancel control.
- **Automatic Incomplete Model Cleanup (`cleanupIncompleteModels`):**
  - Silently removes aborted `.part` / `.incomplete` folders and empty HF cache stubs on launch, cancellation, or download failure while protecting installed Splash models, `dflash` drafts, complete weights, and active downloads.
- **Model Management Shortcuts (`Engine & Models` & `Image Generation`):**
  - Added a direct **Models Folder** shortcut button and a **`•••`** menu on every model row (Start / Set Default, Reveal in Finder, Copy ID, and Delete with confirmation via Splash's `models.py remove`).
- **Native Multimodal Vision, Async Drag-and-Drop & SwiftUI/Skills Support:**
  - Fixed the 30s ANE OCR hang with instant off-`@MainActor` drag-and-drop placeholder chips and CPU-fast Vision OCR; enabled smart Vision on default M4 16 GB preset (`--max-image-pixels 786432`) matching `--language-only` decode speed.
  - Added proactive context compaction (78% window threshold + automatic `HTTP 400` retry), compact live **step plan card**, **`create_swift_project`**, and **built-in `SKILL.md` packs** (`logo-design`, SwiftUI/Xcode, Study).

### Changed & Fixed
- **Clean, simplified `Engine & Models` list:** Excluded non-LLM folders (`image-gen/`, `mflux`, `flux-*`, `z-image`, `dflash`) and `< 100 MiB` HF cache stubs; fixed `directorySize` to deduplicate by inode (`st_dev:st_ino`) so sizes match disk usage instead of doubling.
- **Minimalist `Start` buttons:** Replaced loud gradient buttons with clean native macOS `.buttonStyle(.bordered)` controls.
- **Fixed `92%` progress spike & 5-minute image generation timeout:** Ignored `UserWarning: --vae-tiling` and HF `Fetching` lines in `parseGenerationProgress`, removed redundant `--vae-tiling` flag, and enforced fail-fast (`do_not_retry: true`) when a local image model isn't fully downloaded yet.
- Replaced `NSVisualEffectView` (`FrostedBackground`) in `DownloadsDropdownCard` with pure SwiftUI `.regularMaterial` to eliminate AppKit click-swallowing and empty `ScrollView` lag.
- UI polish: removed outline around `New chat`, added active selection outline in Recents, and added a Low Power Mode warning banner in **Performance**.

## v3.0.0 — 2026-12-29

### Added
- **Auto-select & Auto-start Default Model (`Qwen` first):** When sending a message with Splash offline or no model chosen yet, DarkMatter automatically selects your installed **Qwen4** (or **Qwen** / first ready model), launches Splash with your M4 16 GB preset, waits until ready, and streams the answer immediately — zero manual clicks or error screens. Also persists `selected_model` across restarts.
- **Classes & Nested Subfolders (`CLASES`):**
  - Dedicated folders on disk per Master's degree / class under `~/Library/Application Support/Splash/DarkMatter/classes/`.
  - Nested subfolder creation (`+ New folder`) with breadcrumb navigation (`Masters UNIR › Inteligencia Artificial › Semana 1`) and expandable sidebar tree.
  - 100% local text extraction and indexing with zero external dependencies: **PDF** (`PDFKit`), **PPTX** (`unzip` + slide XML), **DOCX / DOC / RTF / ODT** (`textutil` + zip fallback), and **TXT / MD / CSV / JSON**.
  - Drag-and-drop uploads directly into any subfolder, extracted-text preview sheet, Finder integration, and `list_class_materials` / `search_class_materials` / `read_class_material` native model tools with exact page/slide citations.
- **Compact `@ Folder` Skill Picker in the chatbox:** Pin any entire class folder or specific subfolder right from the composer bar so the local model prioritizes and cites only the materials inside that scope.
- **`Add Context` (`+`) Popover Menu:** Clean floating menu inside the chatbox with:
  - **Files** (direct PDF/PPTX/DOCX/text attachment with removable chips and local extraction)
  - **Folder** (Workspace / Class / Subfolder switcher)
  - **Mentions** (`@class`, `@subfolder`, `@file` quick insertion)
  - **Actions** (Summarize, Create PDF report, Search the web, Freefall Beta)
  - **Drive** (`Set up` sheet detecting local synced Google Drive / iCloud Drive folders)
- **Sidebar `Performance`, `Documents` & `WORKSPACE` Browser:**
  - Dedicated **Performance** dashboard (moved out of the right panel) with live KPI cards (`tok/s`, `TTFT`, `Prefix Cache`, `Memory Pressure`) and persistent run history (`performance.json`).
  - Dedicated **Documents** history view (`documents.json`) tracking generated PDFs, artifacts, and created files with search, type filters, Open, Finder, and Editor actions.
  - Dedicated **Workspace Browser** (`WorkspaceBrowserView`) so clicking a folder under **`WORKSPACES`** browses subfolders/files and shows chats inside that workspace instead of jumping straight into a blank chat.
- **Automatic Splash Backend Updates (`SplashUpdater`):**
  - Reads installed `/Applications/Splash.app` version, checks `incoai/splash` GitHub Releases on launch (silent background check), alerts via a subtle top banner and Settings gear badge, verifies `SHA-256` against `SHA256SUMS`, mounts/installs `.dmg` with automatic rollback on error, and offers **Auto-check** + **Auto-install** toggles in **Settings → Engine & Models**.
- **Splash Screen Model Capabilities Row:** Minimalist icon bar under the welcome heading dynamically reflecting the active model (`Reasoning`, `Vision`, `Web`, `Files & PDF`, `Shell`, context length).

### Changed
- **Rich Native Markdown Renderer (`MarkdownBlockView` + `MarkdownTableView`):** Headings (`#`–`######`) no longer show raw hashes; horizontal rules (`---`), nested bullet & numbered lists, accent-bar blockquotes (`>`), bordered Markdown tables, and inline code/links render crisply like modern desktop AI apps.
- Removed the redundant `⌄ DarkMatter` dropdown from the top bar on the empty welcome screen.

## v2.0.0 — 2026-12-29
- Frosted behind-window sidebar (`NSVisualEffectView`), seamless `.hiddenTitleBar`, continuous hairline divider, Apple SF Pro typography, automatic Light / Dark Mode (`System / Light / Dark`), two-column Settings workspace, floating frosted context card, Settings gear footer button, **Freefall (Beta Integration)** with lazy permissions and double-`Esc` kill switch, and guaranteed process-tree cleanup on quit.

## v1.0.0 — 2026-12-29
- Initial public native SwiftUI/AppKit macOS release (`DarkMatter.app`) built on Splash with zero model duplication, live web search, sandboxed file tools, one-step `create_pdf`, compact reasoning effort picker, EN/ES localization, and tuned M4 16 GB presets.
