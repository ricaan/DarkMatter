import SwiftUI

/// Remote control from an iPhone is announced but not available yet. A public build cannot turn it on: it opens no
/// connection and creates no key. Development builds use `DARKMATTER_REMOTE=1 ./package-app.sh`.
enum RemoteFeature {
    #if DARKMATTER_REMOTE
    static let isAvailable = true
    #else
    static let isAvailable = false
    #endif

    static var comingSoon: String { L10n.t("Coming soon", "Próximamente") }
}

/// Settings > Remote Control until the iPhone app is ready: what it will do, with its controls disabled.
struct RemoteComingSoonView: View {
    private var features: [(icon: String, title: String, detail: String)] {
        [
            ("bubble.left.and.bubble.right", L10n.t("Your chats on the iPhone", "Tus chats en el iPhone"),
             L10n.t("Read, write and follow the answer as it is written.", "Lee, escribe y sigue la respuesta mientras se escribe.")),
            ("faceid", L10n.t("Approve with Face ID", "Aprueba con Face ID"),
             L10n.t("See what the agent wants to do and allow it once, or say no.", "Mira qué quiere hacer el agente y permítelo una vez, o di que no.")),
            ("pause.circle", L10n.t("Control the task", "Controla la tarea"),
             L10n.t("Pause, continue or stop from anywhere.", "Pausa, continúa o detén desde cualquier lugar.")),
            ("lock.shield", L10n.t("End-to-end encryption", "Cifrado de extremo a extremo"),
             L10n.t("The work stays on your Mac, and only the iPhones you approve can connect.", "El trabajo se queda en tu Mac y solo se conectan los iPhone que apruebes.")),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.t("Enable remote control", "Activar control remoto"))
                        .font(DMFont.medium(13.5))
                    Text(L10n.t("It will work with the DarkMatter app for iPhone, which is in development.",
                                "Funcionará con la app de DarkMatter para iPhone, que está en desarrollo."))
                        .font(DMFont.regular(12))
                }
                .foregroundStyle(DMTheme.textMuted)
                Spacer()
                Toggle(L10n.t("Enable remote control", "Activar control remoto"), isOn: .constant(false))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(true)
                    .accessibilityHint(RemoteFeature.comingSoon)
            }
            .modifier(SoonCard())

            VStack(alignment: .leading, spacing: 14) {
                ForEach(features, id: \.icon) { feature in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: feature.icon)
                            .font(.system(size: 15))
                            .frame(width: 22)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(feature.title).font(DMFont.medium(13))
                            Text(feature.detail).font(DMFont.regular(12))
                        }
                    }
                    .foregroundStyle(DMTheme.textMuted)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(SoonCard())
        }
    }
}

private struct SoonCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.border))
    }
}
