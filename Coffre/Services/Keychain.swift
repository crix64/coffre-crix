// Coffre/Services/Keychain.swift
import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// Trousseau de l'iPhone. « ThisDeviceOnly » : rien ne part dans iCloud ni sur un autre appareil.
struct KeychainStore: SecretStore {
    static let service = "com.crix.coffre"

    private func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Self.service,
         kSecAttrAccount as String: name]
    }

    func read(_ name: String) throws -> Data? {
        var q = query(name)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        default: throw VaultError.keychain(Int(status))
        }
    }

    func write(_ data: Data, for name: String) throws {
        let values: [String: Any] = [kSecValueData as String: data,
                                     kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query(name) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(name).merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw VaultError.keychain(Int(status)) }
    }

    func delete(_ name: String) throws {
        let status = SecItemDelete(query(name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VaultError.keychain(Int(status)) }
    }
}

/// Copie de la clé maîtresse que seul Face ID peut libérer.
/// Si un visage est ajouté ou modifié dans les Réglages, iOS détruit cette copie : il faut alors le code.
enum BiometricKey {
    enum Outcome { case key(SymmetricKey), cancelled, invalidated }

    private static let account = "coffre.biometric"
    private static var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: KeychainStore.service,
         kSecAttrAccount as String: account]
    }

    static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    static func save(_ key: SymmetricKey) throws {
        delete()
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, nil)
        else { throw VaultError.keychain(-1) }
        var q = base
        q[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        q[kSecAttrAccessControl as String] = access
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw VaultError.keychain(Int(status)) }
    }

    static func delete() { SecItemDelete(base as CFDictionary) }

    /// Affiche Face ID. L'appel bloque : il est donc fait hors du fil principal.
    static func read() async -> Outcome {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let context = LAContext()
                context.localizedReason = "Ouvrir le coffre"
                context.localizedFallbackTitle = ""
                var q = base
                q[kSecReturnData as String] = true
                q[kSecUseAuthenticationContext as String] = context
                var result: CFTypeRef?
                let status = SecItemCopyMatching(q as CFDictionary, &result)
                if status == errSecSuccess, let data = result as? Data {
                    continuation.resume(returning: .key(SymmetricKey(data: data)))
                } else {
                    continuation.resume(returning: status == errSecItemNotFound ? .invalidated : .cancelled)
                }
            }
        }
    }
}
