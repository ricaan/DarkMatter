# BUGS.md

## Bugs confirmados y corregidos (2026-12-30)

- [x] **Bug 1 — Límite de relevos (`HandoffController.swift`):** `maxHandoffs` era `5`. Actualizado a `20` configurable, agregado `resetForNewTask()` y `hasVerifiableProgress(changedPathsCount:completedPlanSteps:)`.
- [x] **Bug 2 — Límite de pasos (`AgentStore.swift`):** Estaba en `28` / aviso `24`. Unificado con constantes `maxAgentSteps = 42` y `stepLimitWarning = 36`.
- [x] **Bug 3 — Híbrido en relevo (`AgentStore.swift`):** El relevo llamaba a `sendPrompt(resumePrompt)`, volviendo a Gemini en modo Híbrido. Ahora llama a `sendPromptWithForceLocal(resumePrompt)` para seguir `PLAN.md` y `HANDOFF.md` localmente.
- [x] **Bug 4 — Orquestador hardcodeado (`HybridOrchestrator.swift:43`):** Decía `(Qwen 3.5 9B)`. Ahora acepta `localModelName` y usa el modelo seleccionado.
- [x] **Bug 5 — Pausa y Stop (`AgentStore.swift`):** Al pausar ahora marca `isPaused` en `HandoffState` (no crea más relevos), la alerta indica que el agente sigue trabajando, y `resetForNewTask()` / cancelación corta la cadena.
- [x] **Bug 6 — Relevo en workspace y vista (`AgentStore.swift`):** Conserva `preservedWorkspace = workspaceURL` al abrir el chat de relevo, detiene el loop del chat anterior con `return`, y solo cambia la vista si el usuario sigue en `turnConvId`.

- [x] **Bug 7 — Repeated tool failures (`AgentStore.swift`):** Cuando una herramienta falla repetidamente (`consecutiveToolFailures >= 3`), el agente solo muestra la alerta `tool-loop` pero no se detiene a diagnosticar la causa raíz ni cambia de estrategia. **Solución:** Agregar un safeguard en dos niveles:
  1. **Al 3er fallo seguido (Pausa de diagnóstico):** Inyectar un mensaje de sistema obligatorio dentro de `working` que prohíba reintentar el mismo comando/herramienta, obligue al modelo a explicar por qué está fallando (leyendo el error real / archivo / salida en `.darkmatter/tool_outputs/`) y proponga una corrección concreta antes de continuar.
  2. **Al 5to fallo seguido (Pausa dura):** Detener el loop con `break` y mostrar una alerta pidiendo intervención del usuario para evitar bucles infinitos.
