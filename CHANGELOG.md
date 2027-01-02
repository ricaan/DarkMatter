# Changelog

## [Unreleased]

## [3.7.0] - 2027-01-01

A new optional look, tasks that go on with the window closed, and a first look at remote control from an iPhone, which is coming soon. Not tried yet: cloud modes with real keys in this version, VoiceOver, and a real Mac with 32 GB or more.

### Added
- Settings → General → Relief design: buttons, cards and the logo in soft relief, in light and dark. It is off by default.
- Settings → General → Keep DarkMatter open when the window closes: tasks go on and an icon in the menu bar shows their state. It is off by default.
- Settings → Remote Control, marked Coming soon: what the app for iPhone will do. It cannot be turned on in this version, and it makes no connection.

### Changed
- The Mac stays awake while the agent works. It can sleep again when the task ends, or after 10 minutes waiting for your permission.
- Messages waiting for the agent are saved. If DarkMatter closes first, they go back to the message box and nothing is sent by itself.

## [3.6.1] - 2027-01-01

Write to the agent while it works, read without the chat moving, and a new accent color. Not tried yet: the new messages with a real model and in hybrid mode, cloud modes with real keys, VoiceOver, and a real Mac with 32 GB or more.

### Added
- Settings → General → Orange accent: uses the orange of the icon in the whole app. It changes at once and keeps the draft.
- Messages can be sent while the agent works. It reads them when the running step ends, before the next one, and adds them to the task. Until then they can be taken back. Cloud answers and pictures have no steps, so the message goes as soon as they end.
- While you read further up, a button with three moving dots shows that the model is writing below. It changes when the agent needs your permission or has finished, and one click goes to the latest message.

### Changed
- The accent is light blue instead of violet blue, in buttons, icons, links and the light behind the message box. Text on it is dark.

### Fixed
- The chat no longer jumps to the bottom with every new word while you read further up.
- A message sent with Return while the agent worked was lost.
- The DarkMatter menu showed Settings… twice.
- In hybrid mode, an answer from the cloud could stop the task of another open chat.

## [3.6.0] - 2027-01-01

Answers start sooner, photos can be edited on your Mac, and the cloud asks for your permission first. Not tried yet: cloud modes with real keys in this version, VoiceOver, and a real Mac with 32 GB or more.

### Added
- Before the first message to Gemini or Claude, and before the first image request to a cloud service, DarkMatter says what leaves the Mac and asks. Cancel gives the message back. The permission can be withdrawn in Settings.
- Every created image has Report a Problem, and sexual image requests are not created.
- Settings: free the model's memory after 2, 10 or 30 minutes without messages, or now. Link to the privacy policy.
- On Macs with less than 24 GB, a line explains Save memory the first time Qwen4 loads.
- When the Mac runs low on memory, DarkMatter offers to free the model with any model, not only Qwen4.
- Switching between Chat and Work is animated. With Reduce motion it only fades.
- Installing mflux first says what is downloaded.

### Fixed
- Qwen4 read its instructions and tools again in every new chat and each time the app opened, because the request was written in a different order each time. Now it reuses them: with the model closed, "Hello" went from 15 to 7 seconds on an M4 with 16 GB in Low Power Mode, after the first use.
- macOS could keep copies of searches and messages in the system cache, even after a chat was deleted. DarkMatter erases that cache and its cookies when it opens, and keeps no new copies there.
- A message that only asks for a picture goes straight to the image model, without opening the chat model first.
- A created picture is shown in the answer, also after opening the chat again. Before, it was inside the folded list of tools, and a connection error could appear in its place.
- Vertical phone photos are no longer read lying on their side.
- If the engine closes by itself, DarkMatter opens it again and repeats the step. It no longer waits 90 seconds for an engine that is not running.
- The choices at the end of an answer are a card you can use also when the model forgets to mark them as choices.
- Unfinished projects appear only in Work, not in Chat.
- Stopping the engine, installing a skill from a ZIP and checking an engine update no longer freeze the window.

### Changed
- New icon: an eclipse, light in light mode and dark in dark mode. On macOS 26 and later the system picks the version, also while the app is closed.
- The Gemini key moves from the app's preferences to the Keychain, and is no longer part of the web address of each request.
- During a task chats are saved in the background. Without an engine DarkMatter checks for one every 10 seconds, or 30 in the background, instead of every 3.5.
- Checking the engine no longer redraws the window when nothing changed, and the clock of each answer stops when the answer ends. Both save battery.
- With a local model, loading starts with the third letter you write, also in Low Power Mode. It waits if the message may ask for a picture, or if the Mac is hot.
- An installed model opens without contacting Hugging Face.
- Photos can be edited: attach one and write what to change. It is done on this Mac with FLUX.2 klein, and the original is kept.
- Permission questions say what will happen in plain words and show everything that will be used, in the style of the other cards.
- Labels in Settings are neutral instead of orange.
- The light is now behind the whole message box and follows the model: faint at rest, breathing while it thinks and even while it answers.
- In Low Power Mode or when the Mac is hot, that light only changes its strength and the engine is checked half as often. When it is hot the agent does not go on by itself, and says so if work is left.
- The automatic engine update check waits on metered networks, in Low Data Mode, in Low Power Mode and when the Mac is hot.
- Scheduled tasks wait for their time instead of checking every 30 seconds, and pictures in a chat are not read again each time the row is drawn.
- Copies built without the engine keep its updates in DarkMatter's own folder and no longer replace Splash.app.

## [3.5.1] - 2026-12-31

Clearer tables, projects you can remove and a softer message box. The engine options for larger Macs were not tried on a real Mac with 32 GB or more.

### Added
- Projects can be removed from the sidebar with a secondary click or from the Chat menu. Their folder and files stay on the Mac, their chats go to Chats or to the Trash, and it can be undone.
- A soft light moves slowly under the message box while you write, and shows through it. It stays still with Reduce motion.

### Fixed
- Columns of tables in answers line up, and long text wraps instead of being cut off.
- The outline of the message box is a neutral gray instead of blue, and the row under it is centered.

### Changed
- On Macs with 32 GB or more the engine keeps more of each chat on the SSD (8 or 16 GB instead of 2), reads images in more detail and decides itself how much memory the Qwen4 table uses. Save memory also leaves more in RAM there. Checked with the engine's own option parser, not yet on a Mac that size.

## [3.5.0] - 2026-12-31

A new chat starts as Chat or Work, unfinished projects are one click away, and DarkMatter uses the memory of larger Macs. The larger limits were checked with simulated Macs and models, not yet on a Mac with 32 GB or more.

### Added
- A new chat can be Chat or Work. Chat has everyday suggestions and belongs to no project. Work shows the project, checks, skills and connections under the message, and creates a project for the task with the first message unless you choose one. ⌥⌘N starts a Work chat.
- A new chat offers up to three unfinished projects: a paused task or a plan with steps left. One click opens the chat where it stopped.
- On Macs with 32 GB or more, DarkMatter asks for up to 256K of context when the model leaves room, with longer answers, attachments and notes between chats, and twice the steps.

### Changed
- Suggestions start the message and you finish it, instead of sending it at once.
- Sidebar: Projects and Chats always have their own section, and the title stays in sight while scrolling. Chats are indented under their project, and an empty section offers to add a project or a chat.

### Fixed
- A new chat without a project no longer stays in the folder of the last project.
- A long chat without a project no longer leaves notes files in the home folder.
- Large models get up to 15 minutes to load, and a long prompt being read is no longer reported as a stuck model.
- The largest installed Qwen variant that fits the Mac is chosen by default, not the first one.
- Answers in hybrid mode name the model that did the work, instead of always saying Qwen.
- The message bar no longer gets cut off in narrow windows.

## [3.4.0] - 2026-12-31

Study tools for students, and an agent that checks its own work, remembers and learns skills. The new features were tested with a simulated engine, not yet with a real model.

### Added
- Skills in the open Agent Skills format: from DarkMatter, `~/.agents/skills`, `~/.claude/skills`, `~/.gemini/config/skills` and the open project (only after you trust it). The model sees names and descriptions, and reads the instructions and files when needed. Write `/name` in the chat to start one. Install a folder, `.zip` or `.skill`, create, turn off or delete them in Settings.
- When macOS runs low on memory with Qwen4, DarkMatter offers Save memory. A running task pauses and goes on by itself.
- Auto-continue is also in the model menu. It stays off by default.
- Study tools in each class: cards with spaced review, practice exams, a tutor that asks instead of answering, a study plan for the exam date and essay feedback with a rubric. The app rejects a card when its quote is not on the page it names (`Study.swift`, `StudyView.swift`).
- Checks: commands you choose per project run when the agent changes files and says it is done. If one fails, the agent sees the error and fixes it, up to 3 rounds.
- Memory: short facts about you and each project, kept on this Mac, and search in earlier chats. Edit them or turn it off in Settings.
- The agent can propose a skill after solving something. You read the whole text and decide, in every permission mode.
- Helpers: the agent can hand a read-only investigation to a separate context and get back only the report.
- Scheduled tasks: daily, Monday to Friday or weekly, while DarkMatter is open. They only read, unless you let them ask for permission.
- Full File, View and Chat menus with shortcuts, chat text size, a sidebar that hides, and Settings in its own window (⌘,).
- The first-run screen and Settings ask whether you want Classes. Turning them off hides them and keeps the documents.

### Changed
- What the agent did is a table with a status per row, instead of loose sentences. Linked chats show as one answer.
- After a review against Apple's Human Interface Guidelines: more contrast in text, class colors and buttons, no text under 10 pt, clearer labels and permission buttons, a shorter first-run screen, and support for Increase Contrast and Reduce Transparency.
- Chats, classes and documents go to the Trash and can be undone, instead of being deleted at once.
- The window can be as small as 640 × 520.
- Projects always has its section in the sidebar. Chats in subfolders go under their project, and folders with chats are listed even if they were not added.

### Fixed
- Read mode also blocks a tool that the model calls without having been given it.
- Handoffs no longer repeat the investigation: the model writes what it found and the next edit for the following chat. Only changed project files count as progress, and `HANDOFF.md` keeps a single automatic note (older ones move to `HANDOFF-history.md`).
- Coming back from Settings opens the chat at the latest message.
- Window buttons have the standard size in the packaged app.

## [3.3.0] - 2026-12-31

The biggest DarkMatter update so far: MCP connections, pause and undo for the agent, lower memory use with Qwen4, a new interface and an app that includes its engine.

Connections and cloud planning are new: they were tested with Qwen4 and test services, not yet with a real GitHub token or a real Claude key.

### Added
- Connections (MCP): the agent can use GitHub (with an access token), web services and programs on this Mac from Settings → Connections. Changes are always asked for unless that action was allowed for good; Read mode blocks them. Keys are kept in the Keychain. In hybrid mode the cloud planner chooses the tools from their names and descriptions, and this Mac runs them; keys and results are not sent. Local programs write only in the project and in their own folder by default, and cannot read the chats (`MCPServers.swift`).
- Save memory (off by default, Qwen4 only): Settings → Engine & Models limits the experts kept in RAM to 2 GB and reads the rest from the SSD. Measured on an M4 16 GB with the app's own settings: 10.1 GB to 7.6 GB, at 18-23 instead of 22-37 tokens/s.
- Undo: after a task, a card lists the files the agent wrote, edited or deleted and puts them back, or redoes them. It leaves alone files changed since, and does not cover terminal commands (`FileCheckpoint.swift`).
- Every chat now follows the project's `AGENTS.md` and `CLAUDE.md`; before, only handoffs read them.
- The engine keeps processed prompts on disk across restarts, encrypted and capped at 2 GB, with a button in Settings to delete them. First answer after a restart with a 3,200-token chat: 10.1 s before, 0.8 s now (Qwen4, M4 16 GB).
- Pause: a button next to Stop that waits for the current step, saves the plan and the progress in the chat file, and lets the task continue later, even after closing the app. A second click while the model writes pauses at once (`TaskPause.swift`).
- Language choice in Settings and on the first-run screen (macOS, Spanish or English), applied to the whole app at once.
- Auto-continue (off by default): when the model stops with the task half done it goes on by itself, up to 5 times per message, and stops without new progress or when it needs an answer (`AutoContinue.swift`).
- Language model downloads continue inside a file after an interruption: DarkMatter fetches the large files in segments and Splash prepares the model (`ModelDownloadScript.splash`). Unfinished files are kept for 7 days.
- Hover animations for buttons, sidebar rows and starter cards (off with Reduce Motion). The + turns into an × and unfolds its menu, and the local/hybrid switch slides.
- Claude (Opus 5.6, Sonnet 5.6, Haiku 5.5) as a direct chat mode and as the hybrid planner. Its API key is stored in the macOS Keychain.
- Result tables with colored statuses, selectable options to continue, and a reusable text box with copy and expand.
- Chat search by title in the sidebar.

### Changed
- Flat sidebar: navigation on top, then classes, and chats grouped by project in sections that remember whether they are open (`ChatSidebar.swift`).
- Dark mode uses neutral graphite grays instead of blue-black; your messages are gray there too.
- The local/hybrid switch includes the model: the ones on this Mac, or Claude or Gemini as the planner.
- A paused task shows its plan as a list with the state of each step.
- `package-app.sh` builds `build/DarkMatter.app` with the Splash engine included, so it runs without Splash.app.
- The first-run screen shows the current features, with entrance animations that run once and hover movements.
- The image generation animation and the working indicator are played by the system instead of redrawn by the app. The first one kept a CPU core busy (112% in a debug build) and now uses 0.3%. Both stop with Reduce Motion.
- File tree refresh is about 9x faster (82 ms to 9 ms with 1,500 files); saving a chat no longer re-reads every other chat.
- Streaming redraws at most ~15 times per second instead of once per token.

### Removed
- Freefall integration and its Accessibility, ScreenCaptureKit, AVFoundation and Speech framework links.

### Fixed
- Image models download over 8 parallel connections, resume after an interruption, verify SHA-256 and no longer stop after 60 minutes (`ModelDownloadScript.swift`).
- Texts that stayed in English or Spanish whatever the language: cloud settings, welcome cards, updates, tool activity, handoffs, image generation and Gemini errors.
- In hybrid mode the chat no longer looks finished, without Stop or Pause, while the local agent works after the cloud hands over.
- Image requests in hybrid mode go to the local agent instead of a cloud model that only answers with text, and more ways of asking for an image are understood.
- Images only start once the engine confirms the chat model left memory.
- The thinking button no longer collapses when "Pause now" appears.
- A message sent after Stop no longer leaves tool calls without an answer in the history, and reopened chats show when each answer started.
- Image model downloads also keep what was written inside each 16 MB segment.
- Language model downloads show the progress Splash reports: files already on disk count, the speed is the real one, and a failure shows Splash's own explanation (`SplashCatalog.swift`).
- Stopping a chat or cancelling one download no longer kills the other downloads; failed downloads keep their files and offer Retry.
- The Downloads dropdown opens and closes at once and always sits below its button.
- Tests store their data in a temporary folder instead of the user's real history.
- Every request now fits the engine's real context window: recent results, tool arguments and old steps are trimmed when compaction is not enough (`ContextBudget.swift`).
- The context label shows the running engine's window instead of the reasoning level's target (96K vs 64K).
- Hybrid mode keeps the user's full prompt; Gemini's plan is passed to the local agent as guidance only.
- Text from each step is kept, so the opening announcement stays visible, and the agent is asked for results if it ends without any.

## [3.2.2] - 2026-12-31
### Fixed
- Adapted `Engine & Models` and `Gemini and hybrid mode` surfaces in `ContentView.swift` for Light Mode using `DMTheme` and AppKit system colors (`textBackgroundColor`, `controlBackgroundColor`).
- Softened borders and subtitles on the welcome help cards (`Explore files`, `Search the web`, `Create a file`, `Plan a project`).
- Synced the release binary into `build/DarkMatter.app` and `/Applications/DarkMatter.app`, cleared extended attributes (`xattr -cr`), and re-signed ad-hoc.

### Changed
- Included dynamic step grace and stall recovery updates in `AgentStore.swift` and `Models.swift`.
- Moved backup files (`*.bak`) out of `DarkMatterApp` and `Sources/DarkMatter`.

### Verified
- `swift build -c release` passing cleanly without `ContentView.swift.bak` warnings.
- `swift test` passing 25/25 tests.

## [3.2.1] - 2026-12-30
### Changed
- **Engine & Models settings**: Reordered sections (Splash engine, Gemini and hybrid mode, Installed models), removed duplicate Endpoint heading, and renamed `M4 16GB Engine Launcher` to `Engine profile`.
- **Hybrid & Localization**: Displayed `Híbrido` as `Hybrid` in the Chat mode selector without altering the stored raw value.
- **Controls & Layout**: Standardized `Picker` and API key field widths to `260 pt` and added `.lineLimit(1)` / `.fixedSize()` to `Save` and `Remove` buttons to prevent vertical clipping.
- **Orchestrator & UI**: Included updates in `AgentStore.swift`, `GeminiCloudClient.swift`, `HybridOrchestrator.swift`, `Theme.swift`, `ThinkingLevelPopover.swift`, and `Resources/`.

## [v3.2.0] - 2026-12-30

### Añadido y mejorado
* **Integración standalone de Splash:** DarkMatter prioriza el motor Splash incluido en sus propios recursos (`EngineManager`, `SplashCatalog`, `SplashUpdater`), manteniendo fallback a instalación externa.
* **Modo Híbrido (Gemini + Agente Local):**
  * Nuevo cliente `GeminiCloudClient` con modelo `gemini-3.5-flash-lite` y menú desplegable en Settings.
  * Delegación automática al agente local cuando la tarea requiere acceso a disco o Terminal.
  * Apagado automático del motor local (`EngineManager.stopEngine()`) cuando Gemini retoma el turno o se cambia de modo.
  * Banner de estado en Settings indicando si hay una clave API de Gemini guardada.
* **Generación en segundo plano:** Nuevo `ChatGenerationCoordinator` para mantener ejecuciones activas al cambiar de conversación sin cancelar otros chats.
* **Interfaz y usabilidad:**
  * Burbujas de usuario a la derecha y respuestas del asistente sin burbuja, con atribución del modelo al pie.
  * Botón para copiar mensajes y marcas de tiempo en cada mensaje.
  * Selector temporal de carpetas por conversación.
  * Corrección en `RECENTS` (`loadConversation` / `saveConversationSnapshot`) para que los chats solo suban al inicio al enviar mensajes nuevos.
* **Herramientas y estabilidad:**
  * Corrección del bloqueo de `run_command` causado por pipes.
  * Sandbox de herramientas de terminal y mejoras en el filtrado de redirecciones URL.
  * Almacenamiento de clave API en `UserDefaults` para evitar prompts de Keychain en builds locales.
* **Distribución:**
  * Nuevo script reproducible `build-release.sh` (Swift Release + empaquetado + ZIP + SHA-256).
  * Tamaño aproximado de `DarkMatter.app`: **414 MB** (sin Developer ID ni notarización).
  * SHA-256 (`DarkMatter-v3.2.0-macos-arm64.zip`): `3faa44174a423d4638629a0e24c573aa5ac7721b2fd76ba8c110f0bd9174884a`.
