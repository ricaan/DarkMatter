# BUGS.md

## Bugs confirmados y corregidos (2026-12-30)

- [x] **Bug 1 — Límite de relevos (`HandoffController.swift`):** `maxHandoffs` era `5`. Actualizado a `20` configurable, agregado `resetForNewTask()` y `hasVerifiableProgress(changedPathsCount:completedPlanSteps:)`.
- [x] **Bug 2 — Límite de pasos (`AgentStore.swift`):** Estaba en `28` / aviso `24`. Unificado con constantes `maxAgentSteps = 42` y `stepLimitWarning = 36`.
- [x] **Bug 3 — Híbrido en relevo (`AgentStore.swift`):** El relevo llamaba a `sendPrompt(resumePrompt)`, volviendo a Gemini en modo Híbrido. Ahora llama a `sendPromptWithForceLocal(resumePrompt)` para seguir `PLAN.md` y `HANDOFF.md` localmente.
- [x] **Bug 4 — Orquestador hardcodeado (`HybridOrchestrator.swift:43`):** Decía `(Qwen 3.5 9B)`. Ahora acepta `localModelName` y usa el modelo seleccionado.
- [x] **Bug 5 — Pausa y Stop (`AgentStore.swift`):** Al pausar ahora marca `isPaused` en `HandoffState` (no crea más relevos), la alerta indica que el agente sigue trabajando, y `resetForNewTask()` / cancelación corta la cadena.
- [x] **Bug 6 — Relevo en workspace y vista (`AgentStore.swift`):** Conserva `preservedWorkspace = workspaceURL` al abrir el chat de relevo, detiene el loop del chat anterior con `return`, y solo cambia la vista si el usuario sigue en `turnConvId`.
