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
