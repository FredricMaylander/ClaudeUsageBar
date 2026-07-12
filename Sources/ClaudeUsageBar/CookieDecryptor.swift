import Foundation
import CommonCrypto
import Security

enum CookieDecryptorError: LocalizedError {
    case keychainDenied
    case unsupportedVersion(String)
    case decryptFailed

    var errorDescription: String? {
        switch self {
        case .keychainDenied:
            return "Keychain access denied. Allow access to 'Claude Safe Storage' when prompted."
        case .unsupportedVersion(let v):
            return "Unsupported cookie encryption version: \(v)."
        case .decryptFailed:
            return "Failed to decrypt Claude cookies."
        }
    }
}

enum CookieDecryptor {
    private static var cachedKey: Data?

    static func decrypt(_ data: Data) throws -> String {
        guard data.count > 3 else { throw CookieDecryptorError.decryptFailed }
        let prefixBytes = data.prefix(3)
        let prefix = String(data: prefixBytes, encoding: .utf8) ?? ""

        // Chromium Mac typically uses v10; v11 exists on Linux.
        // v20 uses app-bound encryption (not supported here).
        guard prefix == "v10" || prefix == "v11" else {
            throw CookieDecryptorError.unsupportedVersion(prefix)
        }

        let ciphertext = data.dropFirst(3)
        let key = try getDerivedKey()
        let iv = Data(repeating: 0x20, count: 16) // sixteen ASCII spaces

        var plain = try aes128CBCDecrypt(ciphertext: Data(ciphertext), key: key, iv: iv)

        // Some Chromium builds prepend a 32-byte SHA-256 of the cookie domain
        // to the plaintext. If the first 32 bytes are non-printable, strip them.
        if plain.count > 32 {
            let head = plain.prefix(32)
            let printable = head.allSatisfy { $0 >= 0x20 && $0 < 0x7F }
            if !printable {
                plain = plain.dropFirst(32)
            }
        }

        guard let str = String(data: plain, encoding: .utf8) else {
            throw CookieDecryptorError.decryptFailed
        }
        return str
    }

    // MARK: - Key derivation

    private static func getDerivedKey() throws -> Data {
        if let k = cachedKey { return k }
        let password = try fetchSafeStoragePassword()
        let salt = Data("saltysalt".utf8)
        let key = try pbkdf2SHA1(password: password, salt: salt, iterations: 1003, keyLength: 16)
        cachedKey = key
        return key
    }

    private static func fetchSafeStoragePassword() throws -> String {
        // Primary lookup: service + account, matching how Claude desktop stores
        // its Safe Storage key. Fallback: service only, in case the account
        // attribute differs across Claude versions (which would make the
        // account-scoped query return errSecItemNotFound with no prompt).
        let attempts: [(String, [String: Any])] = [
            ("service+account", [
                kSecClass as String:       kSecClassGenericPassword,
                kSecAttrService as String: "Claude Safe Storage",
                kSecAttrAccount as String: "Claude",
                kSecReturnData as String:  true,
                kSecMatchLimit as String:  kSecMatchLimitOne
            ]),
            ("service-only", [
                kSecClass as String:       kSecClassGenericPassword,
                kSecAttrService as String: "Claude Safe Storage",
                kSecReturnData as String:  true,
                kSecMatchLimit as String:  kSecMatchLimitOne
            ])
        ]

        var lastStatus: OSStatus = errSecItemNotFound
        for (label, query) in attempts {
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            lastStatus = status
            Diag.log("keychain lookup [\(label)] → OSStatus \(status)")
            if status == errSecSuccess,
               let data = item as? Data,
               let password = String(data: data, encoding: .utf8) {
                return password
            }
        }
        Diag.log("keychain lookup failed, final OSStatus \(lastStatus)")
        throw CookieDecryptorError.keychainDenied
    }

    private static func pbkdf2SHA1(password: String, salt: Data, iterations: Int, keyLength: Int) throws -> Data {
        var derived = Data(count: keyLength)
        let pwBytes = Array(password.utf8)

        let status: Int32 = derived.withUnsafeMutableBytes { derivedPtr -> Int32 in
            let derivedBase = derivedPtr.bindMemory(to: UInt8.self).baseAddress!
            return salt.withUnsafeBytes { saltPtr -> Int32 in
                let saltBase = saltPtr.bindMemory(to: UInt8.self).baseAddress!
                return CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    pwBytes, pwBytes.count,
                    saltBase, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                    UInt32(iterations),
                    derivedBase, keyLength
                )
            }
        }
        guard status == kCCSuccess else { throw CookieDecryptorError.decryptFailed }
        return derived
    }

    private static func aes128CBCDecrypt(ciphertext: Data, key: Data, iv: Data) throws -> Data {
        let bufSize = ciphertext.count + kCCBlockSizeAES128
        var buffer = Data(count: bufSize)
        var numBytes = 0

        let status: CCCryptorStatus = buffer.withUnsafeMutableBytes { bufPtr -> CCCryptorStatus in
            let bufBase = bufPtr.bindMemory(to: UInt8.self).baseAddress
            return ciphertext.withUnsafeBytes { ctPtr -> CCCryptorStatus in
                let ctBase = ctPtr.bindMemory(to: UInt8.self).baseAddress
                return key.withUnsafeBytes { keyPtr -> CCCryptorStatus in
                    let keyBase = keyPtr.bindMemory(to: UInt8.self).baseAddress
                    return iv.withUnsafeBytes { ivPtr -> CCCryptorStatus in
                        let ivBase = ivPtr.bindMemory(to: UInt8.self).baseAddress
                        return CCCrypt(
                            CCOperation(kCCDecrypt),
                            CCAlgorithm(kCCAlgorithmAES128),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBase, kCCKeySizeAES128,
                            ivBase,
                            ctBase, ciphertext.count,
                            bufBase, bufSize,
                            &numBytes
                        )
                    }
                }
            }
        }

        guard status == kCCSuccess else { throw CookieDecryptorError.decryptFailed }
        return buffer.prefix(numBytes)
    }
}
