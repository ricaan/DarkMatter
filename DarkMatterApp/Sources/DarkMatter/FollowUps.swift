import SwiftUI

/// Disk-persisted representation of an unread follow-up message.
struct SavedFollowUp: Codable, Equatable, Sendable {
    var id: UUID
    var text: String
    var attachmentPaths: [String] = []
    /// Optional when decoding older files; missing origin is treated as `.remote` (strictest).
    var origin: ChatActionOrigin? = nil

    var effectiveOrigin: ChatActionOrigin { origin ?? .remote }
}

/// A message sent while the agent works. It waits until the running step ends and then joins the task.
struct FollowUp: Identifiable, Equatable {
    let id: UUID
    var text: String
    var attachments: [ChatAttachment] = []
    var origin: ChatActionOrigin = .window

    init(id: UUID = UUID(), text: String, attachments: [ChatAttachment] = [], origin: ChatActionOrigin = .window) {
        self.id = id
        self.text = text
        self.attachments = attachments
        self.origin = origin
    }

    var saved: SavedFollowUp {
        SavedFollowUp(id: id, text: text, attachmentPaths: attachments.map(\.path), origin: origin)
    }

    static func == (a: FollowUp, b: FollowUp) -> Bool { a.id == b.id }

    /// For the model only: the chat shows and saves the message as it was written.
    static let note = """


        [DarkMatter: the user sent this message while you were working. Read it before the next step and add it to what you are doing: \
        keep the unfinished work unless the message changes or cancels it, and if there is a plan, update it with `update_plan`.]
        """
}

/// Whether the chat stays at the latest text. It stops when the user scrolls up and starts again at the bottom.
struct ChatFollow: Equatable {
    struct Geometry: Equatable {
        var top: CGFloat
        var visible: CGFloat
        var content: CGFloat
        var distance: CGFloat { content - top - visible }
    }
    /// Closer than this counts as the bottom.
    static let margin: CGFloat = 40

    var isOn = true
    /// On its way to the latest message. Heights are estimates until each message is laid out, and correcting them also moves the chat.
    var isArriving = false

    mutating func moved(from old: Geometry, to new: Geometry) {
        if new.distance <= Self.margin {
            isOn = true
        } else if !isArriving, new.top < old.top - 0.5, new.content >= old.content - 0.5, new.visible <= old.visible + 0.5 {
            // New text makes the content longer but never moves it up: only the user does that.
            isOn = false
        }
    }
}

/// A sent message that the agent has not read yet.
struct FollowUpRow: View {
    let item: FollowUp
    /// The cloud answers in one go, so there is no next step to wait for.
    let hasSteps: Bool
    let takeBack: () -> Void

    var body: some View {
        HStack {
            Spacer(minLength: 96)
            VStack(alignment: .trailing, spacing: 5) {
                Text(([item.text] + item.attachments.map { "📎 \($0.name)" }).filter { !$0.isEmpty }.joined(separator: "\n"))
                    .font(DMFont.regular(13.5 * DMFont.chatScale))
                    .foregroundStyle(DMTheme.textPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(DMTheme.borderStrong, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    .frame(maxWidth: 540, alignment: .trailing)
                HStack(spacing: 5) {
                    Image(systemName: "clock").font(.system(size: 11)).accessibilityHidden(true)
                    Text(hasSteps
                         ? L10n.t("It will be read before the next step", "Se leerá antes del siguiente paso")
                         : L10n.t("It will be sent when this answer ends", "Se enviará cuando termine esta respuesta"))
                        .font(DMFont.regular(11.5))
                    Button(action: takeBack) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.motion)
                    .help(L10n.t("Do not send: back to the message box", "No enviar: vuelve al cuadro de mensaje"))
                    .accessibilityLabel(L10n.t("Do not send this message", "No enviar este mensaje"))
                }
                .foregroundStyle(DMTheme.textSecondary)
            }
        }
    }
}

/// Over the chat while the user reads further up: shows that something goes on below, and goes there.
struct JumpToLatestButton: View {
    enum Kind { case writing, approval, idle }
    let kind: Kind
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                switch kind {
                case .writing: WritingDots()
                case .approval: Image(systemName: "hand.raised.fill").font(.system(size: 14))
                case .idle: Image(systemName: "arrow.down").font(.system(size: 14, weight: .semibold))
                }
            }
            .foregroundStyle(DMTheme.textPrimary)
            .frame(width: 40, height: 36)
            .look { $0.key(Capsule(), fill: .clear).shadow(color: .black.opacity(0.12), radius: 6, y: 3) } classic: {
                $0.background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(DMTheme.borderStrong))
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.motion)
        .help(L10n.t("Go to the latest message", "Ir al último mensaje"))
        .accessibilityLabel(L10n.t("Go to the latest message", "Ir al último mensaje"))
        .accessibilityValue(status)
    }

    private var status: String {
        switch kind {
        case .writing: L10n.t("The model is writing below", "El modelo está escribiendo abajo")
        case .approval: L10n.t("It needs your permission", "Necesita tu permiso")
        case .idle: ""
        }
    }
}

struct WritingDots: NSViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> WritingDotsView { WritingDotsView() }
    func updateNSView(_ view: WritingDotsView, context: Context) { view.reduceMotion = reduceMotion }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WritingDotsView, context: Context) -> CGSize? { WritingDotsView.size }
}

/// Three dots that rise one after another, as in Messages. Without movement they stay still.
final class WritingDotsView: SystemAnimationView {
    static let size = CGSize(width: 20, height: 11)
    private let dots = (0..<3).map { _ in CALayer() }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for (i, dot) in dots.enumerated() {
            dot.frame = CGRect(x: CGFloat(i) * 7.5, y: 4, width: 5, height: 5)
            dot.cornerRadius = 2.5
            layer?.addSublayer(dot)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func recolor() {
        let color = NSColor(DMTheme.textPrimary).cgColor
        dots.forEach { $0.backgroundColor = color }
    }

    override func start() {
        for (i, dot) in dots.enumerated() {
            let times = [0, 0.18, 0.36, 1].map { NSNumber(value: $0) }
            let rise = CAKeyframeAnimation(keyPath: "transform.translation.y")
            rise.values = [0, -3, 0, 0]
            rise.keyTimes = times
            let light = CAKeyframeAnimation(keyPath: "opacity")
            light.values = [0.45, 1, 0.45, 0.45]
            light.keyTimes = times
            let wave = CAAnimationGroup()
            wave.animations = [rise, light]
            wave.duration = 1.2
            wave.timeOffset = 1.2 - Double(i) * 0.17
            wave.repeatCount = .infinity
            wave.isRemovedOnCompletion = false
            wave.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            dot.add(wave, forKey: "wave")
        }
    }

    override func stop() { dots.forEach { $0.removeAllAnimations() } }
}
