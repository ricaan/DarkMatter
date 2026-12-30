import Foundation

/// Lightweight automatic localization following macOS system language (`es` / `en`).
enum L10n {
    static var isSpanish: Bool {
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
        return preferred.hasPrefix("es")
    }

    static func t(_ en: String, _ es: String) -> String {
        isSpanish ? es : en
    }

    // Sidebar & top bar
    static var newChat: String { t("New chat", "Nuevo chat") }
    static var recents: String { t("Recents", "Recientes") }
    static var emptyChats: String { t("Your conversations will appear here", "Tus conversaciones aparecerán aquí") }
    static var deleteChat: String { t("Delete chat", "Eliminar chat") }
    static var settings: String { t("Settings", "Ajustes") }
    static var done: String { t("Done", "Listo") }
    static var loadingEngine: String { t("Loading engine…", "Cargando motor…") }
    static var offline: String { t("Offline", "Sin conexión") }
    static var chooseModel: String { t("Model", "Modelo") }
    static var togglePanel: String { t("Toggle side panel", "Mostrar/ocultar panel") }
    static var panel: String { t("Panel", "Panel") }

    // Composer
    static var askPlaceholder: String { t("Ask DarkMatter…", "Pregúntale a DarkMatter…") }
    static var welcomeTitle: String { t("How can I help?", "¿En qué te puedo ayudar?") }
    static var attachWorkspace: String { t("Open workspace folder", "Abrir carpeta de trabajo") }

    // Starters
    static var starterExplore: String { t("Explore files", "Explorar archivos") }
    static var starterExplorePrompt: String { t("Explore this workspace with list_dir and summarize what is inside.", "Explora este workspace con list_dir y resume qué contiene.") }
    static var starterWeb: String { t("Search the web", "Buscar en la web") }
    static var starterWebPrompt: String { t("Search the web for the latest incoai/splash GitHub release notes with links.", "Busca en la web las últimas novedades de incoai/splash en GitHub con enlaces.") }
    static var starterFile: String { t("Create a file", "Crear un archivo") }
    static var starterFilePrompt: String { t("Create notes.md with a concise summary about Apple Silicon M4.", "Crea un archivo notes.md con un resumen corto sobre Apple Silicon y M4.") }
    static var starterPlan: String { t("Plan a project", "Planear proyecto") }
    static var starterPlanPrompt: String { t("Create a plan with update_plan to build a clean single-file pomodoro.html and save it.", "Haz un plan con update_plan para crear una app simple en pomodoro.html y créala.") }

    // Model menu
    static var activeModel: String { t("Active", "Activo") }
    static var installedModels: String { t("Installed models (shared with Splash)", "Modelos instalados (compartidos con Splash)") }
    static var downloading: String { t("Downloading…", "Descargando…") }
    static var refreshModels: String { t("Refresh models", "Actualizar modelos") }
    static var engineSettings: String { t("Engine settings…", "Configuración del motor…") }

    // Activity & reasoning
    static var thinking: String { t("Thinking…", "Pensando…") }
    static var reasoning: String { t("Reasoning", "Razonamiento") }
    static var generating: String { t("Generating…", "Generando…") }
    static func runningTool(_ name: String, _ count: Int) -> String {
        t("Running \(name) (\(count))", "Ejecutando \(name) (\(count))")
    }
    static func preparingTools(_ count: Int) -> String {
        t("Preparing tool calls (\(count))", "Preparando herramientas (\(count))")
    }
    static func reasonedWithTools(_ count: Int) -> String {
        if isSpanish {
            return "Razonó · \(count) acción\(count == 1 ? "" : "es")"
        }
        return "Thought · \(count) tool call\(count == 1 ? "" : "s")"
    }
    static func toolCount(_ count: Int) -> String {
        if isSpanish {
            return "\(count) acción\(count == 1 ? "" : "es")"
        }
        return "\(count) tool call\(count == 1 ? "" : "s")"
    }

    // Approvals
    static func permissionRequired(_ tool: String) -> String {
        t("Permission required for \(tool)", "Permiso requerido para \(tool)")
    }
    static var allowOnce: String { t("Allow Once", "Permitir una vez") }
    static var allowTurn: String { t("Allow All This Turn", "Permitir todo en este turno") }
    static var deny: String { t("Deny", "Denegar") }

    // Right panel
    static var livePerformance: String { t("Live Performance", "Rendimiento en vivo") }
    static var memory: String { t("Memory", "Memoria") }
    static var activePlan: String { t("Active Plan", "Plan activo") }
    static var files: String { t("Files", "Archivos") }
    static var changeFolder: String { t("Change folder", "Cambiar carpeta") }
    static var editor: String { t("Editor", "Editor") }
    static var editorEmpty: String { t("Select a file or artifact to view or edit it.", "Selecciona un archivo o artefacto para verlo o editarlo.") }
    static var edit: String { t("Edit", "Editar") }
    static var preview: String { t("Preview", "Preview") }
    static var save: String { t("Save", "Guardar") }
    static var saved: String { t("Saved ✓", "Guardado ✓") }
    static var changes: String { t("Changes", "Cambios") }
    static var noChanges: String { t("No modified files in this session.", "Sin archivos modificados en esta sesión.") }
    static var open: String { t("Open", "Abrir") }
    static var artifacts: String { t("Artifacts", "Artefactos") }
    static var copy: String { t("Copy", "Copiar") }
    static var copied: String { t("Copied", "Copiado") }

    // Settings
    static var techHeader: String { t("ENGINE & TECHNICAL", "MOTOR Y CONFIGURACIÓN TÉCNICA") }
    static var sharedStorage: String { t("Shared Splash Storage", "Almacenamiento compartido Splash") }
    static var modelsLabel: String { t("Models", "Modelos") }
    static var freeDisk: String { t("Free disk", "Disco libre") }
    static var splashEndpoint: String { t("Splash Endpoint", "Endpoint de Splash") }
    static var connect: String { t("Connect", "Conectar") }
    static var engineLauncher: String { t("M4 16GB Engine Launcher", "Lanzador de motor M4 16GB") }
    static var stopEngine: String { t("Stop Engine", "Detener motor") }
    static var start: String { t("Start", "Iniciar") }
    static var incomplete: String { t("Incomplete", "Incompleto") }
    static var permissionsHeader: String { t("PERMISSIONS & TOOLS", "PERMISOS Y HERRAMIENTAS") }
    static var webLabel: String { t("Web Access", "Internet (Web)") }
    static var filesLabel: String { t("Files", "Archivos") }
    static var shellLabel: String { t("Terminal (Shell)", "Terminal (Shell)") }
    static var thinkLabel: String { t("Reasoning", "Razonamiento") }
    static var openPDF: String { t("Open PDF", "Abrir PDF") }
    static var showInFinder: String { t("Finder", "Finder") }
    static var effortTitle: String { t("Thinking effort", "Esfuerzo de pensamiento") }
    static var backToApp: String { t("Back to app", "Volver a la app") }
    static var searchSettings: String { t("Search", "Buscar") }
    static var catEngineTitle: String { t("Engine & Models", "Motor y Modelos") }
    static var catEngineSub: String { t("Manage your local Splash server, M4 presets, and installed models", "Administra tu servidor local de Splash, presets M4 y modelos instalados") }
    static var catStorageTitle: String { t("Shared Storage", "Almacenamiento") }
    static var catStorageSub: String { t("Zero-duplication paths shared directly with Splash.app", "Rutas sin duplicación compartidas directamente con Splash.app") }
    static var catGeneralTitle: String { t("General & Permissions", "General y Permisos") }
    static var catGeneralSub: String { t("Set approval behavior, workspace access, and agent capabilities", "Configura permisos de aprobación, carpeta de trabajo y herramientas") }
    static var catFreefallTitle: String { t("Freefall", "Freefall") }
    static var catFreefallSub: String { t("Optional lazy-permission desktop companion powered by local models", "Asistente de escritorio opcional con permisos diferidos y modelos locales") }
    static var catLogsTitle: String { t("Engine Logs", "Registros del motor") }
    static var catLogsSub: String { t("Inspect live output from DarkMatter-managed Splash processes", "Inspecciona la salida en vivo del motor Splash iniciado por DarkMatter") }
    static var sectionEngine: String { t("Engine", "Motor") }
    static var sectionApp: String { t("App", "Aplicación") }
    static var changeBtn: String { t("Change", "Cambiar") }

    // Sidebar Workspace, Performance & Documents
    static var workspaceSection: String { t("WORKSPACE", "WORKSPACES") }
    static var openFolder: String { t("Open folder…", "Abrir carpeta…") }
    static var revealInFinder: String { t("Reveal in Finder", "Mostrar en Finder") }
    static var removeFromList: String { t("Remove from list", "Quitar de la lista") }
    static var performanceTitle: String { t("Performance", "Rendimiento") }
    static var performanceSub: String { t("Live inference speed, latency, memory pressure, and recent runs", "Velocidad de inferencia, latencia, memoria e historial reciente") }
    static var documentsTitle: String { t("Documents", "Documentos") }
    static var documentsSub: String { t("History of generated PDFs, artifacts, and created workspace files", "Historial de PDFs generados, artefactos y archivos creados") }
    static var lastSpeed: String { t("Last speed", "Última velocidad") }
    static var avgSpeed: String { t("Average speed", "Velocidad promedio") }
    static var lastTTFT: String { t("Last TTFT", "Último TTFT") }
    static var recentRuns: String { t("Recent runs", "Ejecuciones recientes") }
    static var noPerfRuns: String { t("No inference runs recorded yet. Send a message to see live tok/s and TTFT metrics here.", "Aún no hay ejecuciones registradas. Envía un mensaje para ver métricas en vivo de tok/s y TTFT.") }
    static var clearHistory: String { t("Clear", "Limpiar") }
    static var scanWorkspace: String { t("Scan folder", "Escanear carpeta") }
    static var searchDocs: String { t("Search documents…", "Buscar documentos…") }
    static var noDocsYet: String { t("No documents recorded yet. Ask DarkMatter to create a PDF, report, or file.", "Aún no hay documentos registrados. Pídele a DarkMatter crear un PDF, reporte o archivo.") }
    static var filterAll: String { t("All", "Todos") }
    static var filterPDF: String { t("PDFs", "PDFs") }
    static var filterArtifacts: String { t("Artifacts", "Artefactos") }
    static var filterFiles: String { t("Files", "Archivos") }
    static var openInEditor: String { t("Editor", "Editor") }
    static var fileMissing: String { t("Moved or deleted", "Movido o eliminado") }
    static var newChatHere: String { t("New chat here", "Nuevo chat aquí") }
    static var searchFiles: String { t("Search files…", "Buscar archivos…") }
    static var workspaceEmpty: String { t("This folder is empty.", "Esta carpeta está vacía.") }
    static var workspaceChats: String { t("Chats in this workspace", "Chats en este workspace") }
    static var openInFinder: String { t("Finder", "Finder") }
    static var itemsCount: String { t("items", "elementos") }

    // Classes (dedicated class folders + PPT/PDF/Word referencing)
    static var classesSection: String { t("CLASSES", "CLASES") }
    static var newClass: String { t("New class…", "Nueva clase…") }
    static var createClass: String { t("Create class", "Crear clase") }
    static var classNameLabel: String { t("Class name", "Nombre de la clase") }
    static var classCodeLabel: String { t("Code (optional)", "Código (opcional)") }
    static var addClassFiles: String { t("Add files…", "Agregar archivos…") }
    static var chatWithClass: String { t("Chat with class", "Chatear con esta clase") }
    static var dropClassFiles: String { t("Drop PDF, PowerPoint (PPTX), Word (DOCX), or notes here", "Arrastra PDF, PowerPoint (PPTX), Word (DOCX) o notas aquí") }
    static var indexedReady: String { t("Indexed for local AI", "Indexado para IA local") }
    static var previewText: String { t("Extracted text", "Texto extraído") }
    static var deleteClass: String { t("Delete class", "Eliminar clase") }
    static var cancel: String { t("Cancel", "Cancelar") }
    static var attachClass: String { t("Reference class", "Referenciar clase") }
    static var detachClass: String { t("Remove class context", "Quitar clase del chat") }
    static var noClassesYet: String { t("No classes yet", "Sin clases todavía") }
    static var classMaterialsTitle: String { t("Class materials", "Materiales de la clase") }
    static var newFolder: String { t("New folder", "Nueva carpeta") }
    static var folderNameLabel: String { t("Folder name", "Nombre de la carpeta") }
    static var createFolder: String { t("Create", "Crear") }
    static var subfoldersTitle: String { t("Folders", "Carpetas") }
    static var deleteFolder: String { t("Delete folder", "Eliminar carpeta") }
    static var skillFocus: String { t("Skill / Folder", "Skill / Carpeta") }
    static var skillNone: String { t("No folder pinned", "Sin carpeta fijada") }
    static var skillAllClass: String { t("Entire folder", "Toda la carpeta") }
    static var addContext: String { t("Add Context", "Agregar contexto") }
    static var ctxFiles: String { t("Files", "Archivos") }
    static var ctxFolder: String { t("Folder", "Carpeta") }
    static var ctxMentions: String { t("Mentions", "Menciones") }
    static var ctxActions: String { t("Actions", "Acciones") }
    static var ctxDrive: String { t("Drive", "Drive") }
    static var ctxSetup: String { t("Set up", "Configurar") }
    static var driveLinked: String { t("Linked", "Conectado") }
    static var splashUpdates: String { t("Splash Backend Updates", "Actualizaciones de Splash") }
    static var checkUpdates: String { t("Check now", "Buscar ahora") }
    static var installUpdate: String { t("Install Update", "Instalar actualización") }
    static var autoCheckUpdates: String { t("Auto-check on launch", "Buscar al iniciar") }
    static var autoInstallUpdates: String { t("Auto-install updates", "Instalar automáticamente") }
    static var releaseNotes: String { t("Release notes", "Notas") }

    static func effortLabel(_ level: ReasoningLevel) -> String {
        switch level {
        case .off: return t("Off", "Off")
        case .minimal: return t("Min", "Mín")
        case .low: return t("Low", "Bajo")
        case .medium: return t("Med", "Medio")
        case .high: return t("High", "Alto")
        case .xhigh: return t("Max", "Máx")
        }
    }

    // Freefall (Skydive-style local computer-use companion)
    static var openFreefall: String { t("Open Freefall", "Abrir Freefall") }
    static var freefallSubtitle: String { t("Local screen & voice assistant powered by your Splash model", "Asistente local de pantalla y voz conectado a tu modelo Splash") }
    static var freefallPlaceholder: String { t("Tell Freefall what to do on your Mac…", "Dile a Freefall qué hacer en tu Mac…") }
    static var freefallRun: String { t("Run", "Ejecutar") }
    static var freefallStop: String { t("Stop", "Detener") }
    static var freefallPermissions: String { t("Permissions (only requested when you click Allow)", "Permisos (solo se piden al presionar Permitir)") }
    static var freefallGrant: String { t("Allow", "Permitir") }
    static var freefallGranted: String { t("Granted", "Activo") }
    static var freefallAccessibility: String { t("Accessibility", "Accesibilidad") }
    static var freefallAccessibilityDesc: String { t("Read UI buttons & control mouse/keyboard", "Leer botones y controlar mouse/teclado") }
    static var freefallScreen: String { t("Screen Recording", "Grabación de pantalla") }
    static var freefallScreenDesc: String { t("Optional — enables vision on multimodal models", "Opcional — activa visión en modelos multimodales") }
    static var freefallMic: String { t("Microphone & Speech", "Micrófono y voz") }
    static var freefallMicDesc: String { t("Optional — speak commands instead of typing", "Opcional — dicta comandos por voz") }
    static var freefallKillHint: String { t("Press Esc twice anytime to stop immediately.", "Presiona Esc dos veces para detener al instante.") }
    static var freefallVisionActive: String { t("Vision + AX", "Visión + AX") }
    static var freefallAXOnly: String { t("AX Text Mode", "Modo texto AX") }
    static var freefallNoModel: String { t("Connect a Splash model in Settings first.", "Conecta un modelo de Splash en Ajustes primero.") }
    static var freefallCredit: String { t("Inspired by Freefall (MIT) · Runs 100% locally via Splash", "Basado en Freefall (MIT) · 100% local con Splash") }
    static func freefallModeLabel(_ mode: String) -> String {
        switch mode {
        case "dry_run": return t("Dry Run", "Simular")
        case "guide": return t("Guide", "Guiar")
        default: return t("Drive", "Controlar")
        }
    }

    // Permission modes
    static func modeLabel(_ mode: PermissionMode) -> String {
        switch mode {
        case .ask: return t("Ask", "Ask")
        case .auto: return t("Auto", "Auto")
        case .readonly: return t("Read", "Lectura")
        }
    }

    static func modeHint(_ mode: PermissionMode) -> String {
        switch mode {
        case .ask: return t("Asks before file writes, deletes & shell commands", "Pide permiso antes de escribir, borrar o usar terminal")
        case .auto: return t("Runs file, web & shell tools autonomously", "Ejecuta herramientas de forma autónoma")
        case .readonly: return t("Web search & file inspection only", "Solo búsqueda web y lectura de archivos")
        }
    }

    /// Friendly compact label for the composer model picker (e.g. "Inkling 2 Mini").
    static func compactModelName(_ raw: String) -> String {
        let last = raw.components(separatedBy: "/").last ?? raw
        let base = last.components(separatedBy: ":").first ?? last
        return base
            .replacingOccurrences(of: "-GGUF", with: "")
            .replacingOccurrences(of: "-4bit", with: "")
            .replacingOccurrences(of: "-", with: " ")
    }
}
