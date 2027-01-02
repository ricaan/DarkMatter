import SwiftUI

/// Deleted chats, classes and documents go to the Trash, and "Undo" or ⌘Z puts them back.
@MainActor
final class DeletionCenter: ObservableObject {
    struct Moved { let from: URL; let trashed: URL }
    struct Deletion: Identifiable {
        let id = UUID()
        let title: String
        let moved: [Moved]
        let restore: @MainActor () -> Void
    }

    /// Shown for a few seconds after deleting.
    @Published private(set) var latest: Deletion?
    @Published var problem: String?
    weak var undoManager: UndoManager?
    private var hideTask: Task<Void, Never>?

    /// Moves everything or nothing. Returns false, and says why, if something could not be moved.
    @discardableResult
    func delete(_ urls: [URL], title: String, restore: @escaping @MainActor () -> Void) -> Bool {
        var moved: [Moved] = []
        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            do {
                moved.append(Moved(from: url, trashed: try Self.trash(url)))
            } catch {
                for m in moved { try? FileManager.default.moveItem(at: m.trashed, to: m.from) }
                problem = error.localizedDescription
                return false
            }
        }
        let deletion = Deletion(title: title, moved: moved, restore: restore)
        latest = deletion
        undoManager?.registerUndo(withTarget: self) { center in
            MainActor.assumeIsolated { center.undo(deletion) }
        }
        undoManager?.setActionName(title)
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled, self?.latest?.id == deletion.id { self?.latest = nil }
        }
        return true
    }

    private var undone: Set<UUID> = []

    func undo(_ deletion: Deletion) {
        guard undone.insert(deletion.id).inserted else { return }
        if latest?.id == deletion.id { latest = nil }
        for m in deletion.moved {
            try? FileManager.default.createDirectory(at: m.from.deletingLastPathComponent(), withIntermediateDirectories: true)
            do { try FileManager.default.moveItem(at: m.trashed, to: m.from) } catch {
                problem = L10n.t("\(m.from.lastPathComponent) could not be put back. Look for it in the Trash.",
                                 "No se pudo recuperar \(m.from.lastPathComponent). Búscalo en la Papelera.")
            }
        }
        deletion.restore()
    }

    private static func trash(_ url: URL) throws -> URL {
        if AgentStore.isRunningTests {
            // Tests must not fill the user's Trash.
            let to = FileManager.default.temporaryDirectory.appendingPathComponent("trash-\(UUID().uuidString)")
            try FileManager.default.moveItem(at: url, to: to)
            return to
        }
        var out: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &out)
        guard let out = out as URL? else { throw CocoaError(.fileWriteUnknown) }
        return out
    }
}

/// The "Undo" notice, the question before deleting a class with documents, and ⌘Z.
struct DeletionNotices: ViewModifier {
    @ObservedObject var center: DeletionCenter
    @ObservedObject var store: AgentStore
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let deletion = center.latest {
                    HStack(spacing: 14) {
                        Text(deletion.title).font(DMFont.regular(13)).foregroundStyle(DMTheme.textPrimary).lineLimit(1)
                        Button(L10n.t("Undo", "Deshacer")) { center.undo(deletion) }
                            .buttonStyle(.plain)
                            .font(DMFont.demi(13))
                            .foregroundStyle(DMTheme.accent)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .background(Relief.isOn ? Relief.floating : DMTheme.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(DMTheme.borderStrong, lineWidth: Relief.isOn ? 0.5 : 1))
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
                    .padding(.bottom, 150) // above the message box
                    .transition(.opacity)
                    .accessibilityElement(children: .contain)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: center.latest?.id)
            .onAppear { center.undoManager = undoManager }
            .onChange(of: undoManager) { _, new in center.undoManager = new }
            .alert(
                L10n.t("Delete “\(store.classToDelete?.name ?? "")”?", "¿Eliminar «\(store.classToDelete?.name ?? "")»?"),
                isPresented: .init(get: { store.classToDelete != nil }, set: { if !$0 { store.classToDelete = nil } }),
                presenting: store.classToDelete
            ) { cls in
                Button(L10n.t("Move to Trash", "Mover a la Papelera"), role: .destructive) { store.deleteClass(cls) }
                Button(L10n.cancel, role: .cancel) {}
            } message: { cls in
                Text(cls.materials.count == 1
                     ? L10n.t("Its document goes to the Trash too.", "Su documento también va a la Papelera.")
                     : L10n.t("Its \(cls.materials.count) documents go to the Trash too.", "Sus \(cls.materials.count) documentos también van a la Papelera."))
            }
            .alert(L10n.t("It was not completed", "No se completó"), isPresented: .init(get: { center.problem != nil }, set: { if !$0 { center.problem = nil } })) {
                Button("OK") {}
            } message: { Text(center.problem ?? "") }
    }
}
