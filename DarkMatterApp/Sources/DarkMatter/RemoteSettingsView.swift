import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import DarkMatterRemoteCore
import SwiftUI

/// Visible indicator shown in the main Mac window whenever one or more iPhones are connected.
struct RemoteConnectedBadge: View {
    @ObservedObject var remote: RemoteConnection

    var body: some View {
        if remote.isEnabled && remote.connectedDeviceCount > 0 {
            let count = remote.connectedDeviceCount
            let label = count == 1
                ? L10n.t("iPhone connected", "iPhone conectado")
                : L10n.t("\(count) iPhones connected", "\(count) iPhones conectados")
            HStack(spacing: 6) {
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DMTheme.accent)
                    .accessibilityHidden(true)
                Text(label)
                    .font(DMFont.medium(11.5))
                    .foregroundStyle(DMTheme.textPrimary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(DMTheme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(DMTheme.borderStrong))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.t("Remote control status", "Estado del control remoto"))
            .accessibilityValue(label)
        }
    }
}

/// Settings > Remote Control pane on Mac.
/// Fixes #3, #8, #22, #23, #40, #41:
/// - Displays Mac Account ID with Copy button even before enabling (needed for `ALLOWED_ACCOUNTS`).
/// - Collapsible Advanced section with Relay URL field and `https://` validation.
/// - Explicitly explains that enabling remote control also enables "Keep DarkMatter open when window closes".
/// - Shows approval errors, QR expiry countdown, and "Generate New Code" button; passes exact displayed `(id, pub, sas)`.
/// - Confirms before revoking a device; offers Retry Delete and Retry Save on persistence/server errors.
struct RemoteSettingsView: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var remote: RemoteConnection
    @AppStorage(RemoteConnection.enabledKey) private var remoteEnabled = false
    @AppStorage(RemoteConnection.relayURLKey) private var relayURLString = RemoteConnection.defaultRelayURLString
    @AppStorage(KeepAliveSettings.key) private var keepAliveMenuBar = false

    @State private var accountIDText: String = ""
    @State private var accountIDError: String?
    @State private var copiedAccountID = false
    @State private var showAdvanced = false
    @State private var relayURLValidationError: String?
    @State private var approvalActionError: String?
    @State private var showDeleteConfirm = false
    @State private var deleteFeedback: String?
    @State private var pendingRevokeDevice: PairedDevice?
    @State private var nowTick = Date()

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Storage / Keychain error banner (Fix #16, #23)
            if let storageErr = remote.registry.storageErrorMessage ?? remote.router.requestStoreError ?? relayErrorText {
                rowCard {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(DMTheme.warning)
                            .accessibilityHidden(true)
                        Text(storageErr)
                            .font(DMFont.regular(12))
                            .foregroundStyle(DMTheme.textPrimary)
                        Spacer()
                        if remote.registry.needsPersistRetry && !remote.registry.isStorageCorrupted {
                            Button(L10n.t("Retry Save", "Reintentar guardar")) {
                                try? remote.registry.retryPendingPersistence()
                            }
                        }
                    }
                }
            }

            // 1. Master toggle (OFF by default) + clear disclosure of keep-alive (Fix #41).
            rowCard {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.t("Enable remote control", "Activar control remoto"))
                            .font(DMFont.medium(13.5))
                            .foregroundStyle(DMTheme.textPrimary)
                        Text(L10n.t(
                            "Control DarkMatter from your paired iPhone with end-to-end encryption. Enabling this also turns on \"Keep DarkMatter open when window closes\" in General.",
                            "Controla DarkMatter desde tu iPhone emparejado con cifrado de extremo a extremo. Al activarlo también se enciende «Mantener DarkMatter abierta al cerrar la ventana» en General."
                        ))
                        .font(DMFont.regular(12))
                        .foregroundStyle(DMTheme.textSecondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { remoteEnabled },
                        set: { newVal in
                            if newVal {
                                if validateRelayURL(relayURLString) {
                                    keepAliveMenuBar = true
                                    let ok = store.enableRemoteControl(relayURLString: relayURLString)
                                    remoteEnabled = ok
                                } else {
                                    remoteEnabled = false
                                }
                            } else {
                                remoteEnabled = false
                                remote.disable()
                            }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(DMTheme.accent)
                    .accessibilityLabel(L10n.t("Enable remote control", "Activar control remoto"))
                }
            }

            // 2. Account ID (visible even before enabling so user can configure ALLOWED_ACCOUNTS, Fix #40).
            rowCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.t("Mac Account ID", "ID de cuenta de esta Mac"))
                        .font(DMFont.medium(13))
                        .foregroundStyle(DMTheme.textPrimary)
                    Text(L10n.t(
                        "Derived from this Mac's Keychain key. Add it to ALLOWED_ACCOUNTS in Cloudflare.",
                        "Derivado de la clave del Llavero de esta Mac. Añádelo a ALLOWED_ACCOUNTS en Cloudflare."
                    ))
                    .font(DMFont.regular(11.5))
                    .foregroundStyle(DMTheme.textSecondary)

                    if let accountIDError {
                        Text(accountIDError)
                            .font(DMFont.regular(12))
                            .foregroundStyle(DMTheme.danger)
                    } else {
                        HStack(spacing: 10) {
                            Text(accountIDText.isEmpty ? "—" : accountIDText)
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(DMTheme.textPrimary)
                                .textSelection(.enabled)
                            Spacer()
                            Button(copiedAccountID ? L10n.t("Copied", "Copiado") : L10n.t("Copy", "Copiar")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(accountIDText, forType: .string)
                                copiedAccountID = true
                                Task {
                                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                                    copiedAccountID = false
                                }
                            }
                            .disabled(accountIDText.isEmpty)
                        }
                    }
                }
            }

            // 3. Connection status + Pair button.
            rowCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L10n.t("Connection status", "Estado de conexión"))
                                .font(DMFont.medium(13))
                                .foregroundStyle(DMTheme.textPrimary)
                            Text(statusText)
                                .font(DMFont.regular(12))
                                .foregroundStyle(DMTheme.textSecondary)
                        }
                        Spacer()
                        Button(L10n.t("Pair iPhone…", "Emparejar iPhone…")) {
                            approvalActionError = nil
                            _ = remote.startPairing()
                        }
                        .accentButton()
                        .disabled(!remote.isEnabled)
                    }

                    if let pairing = remote.activePairingSession {
                        Divider().overlay(DMTheme.border)
                        pairingPanel(pairing)
                    }

                    if let err = approvalActionError ?? remote.pairingErrorMessage {
                        Text(err)
                            .font(DMFont.medium(12))
                            .foregroundStyle(DMTheme.danger)
                    }
                }
            }

            // 4. Approved devices list with last connection & confirmed Revoke (Fix #41).
            rowCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.t("Paired devices", "Dispositivos emparejados"))
                        .font(DMFont.medium(13.5))
                        .foregroundStyle(DMTheme.textPrimary)

                    let devices = remote.registry.approvedDevices
                    if devices.isEmpty {
                        Text(L10n.t(
                            "No iPhones paired yet. Only devices you approve here can connect.",
                            "Todavía no hay iPhones emparejados. Solo pueden conectarse los que apruebes aquí."
                        ))
                        .font(DMFont.regular(12))
                        .foregroundStyle(DMTheme.textSecondary)
                    } else {
                        ForEach(devices) { dev in
                            HStack(spacing: 12) {
                                Image(systemName: "iphone")
                                    .font(.system(size: 16))
                                    .foregroundStyle(DMTheme.textSecondary)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(dev.name)
                                            .font(DMFont.medium(13))
                                            .foregroundStyle(DMTheme.textPrimary)
                                        if remote.connectedPeerIDs.contains(dev.id) {
                                            Text(L10n.t("Connected", "Conectado"))
                                                .font(DMFont.medium(11))
                                                .foregroundStyle(DMTheme.accent)
                                        }
                                    }
                                    Text(lastSeenLabel(dev.lastConnectedAt))
                                        .font(DMFont.regular(11.5))
                                        .foregroundStyle(DMTheme.textMuted)
                                }
                                Spacer()
                                Button(L10n.t("Revoke", "Revocar"), role: .destructive) {
                                    pendingRevokeDevice = dev
                                }
                                .accessibilityLabel(L10n.t("Revoke \(dev.name)", "Revocar \(dev.name)"))
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }

            // 5. Advanced: Relay URL with https:// validation (Fix #40).
            rowCard {
                DisclosureGroup(isExpanded: $showAdvanced) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.t("Relay server URL (https://)", "URL del servidor intermediario (https://)"))
                            .font(DMFont.regular(12))
                            .foregroundStyle(DMTheme.textSecondary)
                        HStack(spacing: 8) {
                            TextField(RemoteConnection.defaultRelayURLString, text: $relayURLString)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: relayURLString) { _, val in
                                    _ = validateRelayURL(val)
                                }
                            Button(L10n.t("Apply", "Aplicar")) {
                                if validateRelayURL(relayURLString) && remote.isEnabled {
                                    _ = store.enableRemoteControl(relayURLString: relayURLString)
                                }
                            }
                            .disabled(relayURLValidationError != nil)
                        }
                        if let relayURLValidationError {
                            Text(relayURLValidationError)
                                .font(DMFont.regular(11.5))
                                .foregroundStyle(DMTheme.danger)
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    Text(L10n.t("Advanced", "Avanzado"))
                        .font(DMFont.medium(13))
                        .foregroundStyle(DMTheme.textPrimary)
                }
            }

            // 6. Phase 6: Delete all Worker data from Mac + Retry on failure (Fix #22).
            rowCard {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.t("Relay server data", "Datos en el servidor intermediario"))
                            .font(DMFont.medium(13))
                            .foregroundStyle(DMTheme.textPrimary)
                        Text(L10n.t(
                            "Removes device metadata and closes all connections on the Worker. Chats stay on this Mac.",
                            "Borra los metadatos de dispositivos y cierra todas las conexiones en el Worker. Tus chats siguen en esta Mac."
                        ))
                        .font(DMFont.regular(12))
                        .foregroundStyle(DMTheme.textSecondary)
                        if let deleteFeedback {
                            Text(deleteFeedback)
                                .font(DMFont.medium(11.5))
                                .foregroundStyle(remote.deleteRetryNeeded ? DMTheme.danger : DMTheme.accent)
                        }
                    }
                    Spacer()
                    if remote.deleteRetryNeeded {
                        Button(L10n.t("Retry Delete", "Reintentar borrado"), role: .destructive) {
                            runDeleteWorkerData()
                        }
                    } else {
                        Button(L10n.t("Delete Server Data…", "Borrar datos del servidor…"), role: .destructive) {
                            showDeleteConfirm = true
                        }
                    }
                }
            }
        }
        .onAppear {
            loadAccountID()
        }
        .onReceive(timer) { t in
            if remote.activePairingSession != nil { nowTick = t }
        }
        .alert(
            L10n.t("Revoke this iPhone?", "¿Revocar este iPhone?"),
            isPresented: Binding(
                get: { pendingRevokeDevice != nil },
                set: { if !$0 { pendingRevokeDevice = nil } }
            ),
            presenting: pendingRevokeDevice
        ) { dev in
            Button(L10n.t("Cancel", "Cancelar"), role: .cancel) { pendingRevokeDevice = nil }
            Button(L10n.t("Revoke", "Revocar"), role: .destructive) {
                _ = remote.revokeDevice(dev.id)
                pendingRevokeDevice = nil
            }
        } message: { dev in
            Text(L10n.t(
                "\(dev.name) will be disconnected immediately and will not be able to reconnect without pairing again.",
                "\(dev.name) se desconectará al instante y no podrá volver a entrar sin emparejarse de nuevo."
            ))
        }
        .alert(
            L10n.t("Delete all relay server data?", "¿Borrar todos los datos del servidor?"),
            isPresented: $showDeleteConfirm
        ) {
            Button(L10n.t("Cancel", "Cancelar"), role: .cancel) {}
            Button(L10n.t("Delete", "Borrar"), role: .destructive) {
                runDeleteWorkerData()
            }
        } message: {
            Text(L10n.t(
                "This disconnects all iPhones and deletes your relay metadata. Your chats on this Mac are never deleted.",
                "Esto desconecta todos los iPhones y borra tus metadatos en el intermediario. Tus chats en esta Mac no se borran."
            ))
        }
    }

    /// The relay's own codes ("recipientOffline", "rateLimited") are handled by the connection and mean nothing here.
    private var relayErrorText: String? {
        guard let error = remote.lastRelayError, error.contains(" ") else { return nil }
        return error
    }

    private func loadAccountID() {
        switch store.loadOrCreateRemoteAccountID() {
        case .success(let id):
            accountIDText = id
            accountIDError = nil
        case .failure:
            accountIDError = L10n.t(
                "Could not load Mac identity from Keychain.",
                "No se pudo cargar la identidad de la Mac desde el Llavero."
            )
        }
    }

    private func runDeleteWorkerData() {
        Task {
            let ok = await remote.deleteAllWorkerData()
            remoteEnabled = false
            deleteFeedback = ok
                ? L10n.t("Server data deleted and remote control turned off.", "Datos del servidor borrados y control remoto apagado.")
                : L10n.t("Could not reach the server. Remote control is now off; you can retry deletion.", "No se pudo contactar al servidor. El control remoto quedó apagado; puedes reintentar el borrado.")
        }
    }

    @discardableResult
    private func validateRelayURL(_ raw: String) -> Bool {
        do {
            _ = try RemoteRelayURL.httpBaseURL(from: raw)
            relayURLValidationError = nil
            return true
        } catch {
            relayURLValidationError = L10n.t(
                "Use a valid https:// URL (http://localhost only in Debug).",
                "Usa una URL https:// válida (http://localhost solo en Debug)."
            )
            return false
        }
    }

    @ViewBuilder
    private func pairingPanel(_ pairing: RemotePairing.MacPairingSession) -> some View {
        let remaining = Int(max(0, pairing.expiresAt.timeIntervalSince(nowTick)))
        let expired = remaining == 0 || pairing.isExpired(now: nowTick)

        HStack(alignment: .top, spacing: 18) {
            if !expired, let qrImage = Self.makeQRCode(for: pairing.qrPayload) {
                Image(nsImage: qrImage)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 148, height: 148)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityLabel(L10n.t("Pairing QR code, expires in \(remaining) seconds", "Código QR de emparejamiento, caduca en \(remaining) segundos"))
            }
            VStack(alignment: .leading, spacing: 8) {
                if expired {
                    Text(L10n.t("This QR code expired.", "Este código QR caducó."))
                        .font(DMFont.medium(13))
                        .foregroundStyle(DMTheme.danger)
                    HStack(spacing: 10) {
                        Button(L10n.t("Generate New Code", "Generar otro código")) {
                            approvalActionError = nil
                            _ = remote.startPairing()
                        }
                        .accentButton()
                        Button(L10n.t("Cancel", "Cancelar")) {
                            remote.cancelPairing()
                        }
                    }
                } else {
                    Text(L10n.t("Scan with DarkMatter Remote on your iPhone", "Escanea con DarkMatter Remote en tu iPhone"))
                        .font(DMFont.medium(13))
                        .foregroundStyle(DMTheme.textPrimary)
                    let mins = remaining / 60
                    let secs = remaining % 60
                    Text(L10n.t(
                        String(format: "One-time code — expires in %d:%02d.", mins, secs),
                        String(format: "Código de un solo uso — caduca en %d:%02d.", mins, secs)
                    ))
                    .font(DMFont.regular(12))
                    .foregroundStyle(DMTheme.textSecondary)

                    if let req = remote.pendingPairingRequest, let sas = remote.pendingPairingSAS {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.t("Confirm code on \(req.iosDeviceName):", "Confirma el código en \(req.iosDeviceName):"))
                                .font(DMFont.medium(12.5))
                                .foregroundStyle(DMTheme.textPrimary)
                            Text(sas)
                                .font(.system(size: 24, weight: .bold, design: .monospaced))
                                .foregroundStyle(DMTheme.accent)
                                .accessibilityLabel(L10n.t("Verification code \(sas)", "Código de verificación \(sas)"))
                            HStack(spacing: 10) {
                                Button(L10n.t("Approve iPhone", "Aprobar iPhone")) {
                                    approvalActionError = nil
                                    Task {
                                        do {
                                            _ = try await remote.approvePendingPairing(
                                                expectedDeviceID: req.iosDeviceID,
                                                expectedIdentityPubBase64: req.iosIdentityPubBase64,
                                                expectedSAS: sas
                                            )
                                        } catch {
                                            approvalActionError = L10n.t(
                                                "Could not approve iPhone: \(error.localizedDescription)",
                                                "No se pudo aprobar el iPhone: \(error.localizedDescription)"
                                            )
                                        }
                                    }
                                }
                                .accentButton()
                                Button(L10n.t("Reject", "Rechazar"), role: .cancel) {
                                    remote.rejectPendingPairing()
                                }
                            }
                        }
                        .padding(10)
                        .background(DMTheme.canvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        HStack(spacing: 10) {
                            Button(L10n.t("Generate New Code", "Generar otro código")) {
                                approvalActionError = nil
                                _ = remote.startPairing()
                            }
                            Button(L10n.t("Cancel", "Cancelar")) {
                                remote.cancelPairing()
                            }
                        }
                    }
                }
            }
            Spacer()
        }
    }

    private var statusText: String {
        switch remote.state {
        case .disabled:
            return L10n.t("Off", "Apagado")
        case .missingIdentity:
            return L10n.t("Missing device identity in Keychain", "Falta la identidad del dispositivo en el Llavero")
        case .storageCorrupted:
            return L10n.t("Remote storage corrupted; connections blocked", "Almacenamiento remoto dañado; conexiones bloqueadas")
        case .connecting:
            return L10n.t("Connecting to relay…", "Conectando con el intermediario…")
        case .relayConnected:
            return remote.connectedDeviceCount > 0
                ? L10n.t("Relay connected — \(remote.connectedDeviceCount) iPhone(s) active", "Conectado al intermediario — \(remote.connectedDeviceCount) iPhone(s) activo(s)")
                : L10n.t("Connected to relay — waiting for iPhones", "Conectado al intermediario — esperando iPhones")
        case .reconnecting(let attempt):
            return L10n.t("Reconnecting (attempt \(attempt + 1))…", "Reconectando (intento \(attempt + 1))…")
        }
    }

    private func lastSeenLabel(_ date: Date?) -> String {
        guard let date else {
            return L10n.t("Never connected", "Nunca conectado")
        }
        let fmt = RelativeDateTimeFormatter()
        fmt.locale = L10n.locale
        let rel = fmt.localizedString(for: date, relativeTo: Date())
        return L10n.t("Last connected \(rel)", "Última conexión \(rel)")
    }

    @ViewBuilder
    private func rowCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DMTheme.border))
    }

    static func makeQRCode(for payload: PairingQRPayload) -> NSImage? {
        guard let data = try? JSONEncoder().encode(payload) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let ctx = CIContext()
        guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: 240, height: 240))
    }
}
