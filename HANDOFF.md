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
- Hecho: MCP etapa 1 (`MCPServers.swift`, `ConnectionsSettingsView.swift`), con el SDK oficial 1.x. El modelo solo ve dos herramientas fijas (`find_connected_tool`, `use_connected_tool`) para no gastar contexto ni romper la caché. Si un servicio cambia una herramienta, se pierde su "permitir siempre". En híbrido, la nube recibe el catálogo (`cloudCatalog`: nombres, descripciones y argumentos) y elige; el agente local recibe los esquemas exactos (`localGuide`) y ejecuta con sus permisos. Si la nube falla al planear, el agente local sigue solo. Probado con una nube simulada, no con una key real. Sin probar con GitHub real (hace falta un token). Faltan: etapa 2 (entrar con el navegador, Notion) y etapa 3 (pegar configuraciones).
- Hecho: «Ahorrar memoria» (`EngineManager.saveMemoryKey`, `--expert-memory 2G`, solo Qwen4). Splash ya predice los expertos siguientes; la app solo fija el límite. Medido: 4G casi no ahorra, 1G baja a 10-15 tokens/s y `--expert-file-cache on` no mejora.
- Faltan frente a Claude Code / Antigravity, por prioridad: procesos en segundo plano, avisos de macOS, modo plan, permisos por comando, cola de mensajes, buscar en chats, git, subagentes, navegador, dictado.
- Pendiente (pedir permiso): textos solo en inglés en `EngineManager.swift` y `SplashUpdater.swift`.
- Pendiente: recuperación de bloqueos y escalamiento a Gemini, acciones perdidas de Workspace, "Preparing tool calls" duplicado.
- Hecho: rediseño aprobado por el usuario. Barra lateral en `ChatSidebar.swift` (los chats se agrupan por la carpeta del proyecto), colores en `Theme.swift` (`composer`, `selection`, `rowHover` son nuevos) y modelo dentro de `LocalOrchestratorSwitch`. `swift test` 96 (2 omitidos). Capturas con `DM_RENDER_DIR`.
- Versiones (última, 3.5.1): `./package-app.sh <carpeta>` crea la app, el ZIP y su SHA-256 sin tocar `build/`. Firma ad-hoc, sin notarizar. La web está en `Webpage/` (EN a mano, ES con `node i18n/build-es.mjs --touch`, se publica con Wrangler). Si se vuelve a empaquetar, cambian el SHA-256 y el tamaño de la página.
- Hecho (3.4.0): lista de trabajo (`WorkLog.swift`, `UIMessage.notes` y `.plan`), relevo con notas del modelo (`HandoffController.notesQuestion`, `ProjectContext.replaceAutoNote`), skills (`SkillManager.swift`, `SkillsSettingsView.swift`), aviso de memoria (`MemoryWatch.swift`), clases opcionales (`ClassesFeature.swift`), proyectos siempre visibles. 112 pruebas (2 omitidas). Falta probar el relevo nuevo y las skills con un modelo real.
- Botones de ventana: SwiftPM marca el ejecutable con el SDK 15 y macOS lo trata como app antigua. `package-app.sh` lo marca con el SDK real (`vtool`). Con `swift run` siguen pequeños.
- No abrir una copia de la app para probar creyendo que `HOME` la aísla: las preferencias siguen siendo las reales.
- Auditoría HIG en `docs/Auditoria-HIG-DarkMatter.pdf`. Los 9 hallazgos están aplicados (3.4.0).
- Hecho (3.4.0): herramientas de estudio (`Study.swift`, `StudyView.swift`, datos en `<clase>/study.json`), memoria, comprobaciones y tareas programadas (`AgentExtras.swift`), ayudantes, propuestas de skill y modo tutor (`AgentStore.runAppTool`), papelera con deshacer (`Deletions.swift`). `ToolEngine.isAllowed` decide qué permite cada modo, también si el modelo inventa una herramienta. Las tareas programadas usan `ownMode` y nunca Auto. Falta probarlo con un modelo real.
- Hecho (3.5.0): barra lateral con Proyectos y Chats fijos (`ChatSidebar.swift`) y `AgentStore.newGeneralChat()` para chats sin proyecto.
- Hecho (3.5.0): chat nuevo con selector Chat / Trabajo (`NewChatView.swift`). `AgentStore.startNew()` abre el chat y `placeNewChat` crea el proyecto con el primer mensaje.
- Hecho (3.5.0): sugerencias para seguir proyectos sin terminar (`UnfinishedWork.swift`), leídas del último plan guardado en cada chat.
- Hecho (3.5.0): límites según la Mac y el modelo (`MacPower.swift`); bajo 32 GB no cambian. Hecho (3.5.1): tablas del chat (`ChatTableView`), quitar proyectos (`AgentStore.removeProject`), luz bajo el cuadro de mensaje (`Underglow`) y opciones del motor según la memoria (`MacPower.engineRoom`, usado en `EngineManager.buildServeArgs`).
