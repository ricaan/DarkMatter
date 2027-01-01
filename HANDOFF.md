# DarkMatter Handoff (2026-12-31)

- **Build & Tests:** `swift build -c release` green; `swift test` passed 25/25.
- **UI & Light Mode (`ContentView.swift`):** Adaptive `DMTheme` and AppKit surfaces in `Engine & Models` / `Gemini and hybrid mode`, plus softer borders on starter help cards.
- **Agent & Handoff (`AgentStore.swift`, `Models.swift`):** Dynamic step grace and stall recovery edits included in working tree.
- **Packaging:** Synced binary into `build/DarkMatter.app` and `/Applications/DarkMatter.app` after `xattr -cr` and ad-hoc signing.
- **Remaining hygiene:** Move `Sources/DarkMatter/ContentView.swift.bak` out of the target if still present; clear `defaults delete com.darkmatter.studio dm.handoffThreshold` after GBA benchmark runs.

## Rama `fix/contexto-e-hibrido` (2026-12-31)

- Hecho: límite real de contexto, etiqueta de contexto, prompt original en híbrido, anuncio y resultados. `swift test` 37/37.
- Sin probar en la app con un modelo real ni con Gemini.
- Hecho: tabla de resultados con estados, opciones para seguir, caja de prompt y Claude como proveedor. `swift test` 46/46. Falta probar con una API key real de Claude.
- Hecho: tests aislados del historial real, árbol de archivos y lista de chats más rápidos, streaming limitado a ~15 redibujados/s, Freefall eliminado. `swift test` 49/49 (1 omitido). El streaming no se ha probado con un modelo real.
- Hecho: animaciones al pasar el cursor (`HoverMotion.swift`), apagadas con Reducir movimiento.
- Hecho: las animaciones que corren mientras trabaja un modelo usan Core Animation (`SystemAnimations.swift`). No usar `TimelineView` para animar varias veces por segundo: ocupaba un núcleo entero (112% de CPU medido en debug; ahora 0.3%).
- Hecho: descargas de imagen en paralelo con reanudación, menú de descargas, y app standalone con `./package-app.sh`. `swift test` 53 (1 omitido). El motor incluido se probó con Inkling (Splash.app bloqueada) y Qwen4.
- Hecho: el progreso de los modelos de lenguaje sale de `models.py prepare --json-progress` (`SplashDownloadProgress`). `swift test` 55 (1 omitido).
- Hecho: los modelos de lenguaje continúan a mitad de archivo. `ModelDownloadScript.splash` sustituye `hub._fetch` y `hub._require_room` de Splash; si una versión futura los cambia, descarga como antes, sin continuar. Parciales en `Splash/DarkMatter/partial-downloads`.
- Hecho: idioma en Ajustes, autocontinuar (`AutoContinue.swift`, apagado por defecto) y primer arranque nuevo. Autocontinuar probado con Qwen4 (corte provocado a mitad de la tarea: la termina; no sigue si acabó o espera un dato).
- Hecho: pausa (`TaskPause.swift`). La ficha `paused` va en el JSON del chat; `runAgentLoop(resuming:)` ejecuta primero las herramientas que quedaron esperando. `PauseTests` usa un motor simulado. Probada con Qwen4 cerrando el proceso y siguiendo desde otro. No aplica a nube directa ni a crear imágenes. Si se cierra la app antes de que diga "En pausa", la pausa no se guarda.
- Hecho: deshacer cambios (`FileCheckpoint.swift`, copia en `checkpoints/<chat>.json`, solo la última tarea), instrucciones del proyecto en todos los chats (`ProjectContext.instructions`), caché persistente de Splash (`EngineManager.promptCacheDir`).
- Imágenes: FLUX.2-klein-4B descargado y probado con Qwen4 (pico de mflux: 6.2 GB). El modelo de chat no debe elegir el tamaño: 1024 px tarda casi 2 minutos. `/v1/memory/release` baja el motor de 9.8 GB a 0.4 GB y vuelve en unos 3 s.
- Faltan frente a Claude Code / Antigravity, por prioridad: MCP, procesos en segundo plano, avisos de macOS, modo plan, permisos por comando, cola de mensajes, buscar en chats, git, subagentes, navegador, dictado.
- Pendiente (pedir permiso): textos solo en inglés en `EngineManager.swift` y `SplashUpdater.swift`.
- Pendiente: recuperación de bloqueos y escalamiento a Gemini, acciones perdidas de Workspace, "Preparing tool calls" duplicado.
