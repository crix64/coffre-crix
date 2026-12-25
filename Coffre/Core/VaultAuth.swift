// Coffre/Core/VaultAuth.swift
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Petit espace de stockage secret (le trousseau sur iPhone, la mémoire dans les tests).
protocol SecretStore {
    /// `nil` = n'existe pas. Toute autre difficulté doit lever une erreur, jamais renvoyer `nil`.
    func read(_ name: String) throws -> Data?
    func write(_ data: Data, for name: String) throws
    func delete(_ name: String) throws
}

enum PasscodeRules {
    static let length = 6

    static func isWeak(_ code: String) -> Bool {
        let d = code.compactMap(\.wholeNumberValue)
        guard d.count == length else { return true }
        if Set(d).count == 1 { return true }                                    // 111111
        let steps = Set(zip(d, d.dropFirst()).map { ($1 - $0 + 10) % 10 })
        if steps == [1] || steps == [9] { return true }                         // 123456, 654321
        if Array(d[0..<3]) == Array(d[3..<6]) { return true }                   // 123123
        if d[0] == d[2], d[2] == d[4], d[1] == d[3], d[3] == d[5] { return true } // 121212
        return false
    }
}

/// Essais ratés et temps d'attente. L'horloge utilisée avance depuis l'allumage de l'iPhone :
/// changer la date dans les Réglages ne raccourcit pas l'attente.
struct AttemptState: Codable, Equatable {
    static let freeTries = 3

    var failures = 0
    var lockStart: TimeInterval = 0
    var lockDuration: TimeInterval = 0

    static func delay(afterFailures n: Int) -> TimeInterval {
        switch n {
        case ..<3: return 0
        case 3: return 30
        case 4: return 60
        case 5: return 300
        case 6: return 900
        default: return 3600
        }
    }

    mutating func recordFailure(at now: TimeInterval) {
        failures += 1
        lockStart = now
        lockDuration = Self.delay(afterFailures: failures)
    }

    /// Après un redémarrage l'horloge repart de zéro : l'attente aussi.
    mutating func adjustAfterReboot(now: TimeInterval) {
        if now < lockStart { lockStart = 0 }
    }

    func remaining(at now: TimeInterval) -> TimeInterval {
        max(0, lockDuration - max(0, now - lockStart))
    }

    var triesLeft: Int { max(0, Self.freeTries - failures) }
}

/// Crée le coffre, vérifie le code et rend la clé maîtresse.
///
/// Le code à 6 chiffres seul serait trop court : il est mélangé à un secret aléatoire de 256 bits
/// gardé dans le trousseau de CET iPhone. Copier les fichiers ailleurs ne sert donc à rien.
final class VaultAuth: @unchecked Sendable {
    private struct Record: Codable {
        var version = 1
        var salt: Data
        var iterations: Int
        var deviceSecret: Data
        var wrappedKey: Data
    }

    private static let recordName = "coffre.record"
    private static let attemptsName = "coffre.attempts"

    private let store: SecretStore
    private let clock: () -> TimeInterval
    private let iterations: Int

    init(store: SecretStore, iterations: Int = 300_000, clock: @escaping () -> TimeInterval) {
        self.store = store
        self.iterations = iterations
        self.clock = clock
    }

    func exists() throws -> Bool { try store.read(Self.recordName) != nil }

    func create(code: String) throws -> SymmetricKey {
        let key = SymmetricKey(size: .bits256)
        try setCode(code, for: key)
        return key
    }

    /// Enregistre un nouveau code pour une clé déjà ouverte (les fichiers ne changent pas).
    func setCode(_ code: String, for masterKey: SymmetricKey) throws {
        guard !PasscodeRules.isWeak(code) else { throw VaultError.weakCode }
        var record = Record(salt: KeyDerivation.randomBytes(16), iterations: iterations,
                            deviceSecret: KeyDerivation.randomBytes(32), wrappedKey: Data())
        let raw = masterKey.withUnsafeBytes { Data($0) }
        guard let wrapped = try AES.GCM.seal(raw, using: wrappingKey(code, record)).combined else { throw VaultError.corrupted }
        record.wrappedKey = wrapped
        try store.write(JSONEncoder().encode(record), for: Self.recordName)
        try store.delete(Self.attemptsName)
    }

    func unlock(code: String) throws -> SymmetricKey {
        guard let data = try store.read(Self.recordName) else { throw VaultError.missingVault }
        let record = try JSONDecoder().decode(Record.self, from: data)
        var attempts = try attemptState()
        let wait = attempts.remaining(at: clock())
        guard wait <= 0 else { throw VaultError.lockedOut(seconds: Int(wait.rounded(.up))) }

        // L'échec est compté AVANT la vérification : fermer l'app de force ne donne pas d'essai gratuit.
        attempts.recordFailure(at: clock())
        try store.write(JSONEncoder().encode(attempts), for: Self.attemptsName)

        let raw: Data
        do {
            raw = try AES.GCM.open(AES.GCM.SealedBox(combined: record.wrappedKey), using: wrappingKey(code, record))
        } catch { throw VaultError.wrongCode }
        try store.delete(Self.attemptsName)
        return SymmetricKey(data: raw)
    }

    func attemptState() throws -> AttemptState {
        guard let data = try store.read(Self.attemptsName) else { return AttemptState() }
        var state = try JSONDecoder().decode(AttemptState.self, from: data)
        let before = state
        state.adjustAfterReboot(now: clock())
        if state != before { try store.write(JSONEncoder().encode(state), for: Self.attemptsName) }
        return state
    }

    func lockoutRemaining() throws -> TimeInterval { try attemptState().remaining(at: clock()) }

    /// Appelé après une ouverture réussie par Face ID.
    func resetAttempts() throws { try store.delete(Self.attemptsName) }

    /// Détruit la clé : les fichiers du coffre deviennent définitivement illisibles.
    func erase() throws {
        try store.delete(Self.recordName)
        try store.delete(Self.attemptsName)
    }

    private func wrappingKey(_ code: String, _ record: Record) throws -> SymmetricKey {
        let stretched = try KeyDerivation.pbkdf2(password: Data(code.utf8), salt: record.salt, iterations: record.iterations)
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: stretched + record.deviceSecret),
                                      salt: record.salt, info: Data("coffre.code".utf8), outputByteCount: 32)
    }
}
