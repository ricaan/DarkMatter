import SwiftUI

/// What the agent asks permission for, in the user's words instead of the tool's JSON.
struct ApprovalRequest: Equatable {
    struct Detail: Equatable, Identifiable {
        let label: String
        let value: String
        /// Commands and file contents keep their own font and scroll when they are long.
        var isCode = false
        var id: String { label }
    }

    let icon: String
    let title: String
    var note: String?
    let details: [Detail]

    init(tool: String, argumentsJSON: String) {
        let parsed = (try? JSONSerialization.jsonObject(with: Data(argumentsJSON.utf8))) as? [String: Any]
        let args = parsed ?? [:]
        let isEdit = args["edit"] as? Bool == true
        /// Arguments already told by the title.
        var told: Set<String> = []
        /// The ones shown first, with their name for the user.
        var named: [(key: String, label: String)] = []
        let file = L10n.t("File", "Archivo"), saveAs = L10n.t("Save as", "Guardar como")

        switch tool {
        case "generate_image":
            icon = "photo"
            title = isEdit ? L10n.t("Edit the photo?", "¿Editar la foto?") : L10n.t("Create this image?", "¿Crear esta imagen?")
            if isEdit { note = L10n.t("It is done on this Mac. The original is kept.", "Se hace en esta Mac. El original se conserva.") }
            told = ["edit"]
            named = [("prompt", isEdit ? L10n.t("Change", "Cambio") : L10n.t("Image", "Imagen")), ("path", saveAs)]
        case "run_command":
            icon = "terminal"
            title = L10n.t("Run this command?", "¿Ejecutar este comando?")
            named = [("command", L10n.t("Command", "Comando"))]
        case "write_file":
            icon = "square.and.pencil"
            title = L10n.t("Write this file?", "¿Escribir este archivo?")
            named = [("path", file), ("content", L10n.t("Content", "Contenido"))]
        case "edit_file":
            icon = "square.and.pencil"
            title = L10n.t("Edit this file?", "¿Editar este archivo?")
            named = [("path", file), ("target", L10n.t("Replace", "Reemplazar")), ("replacement", L10n.t("With", "Por"))]
        case "delete_file":
            icon = "trash"
            title = L10n.t("Delete this file?", "¿Borrar este archivo?")
            named = [("path", file)]
        case "create_pdf":
            icon = "doc.richtext"
            title = L10n.t("Create this PDF?", "¿Crear este PDF?")
            named = [("title", L10n.t("Title", "Título")), ("path", saveAs), ("content", L10n.t("Content", "Contenido"))]
        case "remember":
            icon = "text.badge.plus"
            title = L10n.t("Remember this?", "¿Recordar esto?")
            named = [("fact", L10n.t("Fact", "Dato")), ("replaces", L10n.t("Replaces", "Reemplaza"))]
        case "propose_skill":
            icon = "wand.and.stars"
            title = L10n.t("Save this skill?", "¿Guardar esta skill?")
            note = L10n.t("The agent will follow this text in later chats.", "El agente seguirá este texto en los próximos chats.")
            named = [("name", L10n.t("Name", "Nombre")), ("description", L10n.t("Description", "Descripción")), ("instructions", L10n.t("Instructions", "Instrucciones"))]
        default:
            icon = "hand.raised"
            title = L10n.t("Allow \(tool)?", "¿Permitir \(tool)?")
        }

        func detail(_ key: String, _ label: String) -> Detail? {
            guard let value = args[key], !(value is NSNull) else { return nil }
            let text = (value as? String) ?? Self.text(value)
            return Detail(label: label, value: text, isCode: ["command", "content", "target", "replacement", "instructions"].contains(key))
        }
        // Everything else is shown too: nothing may be approved without being seen.
        let rest = args.keys.filter { key in !told.contains(key) && !named.contains { $0.key == key } }.sorted()
        let all = named.compactMap { detail($0.key, $0.label) } + rest.compactMap { detail($0, $0) }
        details = parsed == nil && !argumentsJSON.isEmpty ? [Detail(label: L10n.t("Details", "Detalles"), value: argumentsJSON, isCode: true)] : all
    }

    private static func text(_ value: Any) -> String {
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) == CFBooleanGetTypeID() else { return number.stringValue }
            return number.boolValue ? L10n.t("Yes", "Sí") : "No"
        }
        guard JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) else { return "\(value)" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// The frame of every permission question, like the other cards of the chat.
struct ApprovalCard<Content: View>: View {
    let icon: String
    let title: String
    var note: String?
    var always: (title: String, decision: ApprovalDecision)?
    let canUndo: Bool
    let resolve: (ApprovalDecision) -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13.5))
                    .foregroundStyle(DMTheme.textSecondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(DMFont.demi(13.5))
                        .foregroundStyle(DMTheme.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    if let note {
                        Text(note).font(DMFont.regular(12)).foregroundStyle(DMTheme.textMuted)
                    }
                }
            }
            content
            buttons
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.border))
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if let always {
                Button(always.title) { resolve(always.decision) }
                    .buttonStyle(.plain)
                    .font(DMFont.medium(12.5))
                    .foregroundStyle(DMTheme.textSecondary)
            }
            Spacer(minLength: 8)
            Button { resolve(.deny) } label: {
                Text(L10n.deny)
                    .font(DMFont.demi(12.5))
                    .foregroundStyle(DMTheme.textPrimary)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 7)
                    .background(DMTheme.elevated, in: Capsule())
                    .overlay(Capsule().strokeBorder(DMTheme.border))
            }
            .buttonStyle(.motion)
            .keyboardShortcut(.cancelAction)
            .help("Esc")
            Button { resolve(.allowOnce) } label: {
                Text(L10n.allowOnce)
                    .font(DMFont.demi(12.5))
                    .foregroundStyle(DMTheme.canvas)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 7)
                    .background(DMTheme.textPrimary, in: Capsule())
            }
            .buttonStyle(.motion)
            .keyboardShortcut(canUndo ? .defaultAction : nil)
        }
    }
}

/// Text of a command, a file or a request. Long ones scroll, so all of it can be read.
struct ApprovalCode: View {
    let text: String

    private var height: CGFloat {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { $0 + 1 + $1.count / 90 }
        return min(180, 18 + 15 * CGFloat(lines))
    }

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(DMTheme.codeText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
        }
        .frame(height: height)
        .background(DMTheme.canvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DMTheme.divider))
    }
}

struct ApprovalCardView: View {
    let item: PendingApprovalItem
    let resolve: (ApprovalDecision) -> Void

    var body: some View {
        let request = ApprovalRequest(tool: item.toolName, argumentsJSON: item.argumentsJSON)
        ApprovalCard(icon: request.icon, title: request.title, note: request.note, always: item.alwaysAsks ? nil : (L10n.allowTurn, .allowTurn),
                     canUndo: FileCheckpoint.covers(item.toolName), resolve: resolve) {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(request.details) { detail in
                    if detail.isCode {
                        VStack(alignment: .leading, spacing: 5) {
                            // A lone command needs no label: the title already says what it is.
                            if request.details.count > 1 { label(detail) }
                            ApprovalCode(text: detail.value)
                        }
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            label(detail).frame(width: 92, alignment: .leading)
                            Text(detail.value)
                                .font(DMFont.regular(13))
                                .foregroundStyle(DMTheme.textPrimary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }

    private func label(_ detail: ApprovalRequest.Detail) -> some View {
        Text(detail.label).font(DMFont.regular(12.5)).foregroundStyle(DMTheme.textMuted)
    }
}
