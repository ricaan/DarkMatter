# Changelog

All notable changes to **DarkMatter** are documented here.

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
