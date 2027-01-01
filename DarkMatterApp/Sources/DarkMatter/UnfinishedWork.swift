import SwiftUI

/// A project whose latest task is paused or has steps of its plan left.
struct UnfinishedWork: Identifiable, Equatable {
    static let hiddenKey = "dm_unfinished_hidden"
    static let limit = 3
    static var request: String { L10n.t("Continue with the steps that are left", "Sigue con los pasos que faltan") }

    var project: String
    var chat: ConversationSummary
    var plan: [PlanStep]

    /// Work done later in the same chat makes a new id, so a hidden task comes back only if it moves on.
    var id: String { "\(chat.id)@\(Int(chat.updatedAt.timeIntervalSince1970))" }

    var detail: String {
        let done = plan.filter { !Self.isLeft($0) }.count
        let state = chat.isPaused ? L10n.t("Paused", "En pausa") : ""
        let steps = plan.isEmpty ? "" : L10n.t("\(done) of \(plan.count) steps", "\(done) de \(plan.count) pasos")
        let next = plan.first(where: Self.isLeft).map { L10n.t("Next: \($0.title)", "Sigue: \($0.title)") } ?? L10n.chatTitle(chat.title)
        return [state, steps, next].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static func isLeft(_ step: PlanStep) -> Bool { step.status != "done" && step.status != "skipped" }

    static func lastPlan(in messages: [SavedMessage]) -> [PlanStep]? {
        for message in messages.reversed() {
            for call in (message.tool_calls ?? []).reversed() {
                if let plan = WorkLog.plan(tool: call.function.name, arguments: call.function.arguments), !plan.isEmpty { return plan }
            }
        }
        return nil
    }

    /// One per project, the latest first. `chats` comes sorted by date; a chat continued in linked ones counts as one.
    static func find(chats: [ConversationSummary], projects: [ProjectRecord], general: Set<String>, chain: (String) -> String) -> [UnfinishedWork] {
        var latest: [ConversationSummary] = [], position: [String: Int] = [:]
        for chat in chats {
            if let i = position[chain(chat.id)] {
                if latest[i].plan == nil { latest[i].plan = chat.plan } // a linked chat that has not updated the plan yet
            } else {
                position[chain(chat.id)] = latest.count
                latest.append(chat)
            }
        }
        return ChatGroup.make(chats: latest, projects: projects, general: general).compactMap { group in
            guard let project = group.project, let chat = group.chats.first else { return nil }
            let plan = chat.plan ?? []
            guard chat.isPaused || plan.contains(where: isLeft) else { return nil }
            return UnfinishedWork(project: project.name, chat: chat, plan: plan)
        }
        .sorted { $0.chat.updatedAt > $1.chat.updatedAt }
    }

    static func hide(_ item: UnfinishedWork, in hidden: String) -> String {
        (hidden.split(separator: ",").map(String.init).suffix(49) + [item.id]).joined(separator: ",")
    }
}

extension AgentStore {
    func unfinishedWork(hidden: String) -> [UnfinishedWork] {
        let gone = Set(hidden.split(separator: ",").map(String.init))
        let found = UnfinishedWork.find(chats: conversations, projects: projects, general: generalFolders, chain: chainKey)
            .filter { !gone.contains($0.id) && !coordinator.isRunning($0.chat.id) && !coordinator.isQueued($0.chat.id) }
        return Array(found.prefix(UnfinishedWork.limit))
    }
}

struct UnfinishedRow: View {
    let item: UnfinishedWork
    let open: () -> Void
    let hide: () -> Void
    private var hideTitle: String { L10n.t("Remove from suggestions", "Quitar de las sugerencias") }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Image(systemName: item.chat.isPaused ? "pause" : "folder")
                        .font(.system(size: 13))
                        .foregroundStyle(DMTheme.iconBlue)
                        .frame(width: 18)
                    Text(item.project).font(DMFont.medium(13)).foregroundStyle(DMTheme.textPrimary).lineLimit(1).layoutPriority(1)
                    Text(item.detail).font(DMFont.regular(12)).foregroundStyle(DMTheme.textSecondary).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(L10n.t("Opens the chat where it stopped", "Abre el chat donde se quedó"))
            Button(action: hide) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(DMTheme.textMuted)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(hideTitle)
            .accessibilityLabel("\(hideTitle): \(item.project)")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DMTheme.border, lineWidth: 1))
    }
}
