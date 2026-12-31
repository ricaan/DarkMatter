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
- Pendiente: recuperación de bloqueos y escalamiento a Gemini, acciones perdidas de Workspace, "Preparing tool calls" duplicado.
