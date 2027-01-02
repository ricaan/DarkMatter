# DarkMatter: traspaso (2027-01-01)

App nativa de macOS (SwiftUI, arm64) con un agente que usa modelos locales mediante el motor Splash, y Gemini o Claude como opción.

## Objetivo actual
3.7.0: diseño en Relieve, seguir abierta sin ventanas y control remoto anunciado como «Próximamente». La web y los PDF se hacen en `../Webpage` (`pdf/build.py`).

## 3.7.0: control remoto (próximamente)
- La versión pública solo lo anuncia: `RemoteFeature.isAvailable` es falso, Ajustes > Control remoto muestra `RemoteComingSoonView` con el interruptor desactivado, y al abrir la app no se crean claves ni conexiones. `DARKMATTER_REMOTE=1 ./package-app.sh <carpeta>` compila la versión de desarrollo.
- El servidor de relevo y la app de iPhone no están en este repositorio. Las pruebas que los necesitan se omiten.
- `remote/DarkMatterRemoteCore/` es el paquete compartido: protocolo, cifrado de extremo a extremo con CryptoKit, emparejamiento con QR y código de 6 dígitos, y revocación. Nada del iPhone corre en automático: los permisos se limitan a preguntar.

## 3.7.0: base de tareas en segundo plano
- Permitir, pausar, continuar, detener y enviar funcionan por `id` de chat y devuelven `ChatActionResult`. Cada petición de permiso tiene su `approvalID`: uno viejo no aprueba otro nuevo.
- Los mensajes en espera se guardan en `ConversationRecord.pendingFollowUps`. Al abrir otra vez vuelven al cuadro; nada se envía solo.
- `KeepAwake.swift` evita que la Mac se duerma mientras hay tareas y la suelta tras 10 minutos esperando un permiso.
- `MenuBarKeepAlive.swift`: Ajustes > General «Mantener DarkMatter abierta al cerrar la ventana» (`dm_keep_alive_menu_bar`), apagado por defecto.
- `Relief.swift` y `ReliefLogo.swift`: diseño en Relieve (`dm_relief_theme`), apagado por defecto.
- Pendiente: en modo híbrido, una respuesta directa de la nube puede cerrar el motor que usa otro chat (`dm.stopLocalAgent` en `EngineManager.swift`).

## 3.6.1: acento azul claro y naranja
- El azul violeta pasó a azul claro en botones, íconos, enlaces y la luz del cuadro de mensaje. Ajustes > General > «Acento naranja» usa el naranja del ícono; se guarda en `dm_orange_accent` y cambia al instante.
- Los colores están en `DMTheme.Palette` (`Theme.swift`): `accentFill` para fondos, siempre con texto `onAccent` (oscuro); `accent` para íconos, líneas e interruptores. Los botones principales usan `.accentButton()`.
- El azul exacto de la muestra (`#EAF3FD`) casi no se ve sobre blanco: queda en la burbuja y los botones usan `#B9DAFB`. El naranja de los botones es el de la muestra (`#F7CEBF`).
- La ventana y Ajustes se reconstruyen con `.id` (idioma y acento). Una vista nueva debe leer los colores de `DMTheme`, no guardarlos en un `static let`.

## 3.6.1: mensajes durante el trabajo y lectura sin saltos
- `FollowUps.swift` tiene las piezas nuevas. Un mensaje enviado mientras el agente trabaja espera en `followUps` (por chat) y `readFollowUps()`, dentro de `runAgentLoop`, lo lee antes del siguiente paso. El chat guarda el texto tal cual; la nota para el modelo (`FollowUp.note`) solo va en la petición.
- La nube directa y las imágenes no tienen pasos: `settleFollowUps` lo envía al terminar. Con Detener, Pausar o un error, el texto vuelve al cuadro (`returnFollowUps`). Los mensajes en espera se guardan en disco (`pendingFollowUps`) y al reabrir la app vuelven al cuadro sin enviarse solos.
- Con texto escrito, el botón Enviar ocupa el lugar de Pausar; Detener sigue siempre visible.
- `ChatFollow` decide si el chat baja solo: se apaga cuando el usuario sube y vuelve al llegar al final. `JumpToLatestButton` muestra tres puntos (escribiendo), una mano (pide permiso) o una flecha (terminó).
- «Settings…» del menú lo pone la escena `Settings`; no añadir otro.
- `AgentStore` ya no escucha `dm.stopLocalAgent`: detenía el chat que estuviera abierto. `EngineManager` sí, y cierra el motor tras una respuesta de la nube en modo híbrido, aunque otro chat lo esté usando. Sin cambiar: hay que preguntar antes de tocar ese archivo.
- El chat usa una lista perezosa: su altura es estimada y al corregirse también mueve la vista. `isArriving` evita confundirlo con el usuario subiendo; era la causa de los 2 fallos intermitentes de las pruebas. No añadir un `scrollTo` sin animar al final de la bajada: queda pendiente y devuelve al usuario abajo.
- Sin probar: con un modelo real y en modo híbrido.

## Terminado en 3.6.0
- Arreglos de la auditoría de App Review, CPU y memoria: permiso antes de enviar a la nube, límites y reporte de imágenes, key de Gemini en el Llavero, guardado en segundo plano.
- Eficiencia, puntos 1 y 5: consultar el motor no redibuja la ventana y el reloj de cada respuesta se detiene al terminar.
- Eficiencia, puntos 3, 4, 6, 7, 9 y 11: prioridad de cada programa; luz decorativa quieta, menos consultas al motor y sin continuar solo con calor (`EnergyState.swift`); búsqueda de actualizaciones en espera con red medida, bajo consumo o calor; lista de modelos leída fuera de la ventana; tareas programadas sin despertar cada 30 s; caché de imágenes (`ChatImageCache.swift`).
- Imágenes: una petición simple va directa al modelo de imagen, sin abrir Qwen (`DirectImage.swift`), y la imagen se ve en la respuesta, también al reabrir el chat.
- Motor: si se cierra solo, la app lo reabre y repite el paso; ya no espera 90 s a uno cerrado. En modo local empieza a cargar mientras se escribe (`prepareEngine`).
- Editar fotos: `generate_image` con `edit` cambia la última imagen del chat (adjunta o creada) con `mflux-generate-flux2-edit`. Siempre en esta Mac, aunque las imágenes se creen en la nube; el original no se toca y `ImageSafety.blockedEdit` pone límites más estrictos. Una petición simple no abre Qwen.
- Las fotos adjuntas respetan su orientación (antes, las verticales del iPhone entraban acostadas).
- Aviso de permiso nuevo (`ApprovalCard.swift`), también para conexiones: pregunta en lenguaje claro y muestra todos los datos, sin JSON ni cortes. Sin naranja decorativo en Ajustes: `TagPill` es neutro y el naranja queda para «pensando».
- Luz detrás de todo el cuadro de mensaje (`UnderglowView`): tenue y quieta en reposo, respira al pensar, pareja al responder. Con bajo consumo, calor o «Reducir movimiento» solo cambia su intensidad.
- Punto 10 descartado tras medirlo: el OCR abre la foto completa de todos modos (172 ms hoy, 162 ms con el cambio).
- Arranque de Qwen4: «Hola» con el modelo cerrado pasó de 15 a 7 s (M4 16 GB, bajo consumo). Causas: la petición se escribía en otro orden en cada arranque (`requestBody` lo fija) y la carpeta del proyecto iba en las instrucciones (`projectContext` la pone después, con `withContext`). `systemPrompt` debe ser igual en todos los proyectos.
- El modelo instalado se abre con `--offline`; si el motor se cerró solo, el siguiente intento puede usar internet.
- Privacidad: `PrivateNetwork` borra la caché y las cookies del sistema al abrir, y no guarda nuevas.
- Ícono nuevo (eclipse), claro y oscuro, y el mismo logo dentro de la app.

## Falta
- Las capturas de la web y de los PDF tienen el color anterior.
- Ver el ícono oscuro en el Dock. Hoy sale claro con la Mac en modo oscuro. Siguiente paso: que el usuario elija Oscuro y Automático en Ajustes del Sistema > Apariencia > «Estilo de íconos y widgets», y comprobarlo.
- Auditoría de eficiencia (`docs/Auditoria-Eficiencia-Apple-DarkMatter.pdf`):
  - 2, guardar solo lo nuevo de cada chat: pide copia de seguridad y migración. 12, `@Observable`: al final.
  - 8: falta una prueba del guardado de un chat largo.
- Ver en la app real el aviso «Tu Mac está caliente»: solo sale con calor serio y no se ha visto.
- MCP: entrar con el navegador y pegar configuraciones.
- Sin probar: keys reales de Gemini y Claude, traslado al Llavero, GitHub por MCP, relevo y skills con un modelo real, VoiceOver, Macs de 32 GB o más.

## Decisiones
- La UI sigue siempre las Human Interface Guidelines de Apple. Una UI nueva se muestra primero en un render.
- Sin barras horizontales en la barra lateral ni contorno azul en el cuadro de mensaje.
- Ícono: eclipse original, colores «Amanecer» en claro y tinta en oscuro. macOS elige la versión, también con la app cerrada.
- Sin cuenta de desarrollador de pago: firma ad-hoc, sin notarizar ni Mac App Store.
- El usuario pidió que se le pregunte antes de tocar `EngineManager.swift`, `SplashCatalog.swift` o `SplashUpdater.swift`, y antes de commit, push, reset, rebase, clean o borrar.
- Fuera de los commits: `docs/` y el borrado de `ContentView.swift.bak`, que es del usuario.

## Archivos clave (`DarkMatterApp/Sources/DarkMatter/`)
- `AgentStore.swift`: chats, agente y envíos. Todo envío pasa por `sendPrompt`, que pide el permiso de la nube (`CloudConsent.swift`).
- `EngineManager.swift`: motor Splash. En `probe()` los valores se guardan con `update`, nunca directo.
- `ConversationWriter.swift`: guardado; antes de leer un chat del disco hay que llamar a `chatWriter.flush()`.
- `ToolEngine.swift` (permisos), `HybridOrchestrator.swift` (modo híbrido), `MCPServers.swift` (conexiones).
- `ContentView.swift`, `ChatSidebar.swift`, `Theme.swift`: interfaz. `DarkMatterLogoBadge` repite las medidas de `assets/DarkMatter.icon`; se cambian juntos.
- `package-app.sh`, `CHANGELOG.md`, `PROGRESS.md`. Notas técnicas anteriores: `docs/HANDOFF-anterior.md`.
- Web: `../Webpage` (sin git; español con `node i18n/build-es.mjs --touch`, se publica con Wrangler).

## Compilar y probar
- En `DarkMatterApp/`: `swift build` y `swift test`. En `remote/DarkMatterRemoteCore/`: `swift test`. Se omiten los renders que piden `DM_RENDER_DIR`, las pruebas que piden un modelo real y las que piden el servidor de relevo.
- `EngineManager` cierra al crearse el motor que nombra `engine.pid`. Por eso ese archivo depende de `AgentStore.stateDir`: antes las pruebas cerraban el motor que el usuario tenía abierto.
- `./package-app.sh`: con DarkMatter cerrada, actualiza `build/` y `/Applications`. Pide Xcode 26 o posterior y Splash.app instalada.
- `./package-app.sh <carpeta>`: solo crea el ZIP y su SHA-256.

- Capturas de la app con datos de ejemplo: copiar `docs/prueba-capturas.swift.txt` a `Tests/DarkMatterTests/TmpWebShot.swift`, correr `testEnglish`, `testSpanish` o `testSwitch` con `DM_RENDER_DIR` (carpeta de salida) y `DM_PICS=docs/fotos-ejemplo` (ruta completa; `DM_ORANGE=1` para el naranja) y quitarla al terminar.

## Problemas conocidos
- Los interruptores encendidos salen grises en los renders y en ventanas inactivas: macOS quita el color si la ventana no está activa. Con la ventana activa muestran el acento (probado en una ventana simulada, azul y naranja). No hay que cambiar `.tint(DMTheme.accent)`.
- Si el Dock muestra un ícono viejo, hay que apartar `com.apple.dock.iconcache` (en la carpeta de `getconf DARWIN_USER_CACHE_DIR`) y reiniciarlo.
- En macOS 15 se espera que el ícono salga siempre claro (sin probar). `assets/DarkMatter.icns` es el anterior y ya no se usa.
- Abrir una copia de la app no aísla las preferencias: usa las reales, aunque se cambie `HOME`.
- Con `swift run` los botones de la ventana salen pequeños; empaquetada se ven bien.
- Pendientes de revisar: textos solo en inglés en `EngineManager.swift` y `SplashUpdater.swift`, y «Preparing tool calls» duplicado.
