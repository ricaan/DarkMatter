import CryptoKit
import Foundation
import Security

// MARK: - Secure Channel Seam

/// End-to-end authenticated channel seam.
/// Production code uses `CryptoKitSecureChannel` established via `RemoteHandshake`.
public protocol SecureChannel: Sendable {
    var sessionID: Data { get }
    var localDeviceID: String { get }
    var peerDeviceID: String { get }
    func sealEnvelope(_ plaintext: Data) throws -> RemoteEnvelope
    func openEnvelope(_ envelope: RemoteEnvelope) throws -> Data
}

public enum RemoteCryptoError: Error, Equatable, Sendable {
    case invalidKeyData
    case invalidSignature
    case invalidPairingProof
    case pairingExpired
    case pairingAlreadyUsed
    case pairingRequestAlreadyPending
    case pairingConfirmationMismatch
    case invalidIdentifier(String)
    case invalidRelayURL(String)
    case accountIDMismatch
    case deviceRevoked
    case deviceNotApproved
    case deviceKeyConflict
    case storageCorrupted(String)
    case storageWriteFailed(String)
    case headerMismatch
    case counterReplayOrOutOfOrder(received: UInt64, lastAccepted: UInt64)
    case decryptionFailed
    case messageTooLarge
    case keychainFailure(OSStatus)
}

// MARK: - Identifier & Relay URL Validation

public enum RemoteIdentifiers {
    public static let maxDeviceIDLength = 64
    public static let maxDeviceNameLength = 64

    /// Validates a device ID: 1...64 ASCII characters in `[A-Za-z0-9._-]`.
    public static func isValidDeviceID(_ id: String) -> Bool {
        guard !id.isEmpty, id.utf8.count <= maxDeviceIDLength else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 0x30 && scalar.value <= 0x39) || // 0-9
            (scalar.value >= 0x41 && scalar.value <= 0x5A) || // A-Z
            (scalar.value >= 0x61 && scalar.value <= 0x7A) || // a-z
            scalar == "." || scalar == "_" || scalar == "-"
        }
    }

    /// Sanitizes and validates a human-readable device name: trimmed, no control chars, 1...64 chars.
    public static func sanitizeDeviceName(_ raw: String) -> String {
        let filtered = raw.unicodeScalars.filter { scalar in
            !CharacterSet.controlCharacters.contains(scalar) && scalar.value != 0x7F
        }
        let cleaned = String(String.UnicodeScalarView(filtered))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return "iPhone" }
        if cleaned.count <= maxDeviceNameLength { return cleaned }
        return String(cleaned.prefix(maxDeviceNameLength))
    }

    public static func isValidDeviceName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= maxDeviceNameLength, name.utf8.count <= maxDeviceNameLength * 4 else {
            return false
        }
        let hasControl = name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || $0.value == 0x7F }
        return !hasControl && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Appends a 4-byte big-endian length prefix followed by `data` (prevents concatenation ambiguity).
    public static func appendLengthPrefixed(_ data: Data, to buffer: inout Data) {
        var len = UInt32(data.count).bigEndian
        withUnsafeBytes(of: &len) { buffer.append(contentsOf: $0) }
        buffer.append(data)
    }
}

public enum RemoteRelayURL {
    public static var defaultAllowInsecureLocalhost: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    public static func isLocalhostHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        return lower == "localhost" || lower == "127.0.0.1" || lower == "::1" || lower == "[::1]"
    }

    /// Normalizes a relay URL (`https://...` or `wss://...`, or `http://`/`ws://` ONLY for localhost when allowed)
    /// into an HTTP(S) base URL using `URLComponents` (preserving base path, stripping only a trailing `/ws` segment).
    public static func httpBaseURL(
        from raw: String,
        allowInsecureLocalhost: Bool = defaultAllowInsecureLocalhost
    ) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              let host = comps.host, !host.isEmpty else {
            throw RemoteCryptoError.invalidRelayURL("Malformed relay URL")
        }
        switch scheme {
        case "https", "wss":
            comps.scheme = "https"
        case "http", "ws":
            guard allowInsecureLocalhost && isLocalhostHost(host) else {
                throw RemoteCryptoError.invalidRelayURL("Only wss:// / https:// relay URLs are allowed")
            }
            comps.scheme = "http"
        default:
            throw RemoteCryptoError.invalidRelayURL("Unsupported relay scheme '\(scheme)'")
        }
        // Strip only a trailing `/ws` path segment, never touching hostnames like `ws.example.com`.
        var path = comps.path
        if path.hasSuffix("/ws") {
            path.removeLast(3)
        } else if path.hasSuffix("/ws/") {
            path.removeLast(4)
        }
        while path.hasSuffix("/") { path.removeLast() }
        comps.path = path
        comps.query = nil
        comps.fragment = nil
        guard let url = comps.url else {
            throw RemoteCryptoError.invalidRelayURL("Unable to construct normalized relay URL")
        }
        return url
    }

    /// Builds the `/ws` WebSocket URL from a normalized HTTP(S) base URL using `URLComponents`.
    public static func webSocketURL(
        fromHTTPBase baseURL: URL,
        allowInsecureLocalhost: Bool = defaultAllowInsecureLocalhost
    ) throws -> URL {
        let normalized = try httpBaseURL(from: baseURL.absoluteString, allowInsecureLocalhost: allowInsecureLocalhost)
        guard var comps = URLComponents(url: normalized, resolvingAgainstBaseURL: false) else {
            throw RemoteCryptoError.invalidRelayURL("Malformed base URL")
        }
        comps.scheme = (normalized.scheme?.lowercased() == "http") ? "ws" : "wss"
        let basePath = comps.path.hasSuffix("/") ? String(comps.path.dropLast()) : comps.path
        comps.path = basePath + "/ws"
        guard let url = comps.url else {
            throw RemoteCryptoError.invalidRelayURL("Unable to construct WebSocket URL")
        }
        return url
    }
}

// MARK: - Device Identity & Keychain Storage (Non-Synced, ThisDeviceOnly)

public struct DeviceIdentity: Sendable {
    public let deviceID: String
    public let signingPrivateKey: Curve25519.Signing.PrivateKey

    public var publicKeyData: Data { signingPrivateKey.publicKey.rawRepresentation }
    public var publicKeyBase64: String { publicKeyData.base64EncodedString() }

    public init(deviceID: String, signingPrivateKey: Curve25519.Signing.PrivateKey = Curve25519.Signing.PrivateKey()) {
        self.deviceID = deviceID
        self.signingPrivateKey = signingPrivateKey
    }

    public init(deviceID: String, privateKeyRawRepresentation: Data) throws {
        do {
            self.signingPrivateKey = try Curve25519.Signing.PrivateKey(rawRepresentation: privateKeyRawRepresentation)
        } catch {
            throw RemoteCryptoError.invalidKeyData
        }
        self.deviceID = deviceID
    }

    /// Deterministic Account ID derived strictly from the Mac's Ed25519 identity public key.
    public static func accountID(fromMacPublicKey publicKey: Data) -> String {
        var input = Data("darkmatter-account-v1:".utf8)
        input.append(publicKey)
        let digest = SHA256.hash(data: input)
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    public func sign(_ data: Data) throws -> Data {
        try signingPrivateKey.signature(for: data)
    }

    public static func verify(signature: Data, for data: Data, publicKeyData: Data) -> Bool {
        guard let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData) else {
            return false
        }
        return pub.isValidSignature(signature, for: data)
    }

    /// Canonical payload signed by a device to authenticate a Worker WebSocket upgrade.
    public static func workerAuthMessage(
        accountID: String,
        deviceID: String,
        role: String,
        nonce: String,
        timestamp: Int64
    ) -> Data {
        let canonical = "darkmatter-auth-v1\n\(accountID)\n\(deviceID)\n\(role)\n\(nonce)\n\(timestamp)"
        return Data(canonical.utf8)
    }
}

/// Stores Ed25519 identity private keys exclusively in the macOS/iOS Keychain with
/// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (never synced to iCloud, never in files/logs).
public enum KeychainIdentityStore {
    private static let service = "com.andersslabs.darkmatter.remote.identity"

    public static func loadOrCreate(accountKey: String, deviceIDPrefix: String) throws -> DeviceIdentity {
        if let existing = try load(accountKey: accountKey) {
            return existing
        }
        let id = "\(deviceIDPrefix)-\(UUID().uuidString.prefix(12).lowercased())"
        let created = DeviceIdentity(deviceID: id)
        try save(created, accountKey: accountKey)
        return created
    }

    public static func load(accountKey: String) throws -> DeviceIdentity? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let blob = result as? Data else {
            throw RemoteCryptoError.keychainFailure(status)
        }
        struct StoredBlob: Codable { let deviceID: String; let rawKey: Data }
        guard let decoded = try? JSONDecoder().decode(StoredBlob.self, from: blob) else {
            throw RemoteCryptoError.invalidKeyData
        }
        return try DeviceIdentity(deviceID: decoded.deviceID, privateKeyRawRepresentation: decoded.rawKey)
    }

    public static func save(_ identity: DeviceIdentity, accountKey: String) throws {
        struct StoredBlob: Codable { let deviceID: String; let rawKey: Data }
        let blob = try JSONEncoder().encode(StoredBlob(deviceID: identity.deviceID, rawKey: identity.signingPrivateKey.rawRepresentation))

        // Fix #16: Update existing item in-place first so we NEVER delete the current identity
        // before the new one is safely persisted.
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey
        ]
        let updateAttrs: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrSynchronizable as String: false,
            kSecValueData as String: blob
        ]
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, updateAttrs as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus != errSecItemNotFound {
            throw RemoteCryptoError.keychainFailure(updateStatus)
        }

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrSynchronizable as String: false,
            kSecValueData as String: blob
        ]
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw RemoteCryptoError.keychainFailure(addStatus)
        }
    }

    /// Generates a fresh deviceID and Ed25519 identity and atomically replaces the stored Keychain item.
    /// Used after unpairing or revocation so the iPhone can re-pair with a clean identity.
    public static func rotateIdentity(accountKey: String, deviceIDPrefix: String) throws -> DeviceIdentity {
        let id = "\(deviceIDPrefix)-\(UUID().uuidString.prefix(12).lowercased())"
        let created = DeviceIdentity(deviceID: id)
        try save(created, accountKey: accountKey)
        return created
    }

    public static func delete(accountKey: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Authenticated Ephemeral Handshake (X25519 + Ed25519 + HKDF-SHA256)

public struct HandshakeClientHello: Codable, Equatable, Sendable {
    public let v: Int
    public let iosDeviceID: String
    public let iosEphemeralPub: Data
    public let iosNonce: Data

    public init(v: Int = RemoteProtocol.currentVersion, iosDeviceID: String, iosEphemeralPub: Data, iosNonce: Data) {
        self.v = v
        self.iosDeviceID = iosDeviceID
        self.iosEphemeralPub = iosEphemeralPub
        self.iosNonce = iosNonce
    }
}

public struct HandshakeServerHello: Codable, Equatable, Sendable {
    public let v: Int
    public let macDeviceID: String
    public let macEphemeralPub: Data
    public let macNonce: Data
    public let macSignature: Data

    public init(v: Int = RemoteProtocol.currentVersion, macDeviceID: String, macEphemeralPub: Data, macNonce: Data, macSignature: Data) {
        self.v = v
        self.macDeviceID = macDeviceID
        self.macEphemeralPub = macEphemeralPub
        self.macNonce = macNonce
        self.macSignature = macSignature
    }
}

public struct HandshakeClientFinish: Codable, Equatable, Sendable {
    public let v: Int
    public let iosSignature: Data

    public init(v: Int = RemoteProtocol.currentVersion, iosSignature: Data) {
        self.v = v
        self.iosSignature = iosSignature
    }
}

public enum RemoteHandshake {
    public static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
        return Data(bytes)
    }

    private static func appendLengthPrefixed(_ str: String, to data: inout Data) {
        let utf8 = Data(str.utf8)
        var len = UInt32(utf8.count).bigEndian
        withUnsafeBytes(of: &len) { data.append(contentsOf: $0) }
        data.append(utf8)
    }

    /// Canonical SHA-256 transcript binding protocol version, account, both identities,
    /// both ephemeral X25519 keys, and both 32-byte nonces.
    public static func transcriptHash(
        protocolVersion: Int = RemoteProtocol.currentVersion,
        accountID: String,
        macDeviceID: String,
        iosDeviceID: String,
        macIdentityPub: Data,
        iosIdentityPub: Data,
        macEphemeralPub: Data,
        iosEphemeralPub: Data,
        macNonce: Data,
        iosNonce: Data
    ) -> Data {
        var buf = Data("darkmatter-handshake-v1".utf8)
        var ver = UInt32(protocolVersion).bigEndian
        withUnsafeBytes(of: &ver) { buf.append(contentsOf: $0) }
        appendLengthPrefixed(accountID, to: &buf)
        appendLengthPrefixed(macDeviceID, to: &buf)
        appendLengthPrefixed(iosDeviceID, to: &buf)
        buf.append(macIdentityPub)
        buf.append(iosIdentityPub)
        buf.append(macEphemeralPub)
        buf.append(iosEphemeralPub)
        buf.append(macNonce)
        buf.append(iosNonce)
        return Data(SHA256.hash(data: buf))
    }

    public struct DerivedSessionKeys: Sendable {
        public let macToIosKey: SymmetricKey
        public let iosToMacKey: SymmetricKey
        public let sessionID: Data
    }

    /// Derives independent directional ChaChaPoly keys and a 16-byte sessionID using HKDF-SHA256.
    public static func deriveKeys(
        localEphemeralPrivate: Curve25519.KeyAgreement.PrivateKey,
        peerEphemeralPublicData: Data,
        transcript: Data
    ) throws -> DerivedSessionKeys {
        let peerPub: Curve25519.KeyAgreement.PublicKey
        do {
            peerPub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerEphemeralPublicData)
        } catch {
            throw RemoteCryptoError.invalidKeyData
        }
        let shared = try localEphemeralPrivate.sharedSecretFromKeyAgreement(with: peerPub)
        let macToIos = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: transcript,
            sharedInfo: Data("dm-v1-mac-to-ios".utf8),
            outputByteCount: 32
        )
        let iosToMac = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: transcript,
            sharedInfo: Data("dm-v1-ios-to-mac".utf8),
            outputByteCount: 32
        )
        let sidKey = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: transcript,
            sharedInfo: Data("dm-v1-session-id".utf8),
            outputByteCount: 16
        )
        let sid = sidKey.withUnsafeBytes { Data($0) }
        return DerivedSessionKeys(macToIosKey: macToIos, iosToMacKey: iosToMac, sessionID: sid)
    }

    // MARK: - Stateful Handshake Drivers

    public final class ClientDriver {
        public let accountID: String
        public let iosIdentity: DeviceIdentity
        public let expectedMacDeviceID: String
        public let expectedMacIdentityPub: Data
        private let ephemeral: Curve25519.KeyAgreement.PrivateKey
        private let nonce: Data

        public init(
            accountID: String,
            iosIdentity: DeviceIdentity,
            expectedMacDeviceID: String,
            expectedMacIdentityPub: Data
        ) {
            self.accountID = accountID
            self.iosIdentity = iosIdentity
            self.expectedMacDeviceID = expectedMacDeviceID
            self.expectedMacIdentityPub = expectedMacIdentityPub
            self.ephemeral = Curve25519.KeyAgreement.PrivateKey()
            self.nonce = RemoteHandshake.randomBytes(32)
        }

        public func makeClientHello() -> HandshakeClientHello {
            HandshakeClientHello(
                iosDeviceID: iosIdentity.deviceID,
                iosEphemeralPub: ephemeral.publicKey.rawRepresentation,
                iosNonce: nonce
            )
        }

        public func processServerHello(_ hello: HandshakeServerHello) throws -> (HandshakeClientFinish, CryptoKitSecureChannel) {
            guard hello.v == RemoteProtocol.currentVersion,
                  hello.macDeviceID == expectedMacDeviceID,
                  hello.macNonce.count == 32 else {
                throw RemoteCryptoError.headerMismatch
            }
            let transcript = RemoteHandshake.transcriptHash(
                accountID: accountID,
                macDeviceID: expectedMacDeviceID,
                iosDeviceID: iosIdentity.deviceID,
                macIdentityPub: expectedMacIdentityPub,
                iosIdentityPub: iosIdentity.publicKeyData,
                macEphemeralPub: hello.macEphemeralPub,
                iosEphemeralPub: ephemeral.publicKey.rawRepresentation,
                macNonce: hello.macNonce,
                iosNonce: nonce
            )
            guard DeviceIdentity.verify(signature: hello.macSignature, for: transcript, publicKeyData: expectedMacIdentityPub) else {
                throw RemoteCryptoError.invalidSignature
            }
            let keys = try RemoteHandshake.deriveKeys(
                localEphemeralPrivate: ephemeral,
                peerEphemeralPublicData: hello.macEphemeralPub,
                transcript: transcript
            )
            let iosSig = try iosIdentity.sign(transcript)
            let channel = CryptoKitSecureChannel(
                role: .iphone,
                localDeviceID: iosIdentity.deviceID,
                peerDeviceID: expectedMacDeviceID,
                sendKey: keys.iosToMacKey,
                receiveKey: keys.macToIosKey,
                sessionID: keys.sessionID
            )
            return (HandshakeClientFinish(iosSignature: iosSig), channel)
        }
    }

    public final class ServerDriver {
        public let accountID: String
        public let macIdentity: DeviceIdentity
        public let expectedIosDeviceID: String
        public let expectedIosIdentityPub: Data
        private let ephemeral: Curve25519.KeyAgreement.PrivateKey
        private let nonce: Data
        private var transcript: Data?
        private var peerEphemeralPub: Data?

        public init(
            accountID: String,
            macIdentity: DeviceIdentity,
            expectedIosDeviceID: String,
            expectedIosIdentityPub: Data
        ) {
            self.accountID = accountID
            self.macIdentity = macIdentity
            self.expectedIosDeviceID = expectedIosDeviceID
            self.expectedIosIdentityPub = expectedIosIdentityPub
            self.ephemeral = Curve25519.KeyAgreement.PrivateKey()
            self.nonce = RemoteHandshake.randomBytes(32)
        }

        public func processClientHello(_ hello: HandshakeClientHello) throws -> HandshakeServerHello {
            guard hello.v == RemoteProtocol.currentVersion,
                  hello.iosDeviceID == expectedIosDeviceID,
                  hello.iosNonce.count == 32 else {
                throw RemoteCryptoError.headerMismatch
            }
            let t = RemoteHandshake.transcriptHash(
                accountID: accountID,
                macDeviceID: macIdentity.deviceID,
                iosDeviceID: expectedIosDeviceID,
                macIdentityPub: macIdentity.publicKeyData,
                iosIdentityPub: expectedIosIdentityPub,
                macEphemeralPub: ephemeral.publicKey.rawRepresentation,
                iosEphemeralPub: hello.iosEphemeralPub,
                macNonce: nonce,
                iosNonce: hello.iosNonce
            )
            self.transcript = t
            self.peerEphemeralPub = hello.iosEphemeralPub
            let macSig = try macIdentity.sign(t)
            return HandshakeServerHello(
                macDeviceID: macIdentity.deviceID,
                macEphemeralPub: ephemeral.publicKey.rawRepresentation,
                macNonce: nonce,
                macSignature: macSig
            )
        }

        public func processClientFinish(_ finish: HandshakeClientFinish) throws -> CryptoKitSecureChannel {
            guard finish.v == RemoteProtocol.currentVersion,
                  let t = transcript,
                  let peerEph = peerEphemeralPub else {
                throw RemoteCryptoError.headerMismatch
            }
            guard DeviceIdentity.verify(signature: finish.iosSignature, for: t, publicKeyData: expectedIosIdentityPub) else {
                throw RemoteCryptoError.invalidSignature
            }
            let keys = try RemoteHandshake.deriveKeys(
                localEphemeralPrivate: ephemeral,
                peerEphemeralPublicData: peerEph,
                transcript: t
            )
            return CryptoKitSecureChannel(
                role: .mac,
                localDeviceID: macIdentity.deviceID,
                peerDeviceID: expectedIosDeviceID,
                sendKey: keys.macToIosKey,
                receiveKey: keys.iosToMacKey,
                sessionID: keys.sessionID
            )
        }
    }
}

// MARK: - Authenticated ChaChaPoly Transport Channel (Strict Counters + Header AAD)

public final class CryptoKitSecureChannel: SecureChannel, @unchecked Sendable {
    public enum Role: Sendable {
        case mac
        case iphone
    }

    public let sessionID: Data
    public let localDeviceID: String
    public let peerDeviceID: String

    private let sendDirectionByte: UInt8
    private let recvDirectionByte: UInt8
    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey

    private let lock = NSLock()
    private var sendCounter: UInt64 = 0
    private var lastReceivedCounter: UInt64 = 0

    public init(
        role: Role,
        localDeviceID: String,
        peerDeviceID: String,
        sendKey: SymmetricKey,
        receiveKey: SymmetricKey,
        sessionID: Data
    ) {
        self.localDeviceID = localDeviceID
        self.peerDeviceID = peerDeviceID
        self.sendKey = sendKey
        self.receiveKey = receiveKey
        self.sessionID = sessionID
        self.sendDirectionByte = (role == .mac) ? 0x01 : 0x02
        self.recvDirectionByte = (role == .mac) ? 0x02 : 0x01
    }

    private static func makeNonce(directionByte: UInt8, counter: UInt64) throws -> ChaChaPoly.Nonce {
        var bytes = Data([directionByte, 0x00, 0x00, 0x00])
        var be = counter.bigEndian
        withUnsafeBytes(of: &be) { bytes.append(contentsOf: $0) }
        return try ChaChaPoly.Nonce(data: bytes)
    }

    private func makeAAD(v: Int, from: String, to: String, counter: UInt64) -> Data {
        var aad = Data()
        var ver = UInt32(v).bigEndian
        withUnsafeBytes(of: &ver) { aad.append(contentsOf: $0) }
        let fromData = Data(from.utf8)
        var fromLen = UInt32(fromData.count).bigEndian
        withUnsafeBytes(of: &fromLen) { aad.append(contentsOf: $0) }
        aad.append(fromData)
        let toData = Data(to.utf8)
        var toLen = UInt32(toData.count).bigEndian
        withUnsafeBytes(of: &toLen) { aad.append(contentsOf: $0) }
        aad.append(toData)
        var cnt = counter.bigEndian
        withUnsafeBytes(of: &cnt) { aad.append(contentsOf: $0) }
        aad.append(sessionID)
        return aad
    }

    public func sealEnvelope(_ plaintext: Data) throws -> RemoteEnvelope {
        guard plaintext.count <= RemoteProtocol.maxPlaintextBytes else {
            throw RemoteCryptoError.messageTooLarge
        }
        lock.lock()
        sendCounter += 1
        let counter = sendCounter
        lock.unlock()

        let nonce = try Self.makeNonce(directionByte: sendDirectionByte, counter: counter)
        let aad = makeAAD(v: RemoteProtocol.currentVersion, from: localDeviceID, to: peerDeviceID, counter: counter)
        let sealed = try ChaChaPoly.seal(plaintext, using: sendKey, nonce: nonce, authenticating: aad)
        let env = RemoteEnvelope(
            v: RemoteProtocol.currentVersion,
            from: localDeviceID,
            to: peerDeviceID,
            counter: counter,
            payload: sealed.combined.base64EncodedString()
        )
        // Verify final encoded size strictly <= 256 KiB.
        _ = try env.encodeValidated()
        return env
    }

    public func openEnvelope(_ envelope: RemoteEnvelope) throws -> Data {
        guard envelope.v == RemoteProtocol.currentVersion,
              envelope.from == peerDeviceID,
              envelope.to == localDeviceID else {
            throw RemoteCryptoError.headerMismatch
        }
        lock.lock()
        let last = lastReceivedCounter
        lock.unlock()

        guard envelope.counter > last else {
            throw RemoteCryptoError.counterReplayOrOutOfOrder(received: envelope.counter, lastAccepted: last)
        }
        guard let combined = Data(base64Encoded: envelope.payload),
              let box = try? ChaChaPoly.SealedBox(combined: combined) else {
            throw RemoteCryptoError.decryptionFailed
        }
        let expectedNonce = try Self.makeNonce(directionByte: recvDirectionByte, counter: envelope.counter)
        guard Data(box.nonce) == Data(expectedNonce) else {
            throw RemoteCryptoError.decryptionFailed
        }
        let aad = makeAAD(v: envelope.v, from: envelope.from, to: envelope.to, counter: envelope.counter)
        let plaintext: Data
        do {
            plaintext = try ChaChaPoly.open(box, using: receiveKey, authenticating: aad)
        } catch {
            throw RemoteCryptoError.decryptionFailed
        }

        lock.lock()
        if envelope.counter <= lastReceivedCounter {
            lock.unlock()
            throw RemoteCryptoError.counterReplayOrOutOfOrder(received: envelope.counter, lastAccepted: lastReceivedCounter)
        }
        lastReceivedCounter = envelope.counter
        lock.unlock()
        return plaintext
    }
}

// MARK: - Pairing (5-Min One-Time Secret + QR + 6-Digit SAS + Explicit Mac Approval)

public struct PairingQRPayload: Codable, Equatable, Sendable {
    public let v: Int
    public let relayURL: String
    public let accountID: String
    public let macDeviceID: String
    public let macIdentityPubBase64: String
    public let pairingSecretBase64: String
    public let expiresAtEpoch: Int64

    public init(
        v: Int = RemoteProtocol.currentVersion,
        relayURL: String,
        accountID: String,
        macDeviceID: String,
        macIdentityPubBase64: String,
        pairingSecretBase64: String,
        expiresAtEpoch: Int64
    ) {
        self.v = v
        self.relayURL = relayURL
        self.accountID = accountID
        self.macDeviceID = macDeviceID
        self.macIdentityPubBase64 = macIdentityPubBase64
        self.pairingSecretBase64 = pairingSecretBase64
        self.expiresAtEpoch = expiresAtEpoch
    }
}

public struct PairingRequest: Codable, Equatable, Sendable {
    public let v: Int
    public let iosDeviceID: String
    public let iosDeviceName: String
    public let iosIdentityPubBase64: String
    public let hmacProofBase64: String

    public init(
        v: Int = RemoteProtocol.currentVersion,
        iosDeviceID: String,
        iosDeviceName: String,
        iosIdentityPubBase64: String,
        hmacProofBase64: String
    ) {
        self.v = v
        self.iosDeviceID = iosDeviceID
        self.iosDeviceName = iosDeviceName
        self.iosIdentityPubBase64 = iosIdentityPubBase64
        self.hmacProofBase64 = hmacProofBase64
    }
}

public struct PairingResult: Codable, Equatable, Sendable {
    public let v: Int
    public let iosDeviceID: String
    public let iosIdentityPubBase64: String
    public let approved: Bool
    public let reason: String?
    public let hmacBase64: String

    public init(
        v: Int = RemoteProtocol.currentVersion,
        iosDeviceID: String,
        iosIdentityPubBase64: String,
        approved: Bool,
        reason: String? = nil,
        hmacBase64: String
    ) {
        self.v = v
        self.iosDeviceID = iosDeviceID
        self.iosIdentityPubBase64 = iosIdentityPubBase64
        self.approved = approved
        self.reason = reason
        self.hmacBase64 = hmacBase64
    }
}

public enum RemotePairing {
    public static let defaultTTLSeconds: TimeInterval = 300 // 5 minutes

    /// Domain-separated relay pairing token derived from the QR secret.
    /// NEVER sends `pairingSecret` itself to the Worker.
    public static func deriveRelayPairingToken(pairingSecret: Data) -> String {
        var input = Data("darkmatter-relay-pair-token-v1:".utf8)
        input.append(pairingSecret)
        return Data(SHA256.hash(data: input)).map { String(format: "%02x", $0) }.joined()
    }

    /// Hash stored by the Worker DO for the 5-minute pairing window.
    public static func hashRelayPairingToken(_ token: String) -> String {
        var input = Data("darkmatter-relay-pair-hash-v1:".utf8)
        input.append(Data(token.utf8))
        return Data(SHA256.hash(data: input)).map { String(format: "%02x", $0) }.joined()
    }

    /// Length-prefixed HMAC-SHA256 covering `iosDeviceID`, `iosDeviceName`, `iosIdentityPub`, and `macIdentityPub`.
    private static func proofMessage(
        iosDeviceID: String,
        iosDeviceName: String,
        iosIdentityPub: Data,
        macIdentityPub: Data
    ) -> Data {
        var msg = Data("darkmatter-pair-v2:".utf8)
        RemoteIdentifiers.appendLengthPrefixed(Data(iosDeviceID.utf8), to: &msg)
        RemoteIdentifiers.appendLengthPrefixed(Data(iosDeviceName.utf8), to: &msg)
        RemoteIdentifiers.appendLengthPrefixed(iosIdentityPub, to: &msg)
        RemoteIdentifiers.appendLengthPrefixed(macIdentityPub, to: &msg)
        return msg
    }

    public static func computeProof(
        pairingSecret: Data,
        iosDeviceID: String,
        iosDeviceName: String,
        iosIdentityPub: Data,
        macIdentityPub: Data
    ) -> Data {
        let msg = proofMessage(
            iosDeviceID: iosDeviceID,
            iosDeviceName: iosDeviceName,
            iosIdentityPub: iosIdentityPub,
            macIdentityPub: macIdentityPub
        )
        let mac = HMAC<SHA256>.authenticationCode(for: msg, using: SymmetricKey(data: pairingSecret))
        return Data(mac)
    }

    private static func resultMessage(
        iosDeviceID: String,
        iosIdentityPub: Data,
        macIdentityPub: Data,
        approved: Bool,
        reason: String
    ) -> Data {
        var msg = Data("darkmatter-pair-result-v1:".utf8)
        RemoteIdentifiers.appendLengthPrefixed(Data(iosDeviceID.utf8), to: &msg)
        RemoteIdentifiers.appendLengthPrefixed(iosIdentityPub, to: &msg)
        RemoteIdentifiers.appendLengthPrefixed(macIdentityPub, to: &msg)
        RemoteIdentifiers.appendLengthPrefixed(Data((approved ? "approved" : "rejected").utf8), to: &msg)
        RemoteIdentifiers.appendLengthPrefixed(Data(reason.utf8), to: &msg)
        return msg
    }

    public static func computeResultMAC(
        pairingSecret: Data,
        iosDeviceID: String,
        iosIdentityPub: Data,
        macIdentityPub: Data,
        approved: Bool,
        reason: String? = nil
    ) -> Data {
        let msg = resultMessage(
            iosDeviceID: iosDeviceID,
            iosIdentityPub: iosIdentityPub,
            macIdentityPub: macIdentityPub,
            approved: approved,
            reason: reason ?? ""
        )
        return Data(HMAC<SHA256>.authenticationCode(for: msg, using: SymmetricKey(data: pairingSecret)))
    }

    public static func verifyResult(
        _ result: PairingResult,
        pairingSecret: Data,
        expectedIosDeviceID: String,
        expectedIosIdentityPub: Data,
        expectedMacIdentityPub: Data
    ) -> Bool {
        guard result.v == RemoteProtocol.currentVersion,
              result.iosDeviceID == expectedIosDeviceID,
              let pubData = Data(base64Encoded: result.iosIdentityPubBase64),
              pubData == expectedIosIdentityPub,
              let macData = Data(base64Encoded: result.hmacBase64),
              macData.count == 32 else {
            return false
        }
        let msg = resultMessage(
            iosDeviceID: expectedIosDeviceID,
            iosIdentityPub: expectedIosIdentityPub,
            macIdentityPub: expectedMacIdentityPub,
            approved: result.approved,
            reason: result.reason ?? ""
        )
        return HMAC<SHA256>.isValidAuthenticationCode(macData, authenticating: msg, using: SymmetricKey(data: pairingSecret))
    }

    public static func computeSAS(
        macIdentityPub: Data,
        iosIdentityPub: Data,
        pairingSecret: Data
    ) -> String {
        var data = Data("darkmatter-sas-v1".utf8)
        RemoteIdentifiers.appendLengthPrefixed(macIdentityPub, to: &data)
        RemoteIdentifiers.appendLengthPrefixed(iosIdentityPub, to: &data)
        RemoteIdentifiers.appendLengthPrefixed(pairingSecret, to: &data)
        let digest = Data(SHA256.hash(data: data))
        let val = digest.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } % 1_000_000
        let raw = String(format: "%06u", val)
        let mid = raw.index(raw.startIndex, offsetBy: 3)
        return "\(raw[..<mid]) \(raw[mid...])"
    }

    /// Validates a scanned QR payload on the iPhone before starting pairing.
    public static func validateQRPayload(
        _ qr: PairingQRPayload,
        now: Date = Date(),
        allowInsecureLocalhost: Bool = RemoteRelayURL.defaultAllowInsecureLocalhost
    ) throws -> (httpBaseURL: URL, macIdentityPub: Data, pairingSecret: Data) {
        guard qr.v == RemoteProtocol.currentVersion else {
            throw RemoteCryptoError.invalidPairingProof
        }
        let nowEpoch = Int64(now.timeIntervalSince1970)
        guard nowEpoch <= qr.expiresAtEpoch else {
            throw RemoteCryptoError.pairingExpired
        }
        guard RemoteIdentifiers.isValidDeviceID(qr.macDeviceID) else {
            throw RemoteCryptoError.invalidIdentifier("Invalid Mac device ID")
        }
        guard let macPub = Data(base64Encoded: qr.macIdentityPubBase64), macPub.count == 32,
              let secret = Data(base64Encoded: qr.pairingSecretBase64), secret.count == 32 else {
            throw RemoteCryptoError.invalidKeyData
        }
        let derivedAccountID = DeviceIdentity.accountID(fromMacPublicKey: macPub)
        guard derivedAccountID == qr.accountID else {
            throw RemoteCryptoError.accountIDMismatch
        }
        let httpBase = try RemoteRelayURL.httpBaseURL(from: qr.relayURL, allowInsecureLocalhost: allowInsecureLocalhost)
        return (httpBase, macPub, secret)
    }

    public final class MacPairingSession {
        public let qrPayload: PairingQRPayload
        public let pairingSecret: Data
        public let relayPairingToken: String
        public let relayPairingTokenHash: String
        public let macIdentityPub: Data
        public let expiresAt: Date
        private(set) public var isConsumed: Bool = false
        private(set) public var pendingRequest: PairingRequest?
        private(set) public var pendingSAS: String?

        public init(
            relayURL: String,
            macIdentity: DeviceIdentity,
            now: Date = Date(),
            ttlSeconds: TimeInterval = RemotePairing.defaultTTLSeconds
        ) {
            self.pairingSecret = RemoteHandshake.randomBytes(32)
            self.relayPairingToken = RemotePairing.deriveRelayPairingToken(pairingSecret: self.pairingSecret)
            self.relayPairingTokenHash = RemotePairing.hashRelayPairingToken(self.relayPairingToken)
            self.macIdentityPub = macIdentity.publicKeyData
            self.expiresAt = now.addingTimeInterval(ttlSeconds)
            let accountID = DeviceIdentity.accountID(fromMacPublicKey: macIdentity.publicKeyData)
            self.qrPayload = PairingQRPayload(
                relayURL: relayURL,
                accountID: accountID,
                macDeviceID: macIdentity.deviceID,
                macIdentityPubBase64: macIdentity.publicKeyBase64,
                pairingSecretBase64: pairingSecret.base64EncodedString(),
                expiresAtEpoch: Int64(self.expiresAt.timeIntervalSince1970)
            )
        }

        public func isExpired(now: Date = Date()) -> Bool {
            now > expiresAt
        }

        public func receiveRequest(_ req: PairingRequest, now: Date = Date()) throws -> String {
            guard !isConsumed else { throw RemoteCryptoError.pairingAlreadyUsed }
            guard now <= expiresAt else {
                isConsumed = true
                throw RemoteCryptoError.pairingExpired
            }
            guard RemoteIdentifiers.isValidDeviceID(req.iosDeviceID) else {
                throw RemoteCryptoError.invalidIdentifier("Invalid iOS device ID")
            }
            guard RemoteIdentifiers.isValidDeviceName(req.iosDeviceName) else {
                throw RemoteCryptoError.invalidIdentifier("Invalid iOS device name")
            }
            guard req.v == RemoteProtocol.currentVersion,
                  let iosPub = Data(base64Encoded: req.iosIdentityPubBase64),
                  iosPub.count == 32,
                  let proof = Data(base64Encoded: req.hmacProofBase64),
                  proof.count == 32 else {
                throw RemoteCryptoError.invalidPairingProof
            }
            let msg = RemotePairing.proofMessage(
                iosDeviceID: req.iosDeviceID,
                iosDeviceName: req.iosDeviceName,
                iosIdentityPub: iosPub,
                macIdentityPub: macIdentityPub
            )
            guard HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: msg, using: SymmetricKey(data: pairingSecret)) else {
                throw RemoteCryptoError.invalidPairingProof
            }
            // Fix #3: Never let a second distinct request replace the first while the user reviews the SAS.
            if let existing = pendingRequest {
                if existing == req, let existingSAS = pendingSAS {
                    return existingSAS
                }
                throw RemoteCryptoError.pairingRequestAlreadyPending
            }
            let sas = RemotePairing.computeSAS(macIdentityPub: macIdentityPub, iosIdentityPub: iosPub, pairingSecret: pairingSecret)
            self.pendingRequest = req
            self.pendingSAS = sas
            return sas
        }

        /// Explicit user approval on the Mac. Consumes the one-time secret immediately.
        /// When `expectedDeviceID`, `expectedIdentityPubBase64`, or `expectedSAS` are supplied (always by the UI),
        /// they MUST match the exact pending request shown to the user.
        public func approveExplicitly(
            expectedDeviceID: String? = nil,
            expectedIdentityPubBase64: String? = nil,
            expectedSAS: String? = nil,
            now: Date = Date()
        ) throws -> PairedDevice {
            guard !isConsumed else { throw RemoteCryptoError.pairingAlreadyUsed }
            guard now <= expiresAt else {
                isConsumed = true
                throw RemoteCryptoError.pairingExpired
            }
            guard let req = pendingRequest, let sas = pendingSAS else {
                throw RemoteCryptoError.invalidPairingProof
            }
            if let expectedDeviceID, expectedDeviceID != req.iosDeviceID {
                throw RemoteCryptoError.pairingConfirmationMismatch
            }
            if let expectedIdentityPubBase64, expectedIdentityPubBase64 != req.iosIdentityPubBase64 {
                throw RemoteCryptoError.pairingConfirmationMismatch
            }
            if let expectedSAS, expectedSAS != sas {
                throw RemoteCryptoError.pairingConfirmationMismatch
            }
            isConsumed = true
            return PairedDevice(
                id: req.iosDeviceID,
                name: RemoteIdentifiers.sanitizeDeviceName(req.iosDeviceName),
                identityPublicKeyBase64: req.iosIdentityPubBase64,
                pairedAt: now,
                lastConnectedAt: nil
            )
        }

        public func makeAuthenticatedResult(approved: Bool, reason: String? = nil) -> PairingResult? {
            guard let req = pendingRequest,
                  let iosPub = Data(base64Encoded: req.iosIdentityPubBase64) else {
                return nil
            }
            let mac = RemotePairing.computeResultMAC(
                pairingSecret: pairingSecret,
                iosDeviceID: req.iosDeviceID,
                iosIdentityPub: iosPub,
                macIdentityPub: macIdentityPub,
                approved: approved,
                reason: reason
            )
            return PairingResult(
                iosDeviceID: req.iosDeviceID,
                iosIdentityPubBase64: req.iosIdentityPubBase64,
                approved: approved,
                reason: reason,
                hmacBase64: mac.base64EncodedString()
            )
        }

        public func cancel() {
            isConsumed = true
            pendingRequest = nil
            pendingSAS = nil
        }
    }
}

// MARK: - Multi-Device Registry & Local Revocation

public struct PairedDevice: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public var name: String
    public var identityPublicKeyBase64: String
    public let pairedAt: Date
    public var lastConnectedAt: Date?

    public var identityPublicKeyData: Data? {
        Data(base64Encoded: identityPublicKeyBase64)
    }

    public init(id: String, name: String, identityPublicKeyBase64: String, pairedAt: Date, lastConnectedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.identityPublicKeyBase64 = identityPublicKeyBase64
        self.pairedAt = pairedAt
        self.lastConnectedAt = lastConnectedAt
    }
}

public struct PairedDeviceRegistryState: Codable, Equatable, Sendable {
    public var devices: [PairedDevice] = []
    public var revokedDeviceIDs: Set<String> = []
    public var revokedPublicKeysBase64: Set<String> = []
    public var pendingWorkerRevocations: Set<String> = []

    public init(
        devices: [PairedDevice] = [],
        revokedDeviceIDs: Set<String> = [],
        revokedPublicKeysBase64: Set<String> = [],
        pendingWorkerRevocations: Set<String> = []
    ) {
        self.devices = devices
        self.revokedDeviceIDs = revokedDeviceIDs
        self.revokedPublicKeysBase64 = revokedPublicKeysBase64
        self.pendingWorkerRevocations = pendingWorkerRevocations
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.devices = try c.decode([PairedDevice].self, forKey: .devices)
        self.revokedDeviceIDs = try c.decode(Set<String>.self, forKey: .revokedDeviceIDs)
        self.revokedPublicKeysBase64 = try c.decode(Set<String>.self, forKey: .revokedPublicKeysBase64)
        self.pendingWorkerRevocations = try c.decodeIfPresent(Set<String>.self, forKey: .pendingWorkerRevocations) ?? []
    }
}

/// Manages approved iPhones and local revocation lists on the Mac.
/// Revocation is enforced locally even if the Worker is unreachable or lies.
/// Corrupt storage files are preserved untouched and block all connections until resolved.
public final class PairedDeviceRegistry: @unchecked Sendable {
    private let fileURL: URL?
    private let lock = NSLock()
    private var state: PairedDeviceRegistryState
    private var _storageCorruptedError: String?
    private var _lastPersistError: String?
    private var _needsPersistRetry: Bool = false

    public init(fileURL: URL? = nil) {
        self.fileURL = fileURL
        if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                let data = try Data(contentsOf: fileURL)
                self.state = try JSONDecoder().decode(PairedDeviceRegistryState.self, from: data)
            } catch {
                // Fix #23: NEVER treat a corrupt file as empty or overwrite it.
                self.state = PairedDeviceRegistryState()
                self._storageCorruptedError = "Corrupt paired devices file at \(fileURL.lastPathComponent): \(error.localizedDescription)"
            }
        } else {
            self.state = PairedDeviceRegistryState()
        }
    }

    public var isStorageCorrupted: Bool {
        lock.lock(); defer { lock.unlock() }
        return _storageCorruptedError != nil
    }

    public var storageErrorMessage: String? {
        lock.lock(); defer { lock.unlock() }
        return _storageCorruptedError ?? _lastPersistError
    }

    public var needsPersistRetry: Bool {
        lock.lock(); defer { lock.unlock() }
        return _needsPersistRetry
    }

    public var approvedDevices: [PairedDevice] {
        lock.lock()
        defer { lock.unlock() }
        guard _storageCorruptedError == nil else { return [] }
        return state.devices
    }

    public var pendingWorkerRevocations: Set<String> {
        lock.lock(); defer { lock.unlock() }
        return state.pendingWorkerRevocations
    }

    public func device(for id: String) -> PairedDevice? {
        lock.lock()
        defer { lock.unlock() }
        guard _storageCorruptedError == nil else { return nil }
        guard !state.revokedDeviceIDs.contains(id) else { return nil }
        guard let dev = state.devices.first(where: { $0.id == id }),
              !state.revokedPublicKeysBase64.contains(dev.identityPublicKeyBase64) else {
            return nil
        }
        return dev
    }

    public func isRevoked(deviceID: String, publicKeyBase64: String? = nil) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if state.revokedDeviceIDs.contains(deviceID) { return true }
        if let pk = publicKeyBase64, state.revokedPublicKeysBase64.contains(pk) { return true }
        return false
    }

    public func approve(_ device: PairedDevice) throws {
        lock.lock()
        defer { lock.unlock() }
        if let corrupt = _storageCorruptedError {
            throw RemoteCryptoError.storageCorrupted(corrupt)
        }
        guard RemoteIdentifiers.isValidDeviceID(device.id) else {
            throw RemoteCryptoError.invalidIdentifier("Invalid device ID")
        }
        guard !state.revokedDeviceIDs.contains(device.id),
              !state.revokedPublicKeysBase64.contains(device.identityPublicKeyBase64) else {
            throw RemoteCryptoError.deviceRevoked
        }
        // Fix #5: Never silently replace an existing device with the same id and a different public key.
        if let existing = state.devices.first(where: { $0.id == device.id }) {
            guard existing.identityPublicKeyBase64 == device.identityPublicKeyBase64 else {
                throw RemoteCryptoError.deviceKeyConflict
            }
            var updated = state
            updated.devices.removeAll { $0.id == device.id }
            updated.devices.append(device)
            try persistCandidateLocked(updated)
            state = updated
            return
        }
        var updated = state
        updated.devices.append(device)
        try persistCandidateLocked(updated)
        state = updated
    }

    public func rename(deviceID: String, newName: String) throws {
        lock.lock()
        defer { lock.unlock() }
        if let corrupt = _storageCorruptedError {
            throw RemoteCryptoError.storageCorrupted(corrupt)
        }
        if let idx = state.devices.firstIndex(where: { $0.id == deviceID }) {
            var updated = state
            updated.devices[idx].name = RemoteIdentifiers.sanitizeDeviceName(newName)
            try persistCandidateLocked(updated)
            state = updated
        }
    }

    public func recordLastConnected(deviceID: String, at date: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        guard _storageCorruptedError == nil else { return }
        if let idx = state.devices.firstIndex(where: { $0.id == deviceID }) {
            state.devices[idx].lastConnectedAt = date
            do {
                try persistCandidateLocked(state)
            } catch {
                _lastPersistError = error.localizedDescription
                _needsPersistRetry = true
            }
        }
    }

    /// Rotates a device's identity key and immediately revokes the previous public key.
    public func rotateKey(deviceID: String, newPublicKeyBase64: String) throws {
        lock.lock()
        defer { lock.unlock() }
        if let corrupt = _storageCorruptedError {
            throw RemoteCryptoError.storageCorrupted(corrupt)
        }
        guard let idx = state.devices.firstIndex(where: { $0.id == deviceID }) else {
            throw RemoteCryptoError.deviceNotApproved
        }
        guard !state.revokedPublicKeysBase64.contains(newPublicKeyBase64) else {
            throw RemoteCryptoError.deviceRevoked
        }
        var updated = state
        let oldKey = updated.devices[idx].identityPublicKeyBase64
        updated.revokedPublicKeysBase64.insert(oldKey)
        updated.devices[idx].identityPublicKeyBase64 = newPublicKeyBase64
        try persistCandidateLocked(updated)
        state = updated
    }

    /// Revokes a device permanently on the Mac immediately in memory and persists to disk.
    /// Returns `false` (and flags `needsPersistRetry`) if disk persistence failed so the UI can warn & retry.
    @discardableResult
    public func revoke(deviceID: String, markWorkerPending: Bool = true) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let existing = state.devices.first(where: { $0.id == deviceID }) {
            state.revokedPublicKeysBase64.insert(existing.identityPublicKeyBase64)
        }
        state.devices.removeAll { $0.id == deviceID }
        state.revokedDeviceIDs.insert(deviceID)
        if markWorkerPending {
            state.pendingWorkerRevocations.insert(deviceID)
        }
        guard _storageCorruptedError == nil else {
            _needsPersistRetry = true
            return false
        }
        do {
            try persistCandidateLocked(state)
            return true
        } catch {
            _lastPersistError = error.localizedDescription
            _needsPersistRetry = true
            return false
        }
    }

    public func clearWorkerRevocationPending(_ deviceID: String) {
        lock.lock()
        defer { lock.unlock() }
        guard state.pendingWorkerRevocations.remove(deviceID) != nil else { return }
        guard _storageCorruptedError == nil else { return }
        do {
            try persistCandidateLocked(state)
        } catch {
            _lastPersistError = error.localizedDescription
            _needsPersistRetry = true
        }
    }

    public func retryPendingPersistence() throws {
        lock.lock()
        defer { lock.unlock() }
        if let corrupt = _storageCorruptedError {
            throw RemoteCryptoError.storageCorrupted(corrupt)
        }
        try persistCandidateLocked(state)
    }

    private func persistCandidateLocked(_ candidate: PairedDeviceRegistryState) throws {
        guard let fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(candidate)
            try data.write(to: fileURL, options: .atomic)
            _lastPersistError = nil
            _needsPersistRetry = false
        } catch {
            _lastPersistError = error.localizedDescription
            _needsPersistRetry = true
            throw RemoteCryptoError.storageWriteFailed(error.localizedDescription)
        }
    }
}
