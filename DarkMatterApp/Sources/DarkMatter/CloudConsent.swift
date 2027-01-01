import SwiftUI

/// Asks before the first message, or image request, that leaves this Mac for each cloud service.
@MainActor
final class CloudConsent: ObservableObject {
    static let key = "dm_cloud_allowed"
    static var policyURL: URL { URL(string: L10n.t("https://andersslabs.com/privacy/#darkmatter", "https://andersslabs.com/es/privacy/#darkmatter"))! }

    enum Content: Equatable { case chat, hybridChat, image }

    struct Request: Identifiable {
        let id = UUID()
        let service: String
        let content: Content
        let answer: (Bool) -> Void
        /// Chat and images are allowed apart: what is sent is different.
        var permission: String { CloudConsent.permission(service, content) }
        var company: String { ["Gemini": "Google", "Claude": "Anthropic"][service] ?? service }
    }

    nonisolated static func permission(_ service: String, _ content: Content) -> String { content == .image ? "image:\(service)" : service }

    @Published private(set) var allowed: [String]
    @Published private(set) var current: Request?
    private var waiting: [Request] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        allowed = defaults.stringArray(forKey: Self.key) ?? []
    }

    func isAllowed(_ service: String, _ content: Content) -> Bool { allowed.contains(Self.permission(service, content)) }

    var allowedText: String {
        allowed.map { $0.hasPrefix("image:") ? L10n.t("\($0.dropFirst(6)) for images", "\($0.dropFirst(6)) para imágenes") : $0 }.joined(separator: ", ")
    }

    @discardableResult
    func request(_ service: String, _ content: Content, answer: @escaping (Bool) -> Void) -> UUID {
        let request = Request(service: service, content: content, answer: answer)
        if current == nil { current = request } else { waiting.append(request) }
        return request.id
    }

    /// For a tool in the middle of a task: waits for the answer. Stopping the task counts as no.
    func ask(_ service: String, _ content: Content) async -> Bool {
        if isAllowed(service, content) { return true }
        var id: UUID?
        return await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                if Task.isCancelled { done.resume(returning: false); return }
                id = request(service, content) { done.resume(returning: $0) }
            }
        } onCancel: {
            Task { @MainActor in if let id { self.resolve(id, false) } }
        }
    }

    func resolve(_ id: UUID, _ yes: Bool) {
        if let i = waiting.firstIndex(where: { $0.id == id }) {
            waiting.remove(at: i).answer(yes)
            return
        }
        guard let request = current, request.id == id else { return }
        current = nil
        if yes, !allowed.contains(request.permission) {
            allowed.append(request.permission)
            defaults.set(allowed, forKey: Self.key)
        }
        request.answer(yes)
        // The same permission answers the others that were waiting for it.
        let same = waiting.filter { allowed.contains($0.permission) }
        waiting.removeAll { allowed.contains($0.permission) }
        same.forEach { $0.answer(true) }
        if !waiting.isEmpty {
            let next = waiting.removeFirst()
            // The next alert opens once this one has closed.
            DispatchQueue.main.async { self.current = next }
        }
    }

    func withdraw() {
        allowed = []
        defaults.removeObject(forKey: Self.key)
    }

    static func title(_ request: Request) -> String {
        request.content == .image
            ? L10n.t("Send this image request to \(request.service)?", "¿Enviar esta petición de imagen a \(request.service)?")
            : L10n.t("Send this chat to \(request.service)?", "¿Enviar este chat a \(request.service)?")
    }

    static func message(_ request: Request) -> String {
        let end = L10n.t("\(request.company) handles it under its own privacy policy. You can withdraw this permission in Settings.",
                         "\(request.company) lo trata según su política de privacidad. Puedes retirar este permiso en Ajustes.")
        switch request.content {
        case .image:
            return L10n.t("The description of the image leaves your Mac. ", "La descripción de la imagen sale de tu Mac. ") + end
        case .chat:
            return L10n.t("Your message and this chat, with the text of its files, leave your Mac. ", "Tu mensaje y este chat, con el texto de sus archivos, salen de tu Mac. ") + end
        case .hybridChat:
            return L10n.t("Your message, this chat with the text of its files, the project's location and the list of your connected tools leave your Mac. ",
                          "Tu mensaje, este chat con el texto de sus archivos, la ubicación del proyecto y la lista de tus herramientas conectadas salen de tu Mac. ") + end
        }
    }
}

struct CloudNotice: ViewModifier {
    @ObservedObject var consent: CloudConsent

    func body(content: Content) -> some View {
        content.alert(
            consent.current.map(CloudConsent.title) ?? "",
            isPresented: Binding(get: { consent.current != nil }, set: { _ in }),
            presenting: consent.current
        ) { request in
            Button(L10n.t("Send", "Enviar")) { consent.resolve(request.id, true) }
            Button(L10n.t("Cancel", "Cancelar"), role: .cancel) { consent.resolve(request.id, false) }
        } message: { request in
            Text(CloudConsent.message(request))
        }
    }
}
