# PLAN.md — Thinking, Contexto, Proyectos y Relevo Automático

## Fase 1: Thinking y contexto
- Límite de thinking en Settings (por defecto 2048 tokens) reservando espacio para la respuesta.
- Medidor de tokens usados / máximo real del servidor (`max_model_len`) en cada chat.
- Recortar salidas largas de herramientas en `ToolEngine.swift`, guardar el original en disco y permitir leerlo por partes.
- Avisar antes de enviar si un mensaje no cabe en el contexto.

## Fase 2: Proyectos
- Carpeta real por proyecto compartiendo `AGENTS.md`, `PLAN.md`, `PROGRESS.md` y `HANDOFF.md` (sin sobrescribir existentes).
- Actualizar `HANDOFF.md` tras cada paso (objetivo, hecho, siguiente paso, decisiones, archivos tocados, errores, tests).

## Fase 3: Relevo automático
- Al 75% de contexto, entre pasos (nunca a mitad de una herramienta), abrir chat nuevo enlazado al anterior, leer los 4 `.md`, verificar `git status` y tests, y continuar.
- Pausar tras 5 relevos, 2 sin avance, o antes de acciones destructivas; botón Detener siempre visible.
- En modo Híbrido, mostrar qué archivos se enviarían a Gemini.
- Tests en `DarkMatterTests` para relevo, interrupción y límite de bucle.
