import CryptoKit
import Foundation
import LocalAuthentication
import Security

public enum DomikiaCryptoError: Error, LocalizedError, Sendable {
    case invalidPublicKey
    case invalidSignatureFormat
    case keyGenerationFailed(String)
    case biometricUnavailable(String)
    case biometricFailed(String)
    case signingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidPublicKey:
            return "设备 P-256 公钥格式无效"
        case .invalidSignatureFormat:
            return "ECDSA 签名格式异常"
        case .keyGenerationFailed(let detail):
            return "硬件密钥生成失败：\(detail)"
        case .biometricUnavailable(let detail):
            return detail
        case .biometricFailed(let detail):
            return detail
        case .signingFailed(let detail):
            return "硬件签名失败：\(detail)"
        }
    }
}

public struct ExportedKeyPairInfo: Sendable, Equatable {
    public let sessionPubBase64: String
    public let actionPubBase64: String
    public let actionKeyPolicy: String

    public init(sessionPubBase64: String, actionPubBase64: String, actionKeyPolicy: String) {
        self.sessionPubBase64 = sessionPubBase64
        self.actionPubBase64 = actionPubBase64
        self.actionKeyPolicy = actionKeyPolicy
    }
}

public struct RotationSignatures: Sendable, Equatable {
    public let oldSignature: String
    public let newSignature: String

    public init(oldSignature: String, newSignature: String) {
        self.oldSignature = oldSignature
        self.newSignature = newSignature
    }
}

// MARK: - Pure Cryptographic Helpers (Test-verifiable against BFF Go crypto)

public extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public func sha256Data(_ data: Data) -> Data {
    Data(SHA256.hash(data: data))
}

public func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

public func randomBase64Url(byteCount: Int) -> String {
    var bytes = [UInt8](repeating: 0, count: byteCount)
    if SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes) != errSecSuccess {
        var rng = SystemRandomNumberGenerator()
        for i in bytes.indices {
            bytes[i] = UInt8.random(in: 0 ... UInt8.max, using: &rng)
        }
    }
    return Data(bytes).base64URLEncodedString()
}

public func parseP256Jwk(uncompressed65: Data) throws -> (x: String, y: String) {
    guard uncompressed65.count == 65, uncompressed65[uncompressed65.startIndex] == 0x04 else {
        throw DomikiaCryptoError.invalidPublicKey
    }
    let s = uncompressed65.startIndex
    let x = uncompressed65[s + 1 ..< s + 33].base64URLEncodedString()
    let y = uncompressed65[s + 33 ..< s + 65].base64URLEncodedString()
    return (x, y)
}

public func derToP1363(_ sig: Data) throws -> Data {
    if sig.count == 64 { return sig }
    let bytes = [UInt8](sig)
    guard bytes.count >= 8, bytes[0] == 0x30 else {
        throw DomikiaCryptoError.invalidSignatureFormat
    }
    var idx = 2
    if (bytes[1] & 0x80) != 0 {
        let lenBytes = Int(bytes[1] & 0x7F)
        idx = 2 + lenBytes
    }
    guard idx + 2 < bytes.count, bytes[idx] == 0x02 else {
        throw DomikiaCryptoError.invalidSignatureFormat
    }
    let rLen = Int(bytes[idx + 1])
    let rStart = idx + 2
    let sTagIdx = rStart + rLen
    guard sTagIdx + 2 <= bytes.count, bytes[sTagIdx] == 0x02 else {
        throw DomikiaCryptoError.invalidSignatureFormat
    }
    let sLen = Int(bytes[sTagIdx + 1])
    let sStart = sTagIdx + 2
    guard sStart + sLen <= bytes.count else {
        throw DomikiaCryptoError.invalidSignatureFormat
    }

    var out = Data(count: 64)
    try copyTrimmedInt(bytes[rStart ..< rStart + rLen], into: &out, offset: 0)
    try copyTrimmedInt(bytes[sStart ..< sStart + sLen], into: &out, offset: 32)
    return out
}

private func copyTrimmedInt(_ slice: ArraySlice<UInt8>, into dst: inout Data, offset: Int) throws {
    var start = slice.startIndex
    while start < slice.endIndex && slice[start] == 0x00 {
        start += 1
    }
    let trimmed = slice[start ..< slice.endIndex]
    guard trimmed.count <= 32 else {
        throw DomikiaCryptoError.invalidSignatureFormat
    }
    let pad = 32 - trimmed.count
    for (i, byte) in trimmed.enumerated() {
        dst[offset + pad + i] = byte
    }
}

public func canonicalL3ChallengePayload(
    challengeId: String,
    deviceId: String,
    resourceId: String,
    actionId: String,
    paramsHash: String,
    expectedControlRev: Int,
    plugCycleId: String,
    idemKey: String,
    nonce: String
) -> Data {
    let text = "domikia-l3-v1\n\(challengeId)\n\(deviceId)\n\(resourceId)\n\(actionId)\n\(paramsHash)\n\(expectedControlRev)\n\(plugCycleId)\n\(idemKey)\n\(nonce)"
    return Data(text.utf8)
}

public func canonicalActionKeyRotatePayload(
    challengeId: String,
    deviceId: String,
    newPubHash: String,
    oldKeyVersion: Int,
    nonce: String,
    expiresAt: Int
) -> Data {
    let text = "domikia-action-key-rotate-v1\nrotate\n\(challengeId)\n\(deviceId)\n\(newPubHash)\n\(oldKeyVersion)\n\(nonce)\n\(expiresAt)"
    return Data(text.utf8)
}

public func canonicalParamsSha256Hex(from paramsJson: String) -> String {
    let trimmed = paramsJson.trimmingCharacters(in: .whitespacesAndNewlines)
    let canonicalData: Data
    if trimmed.isEmpty || trimmed == "{}" {
        canonicalData = Data("{}".utf8)
    } else if let obj = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)),
              let dict = obj as? [String: Any], !dict.isEmpty,
              let serialized = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys, .withoutEscapingSlashes]) {
        canonicalData = serialized
    } else if let obj = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)),
              let dict = obj as? [String: Any], dict.isEmpty {
        canonicalData = Data("{}".utf8)
    } else {
        canonicalData = Data(trimmed.utf8)
    }
    return SHA256.hash(data: canonicalData).map { String(format: "%02x", $0) }.joined()
}

public func hasControlNewline(_ values: String...) -> Bool {
    values.contains { $0.contains("\n") || $0.contains("\r") }
}

public func buildDPoPProofWithSigner(
    method: String,
    fullUrl: String,
    accessToken: String,
    uncompressedPub65: Data,
    nowUnix: Int = Int(Date().timeIntervalSince1970),
    signDerOrP1363: (Data) throws -> Data
) throws -> String {
    let jwk = try parseP256Jwk(uncompressed65: uncompressedPub65)
    let hdrObj: [String: Any] = [
        "typ": "dpop+jwt",
        "alg": "ES256",
        "jwk": ["kty": "EC", "crv": "P-256", "x": jwk.x, "y": jwk.y]
    ]
    let jti = randomBase64Url(byteCount: 12)
    let htu = fullUrl.split(separator: "#", maxSplits: 1).first.map(String.init)?
        .split(separator: "?", maxSplits: 1).first.map(String.init) ?? fullUrl
    var pldObj: [String: Any] = [
        "jti": jti,
        "htm": method.uppercased(),
        "htu": htu,
        "iat": nowUnix
    ]
    if !accessToken.isEmpty {
        pldObj["ath"] = sha256Data(Data(accessToken.utf8)).base64URLEncodedString()
    }
    let hdrData = try JSONSerialization.data(withJSONObject: hdrObj)
    let pldData = try JSONSerialization.data(withJSONObject: pldObj)

    let signingInput = "\(hdrData.base64URLEncodedString()).\(pldData.base64URLEncodedString())"
    let rawSig = try signDerOrP1363(Data(signingInput.utf8))
    let p1363 = try derToP1363(rawSig)
    return "\(signingInput).\(p1363.base64URLEncodedString())"
}

// MARK: - Secure Enclave & Keychain Hardware Keystore

public final class DomikiaKeychainCrypto: @unchecked Sendable {
    public static let shared = DomikiaKeychainCrypto()

    private let sessionTag = "org.domikia.app.session.p256.v1"
    private let legacyActionTag = "org.domikia.app.action.p256.v1"
    private let bioActionTag = "org.domikia.app.action.p256.bio.v2"

    private init() {}

    public func ensureAndExportDeviceKeys() throws -> ExportedKeyPairInfo {
        let sessPub = try exportOrCreateUncompressedPublicKey(tag: sessionTag, requireBiometry: false)
        if let bioPub = try? exportOrCreateUncompressedPublicKey(tag: bioActionTag, requireBiometry: true) {
            deleteLegacyActionKey()
            return ExportedKeyPairInfo(
                sessionPubBase64: sessPub.base64EncodedString(),
                actionPubBase64: bioPub.base64EncodedString(),
                actionKeyPolicy: "biometric_v2"
            )
        }
        let legacyPub = try exportOrCreateUncompressedPublicKey(tag: legacyActionTag, requireBiometry: false)
        return ExportedKeyPairInfo(
            sessionPubBase64: sessPub.base64EncodedString(),
            actionPubBase64: legacyPub.base64EncodedString(),
            actionKeyPolicy: "legacy"
        )
    }

    public func exportBioActionPublicKeyBase64() throws -> String {
        let pub = try exportOrCreateUncompressedPublicKey(tag: bioActionTag, requireBiometry: true)
        return pub.base64EncodedString()
    }

    public func getBioActionPubHashHex() throws -> String {
        let pub = try exportOrCreateUncompressedPublicKey(tag: bioActionTag, requireBiometry: true)
        return sha256Hex(pub)
    }

    public func existingBioActionPubHashHex() -> String? {
        guard let key = queryPrivateKey(tag: bioActionTag, authContext: nil),
              let pub = try? exportPublicKeyBytes(for: key) else {
            return nil
        }
        return sha256Hex(pub)
    }

    public func deleteLegacyActionKey() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: Data(legacyActionTag.utf8),
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom
        ]
        SecItemDelete(query as CFDictionary)
    }

    public func deleteDeviceKeys() {
        for tag in [sessionTag, legacyActionTag, bioActionTag] {
            let query: [String: Any] = [
                kSecClass as String: kSecClassKey,
                kSecAttrApplicationTag as String: Data(tag.utf8),
                kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom
            ]
            SecItemDelete(query as CFDictionary)
        }
    }

    public func buildDPoPProof(method: String, fullUrl: String, accessToken: String) throws -> String {
        let key = try loadOrCreatePrivateKey(tag: sessionTag, requireBiometry: false)
        let pub65 = try exportPublicKeyBytes(for: key)
        return try buildDPoPProofWithSigner(
            method: method,
            fullUrl: fullUrl,
            accessToken: accessToken,
            uncompressedPub65: pub65
        ) { msg in
            try sign(data: msg, with: key, authContext: nil)
        }
    }

    public func signL3Challenge(
        challengeId: String,
        deviceId: String,
        resourceId: String,
        actionId: String,
        paramsHash: String,
        expectedControlRev: Int,
        plugCycleId: String,
        idemKey: String,
        nonce: String,
        authTitle: String = "Face ID 高危控车确认"
    ) async throws -> String {
        let payload = canonicalL3ChallengePayload(
            challengeId: challengeId,
            deviceId: deviceId,
            resourceId: resourceId,
            actionId: actionId,
            paramsHash: paramsHash,
            expectedControlRev: expectedControlRev,
            plugCycleId: plugCycleId,
            idemKey: idemKey,
            nonce: nonce
        )
        let sig = try await signWithBioActionKey(payload: payload, authTitle: authTitle, allowCreate: false)
        return try derToP1363(sig).base64URLEncodedString()
    }

    public func signActionKeyRotation(
        challengeId: String,
        deviceId: String,
        newPubHash: String,
        oldKeyVersion: Int,
        nonce: String,
        expiresAt: Int,
        enrolledPubHash: String = "",
        allowLegacyOldKey: Bool = false,
        authTitle: String = "激活 Face ID 高危控车密钥"
    ) async throws -> RotationSignatures {
        let payload = canonicalActionKeyRotatePayload(
            challengeId: challengeId,
            deviceId: deviceId,
            newPubHash: newPubHash,
            oldKeyVersion: oldKeyVersion,
            nonce: nonce,
            expiresAt: expiresAt
        )
        let oldSig: Data
        let newSig: Data
        if !enrolledPubHash.isEmpty,
           let bioHash = existingBioActionPubHashHex(),
           enrolledPubHash == bioHash {
            newSig = try await signWithBioActionKey(payload: payload, authTitle: authTitle, allowCreate: false)
            oldSig = newSig
        } else if allowLegacyOldKey {
            guard let oldKey = queryPrivateKey(tag: legacyActionTag, authContext: nil) else {
                throw DomikiaCryptoError.signingFailed("未找到原确认密钥，请前往设置取消配对后重新配对")
            }
            newSig = try await signWithBioActionKey(payload: payload, authTitle: authTitle, allowCreate: true)
            oldSig = try sign(data: payload, with: oldKey, authContext: nil)
        } else {
            throw DomikiaCryptoError.biometricUnavailable("已绑定的 Face ID 高危密钥已失效或变更，禁止降级替换，请重新配对设备")
        }
        return try RotationSignatures(
            oldSignature: derToP1363(oldSig).base64URLEncodedString(),
            newSignature: derToP1363(newSig).base64URLEncodedString()
        )
    }

    // MARK: - Keychain / Secure Enclave Internals

    private func exportOrCreateUncompressedPublicKey(tag: String, requireBiometry: Bool) throws -> Data {
        let key = try loadOrCreatePrivateKey(tag: tag, requireBiometry: requireBiometry)
        return try exportPublicKeyBytes(for: key)
    }

    private func exportPublicKeyBytes(for privateKey: SecKey) throws -> Data {
        guard let pubKey = SecKeyCopyPublicKey(privateKey) else {
            throw DomikiaCryptoError.invalidPublicKey
        }
        var error: Unmanaged<CFError>?
        guard let raw = SecKeyCopyExternalRepresentation(pubKey, &error) as Data?,
              raw.count == 65, raw[0] == 0x04 else {
            throw DomikiaCryptoError.invalidPublicKey
        }
        return raw
    }

    private func loadOrCreatePrivateKey(tag: String, requireBiometry: Bool) throws -> SecKey {
        if let existing = queryPrivateKey(tag: tag, authContext: nil) {
            return existing
        }
        if requireBiometry {
            try assertBiometricsEnrolled()
        }

        let tagData = Data(tag.utf8)
        let accessFlags: SecAccessControlCreateFlags = requireBiometry
            ? [.privateKeyUsage, .biometryCurrentSet]
            : [.privateKeyUsage]
        let protection = requireBiometry
            ? kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        var acError: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, protection, accessFlags, &acError) else {
            throw DomikiaCryptoError.keyGenerationFailed("AccessControl 创建失败")
        }

        // Prefer Secure Enclave; fall back to standard Keychain P-256 on Simulator or devices without SE.
        let seAttrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tagData,
                kSecAttrAccessControl as String: access,
            ]
        ]

        var seErr: Unmanaged<CFError>?
        if let key = SecKeyCreateRandomKey(seAttrs as CFDictionary, &seErr) {
            return key
        }

        if requireBiometry {
            let errMsg = seErr?.takeRetainedValue().localizedDescription ?? "设备不支持 Secure Enclave 生物密钥"
            throw DomikiaCryptoError.biometricUnavailable(errMsg)
        }

        let softAttrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tagData,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
        ]
        var softErr: Unmanaged<CFError>?
        guard let softKey = SecKeyCreateRandomKey(softAttrs as CFDictionary, &softErr) else {
            let msg = softErr?.takeRetainedValue().localizedDescription ?? "未知错误"
            throw DomikiaCryptoError.keyGenerationFailed(msg)
        }
        return softKey
    }

    private func queryPrivateKey(tag: String, authContext: LAContext?) -> SecKey? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: Data(tag.utf8),
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecReturnRef as String: true
        ]
        if let authContext {
            query[kSecUseAuthenticationContext as String] = authContext
        }
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let item else { return nil }
        return (item as! SecKey)
    }

    private func assertBiometricsEnrolled() throws {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) else {
            throw DomikiaCryptoError.biometricUnavailable(mapLAError(err))
        }
    }

    private func signWithBioActionKey(payload: Data, authTitle: String, allowCreate: Bool = false) async throws -> Data {
        if allowCreate {
            _ = try loadOrCreatePrivateKey(tag: bioActionTag, requireBiometry: true)
        } else if queryPrivateKey(tag: bioActionTag, authContext: nil) == nil {
            throw DomikiaCryptoError.biometricUnavailable("Face ID 高危密钥已失效或变更，请前往设置取消配对后重新配对")
        }
        let ctx = LAContext()
        ctx.localizedReason = authTitle
        ctx.localizedFallbackTitle = "" // Disallow passcode fallback, strict biometrics only

        var policyErr: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &policyErr) else {
            throw DomikiaCryptoError.biometricUnavailable(mapLAError(policyErr))
        }

        let authorized: Bool
        do {
            authorized = try await ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: authTitle)
        } catch let laErr as NSError {
            throw DomikiaCryptoError.biometricFailed(mapLAError(laErr))
        }
        guard authorized else {
            throw DomikiaCryptoError.biometricFailed("Face ID / 生物识别未通过")
        }

        guard let key = queryPrivateKey(tag: bioActionTag, authContext: ctx) else {
            throw DomikiaCryptoError.signingFailed("未找到生物识别硬件密钥")
        }
        return try sign(data: payload, with: key, authContext: ctx)
    }

    private func sign(data: Data, with key: SecKey, authContext: LAContext?) throws -> Data {
        var err: Unmanaged<CFError>?
        guard let sig = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, data as CFData, &err) as Data? else {
            let cfErr = err?.takeRetainedValue()
            let nsErr = cfErr as Error? as NSError?
            if let nsErr, authContext != nil {
                throw DomikiaCryptoError.biometricFailed(mapSecOrLAError(nsErr))
            }
            throw DomikiaCryptoError.signingFailed(cfErr?.localizedDescription ?? "ECDSA 签名失败")
        }
        return sig
    }

    private func mapLAError(_ err: NSError?) -> String {
        guard let err else { return "设备未录入 Face ID 或生物识别不可用" }
        switch LAError.Code(rawValue: err.code) {
        case .userCancel, .appCancel, .systemCancel:
            return "已取消系统生物识别确认"
        case .authenticationFailed:
            return "Face ID 比对未通过，请重试"
        case .biometryLockout:
            return "Face ID 已锁定，请先用锁屏密码解锁后再试"
        case .biometryNotEnrolled:
            return "设备未录入系统 Face ID，已拒绝高危签名"
        case .biometryNotAvailable:
            return "当前设备生物识别不可用"
        default:
            return "生物识别未通过 (\(err.code))"
        }
    }

    private func mapSecOrLAError(_ err: NSError) -> String {
        if err.domain == LAError.errorDomain {
            return mapLAError(err)
        }
        if err.code == Int(errSecUserCanceled) {
            return "已取消系统生物识别确认"
        }
        if err.code == Int(errSecAuthFailed) {
            return "硬件密钥生物识别授权失败"
        }
        return err.localizedDescription
    }
}
