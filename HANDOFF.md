# HANDOFF.md

- **Objetivo:** Implementar control de thinking/contexto, Proyectos con `.md` compartidos y relevo automático al 75%.
- **Hecho:** Ubicados los campos reales en `AgentStore.swift` (`thinking_token_budget`, `max_tokens`, `include_usage: true`) y `ToolEngine.swift` (`truncate`), y confirmada la suite `DarkMatterTests`.
- **Siguiente paso:** Ver contenido de `/Applications/Splash.app/Contents/Resources/splash` para leer `serve --help` y aplicar Fase 1.
- **Decisiones:** Usar solo parámetros confirmados en el código y en `splash serve --help`.
- **Archivos tocados:** `AGENTS.md`, `PLAN.md`, `PROGRESS.md`, `HANDOFF.md`.
- **Errores:** `permission denied` al ejecutar `/Applications/Splash.app/Contents/Resources/splash` directamente.
- **Tests:** Pendientes.
