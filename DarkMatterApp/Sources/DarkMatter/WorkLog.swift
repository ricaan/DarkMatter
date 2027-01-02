import SwiftUI

/// What the agent did in one turn, as rows with a state instead of loose sentences.
enum WorkLog {
    /// Short sentences written before using tools are progress; tables, code and long texts belong to the answer.
    static func isNote(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && t.count <= 500 && !t.contains("```") && !t.contains("\n|") && !t.hasPrefix("|")
    }

    /// Adds a note unless it repeats the previous one.
    static func adding(_ text: String, to notes: [String]) -> [String] {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || notes.last == t ? notes : notes + [t]
    }

    /// The plan inside an `update_plan` call.
    static func plan(tool: String, arguments: String) -> [PlanStep]? {
        guard tool == "update_plan", let data = arguments.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = object["steps"] as? [[String: Any]] else { return nil }
        let steps = raw.prefix(20).compactMap { s -> PlanStep? in
            guard let title = s["title"] as? String, !title.isEmpty else { return nil }
            return PlanStep(title: title, status: s["status"] as? String ?? "pending")
        }
        return steps.isEmpty ? nil : AgentStore.normalizePlanSteps(steps)
    }

    /// Rows for the card: the plan when there is one, else each thing the agent said it was doing.
    /// - Parameter parts: the answers of one turn; a task that moved to a new chat has several.
    static func rows(_ parts: [UIMessage], running: Bool) -> [PlanStep] {
        if let plan = parts.last(where: { $0.plan.count > 1 })?.plan {
            // Work that stopped is not in progress any more.
            return plan.map { running || $0.status != "in_progress" ? $0 : PlanStep(id: $0.id, title: $0.title, status: "stopped") }
        }
        var seen = Set<String>()
        let notes = parts.flatMap(\.notes).filter { seen.insert($0.lowercased()).inserted }
        let unfinished = parts.last?.text.isEmpty ?? true
        return notes.enumerated().map { i, note in
            let last = i == notes.count - 1
            return PlanStep(id: "note-\(i)", title: note, status: !last || (!running && !unfinished) ? "done" : running ? "in_progress" : "stopped")
        }
    }

    static func label(_ status: String) -> (text: String, tone: StatusTone?) {
        switch status {
        case "done": (L10n.t("Done", "Listo"), .success)
        case "in_progress": (L10n.t("In progress", "En curso"), .warning)
        case "stopped": (L10n.t("Halfway", "A medias"), .warning)
        case "failed": (L10n.t("Failed", "Falló"), .danger)
        case "skipped": (L10n.t("Skipped", "Omitido"), nil)
        default: (L10n.t("To do", "Falta"), nil)
        }
    }
}

/// One turn of the chat. The automatic messages between linked chats stay out.
struct ChatTurn: Identifiable, Equatable {
    /// The user's message, or every answer given until the next one.
    var messageIds: [String]
    var id: String { messageIds[0] }

    static func make(_ messages: [UIMessage]) -> [ChatTurn] {
        var turns: [ChatTurn] = []
        var joins = false
        for m in messages {
            if m.role == .user {
                joins = m.text.hasPrefix(HandoffController.resumePrefix) && messages.first?.id != m.id
                if !m.text.hasPrefix(HandoffController.resumePrefix) { turns.append(ChatTurn(messageIds: [m.id])) }
            } else if joins, !turns.isEmpty {
                turns[turns.count - 1].messageIds.append(m.id)
                joins = false
            } else {
                turns.append(ChatTurn(messageIds: [m.id]))
            }
        }
        return turns
    }
}

struct StatusPill: View {
    let status: String

    var body: some View {
        let (text, tone) = WorkLog.label(status)
        if Relief.isOn {
            // The background no longer says the state, so a sign goes beside the word.
            HStack(spacing: 5) {
                switch status {
                case "done": Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                case "failed": Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                case "in_progress": Lamp(color: Lamp.busy, size: 7)
                case "stopped": Image(systemName: "pause.fill").font(.system(size: 8))
                default: Lamp(color: nil, size: 7)
                }
                Text(text)
            }
            .font(DMFont.medium(12))
            .foregroundStyle(tone?.foreground ?? DMTheme.textSecondary)
            .padding(.leading, 8)
            .padding(.trailing, 9)
            .padding(.vertical, 3)
            .background(WellSurface(shape: Capsule()))
            .fixedSize()
        } else {
            Text(text)
                .font(DMFont.medium(12))
                .foregroundStyle(tone?.foreground ?? DMTheme.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(tone?.background ?? DMTheme.elevated, in: Capsule())
                .fixedSize()
        }
    }
}

struct WorkLogCard: View {
    let rows: [PlanStep]
    /// What the agent is doing now, under the current row of a plan.
    var detail: String? = nil
    @State private var showAll = false
    private static let limit = 7

    private var hidden: Int { showAll ? 0 : max(0, rows.count - Self.limit) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L10n.t("Task", "Tarea"))
                Spacer()
                Text(L10n.t("Status", "Estado")).frame(width: 92, alignment: .leading)
            }
            .font(DMFont.demi(13))
            .foregroundStyle(DMTheme.textPrimary)
            .padding(.vertical, 10)

            if rows.count > Self.limit {
                line
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) { showAll.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Text(showAll ? L10n.t("Show less", "Ver menos")
                             : L10n.t("Show \(hidden) earlier", "Ver \(hidden) anteriores"))
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                            .rotationEffect(.degrees(showAll ? 180 : 0))
                        Spacer()
                    }
                    .font(DMFont.regular(12.5))
                    .foregroundStyle(DMTheme.textMuted)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            ForEach(rows.dropFirst(hidden)) { row in
                line
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text((try? AttributedString(markdown: row.title)) ?? AttributedString(row.title))
                            .font(DMFont.regular(13.5))
                            .foregroundStyle(row.status == "pending" ? DMTheme.textSecondary : DMTheme.textPrimary)
                            .lineLimit(showAll ? nil : 2)
                            .textSelection(.enabled)
                        if let detail, row.status == "in_progress" {
                            Text(detail).font(DMFont.regular(12)).foregroundStyle(DMTheme.textMuted).lineLimit(2)
                        }
                    }
                    .help(row.title)
                    Spacer(minLength: 8)
                    StatusPill(status: row.status).frame(width: 92, alignment: .leading)
                }
                .padding(.vertical, 9)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 3)
        .card(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var line: some View { Rectangle().fill(DMTheme.divider).frame(height: 1) }
}
