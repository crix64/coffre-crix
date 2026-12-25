// Coffre/Core/VaultCipher.swift
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto   // version Linux de CryptoKit, utilisée seulement pour les tests hors Mac
#endif
#if canImport(CommonCrypto)
import CommonCrypto
#endif

/// Transforme un code ou un mot de passe en clé (PBKDF2-HMAC-SHA256, volontairement lent).
enum KeyDerivation {
    static func pbkdf2(password: Data, salt: Data, iterations: Int) throws -> Data {
        #if canImport(CommonCrypto)
        var output = Data(count: 32)
        let status = output.withUnsafeMutableBytes { out in
            password.withUnsafeBytes { pw in
                salt.withUnsafeBytes { s in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        pw.bindMemory(to: Int8.self).baseAddress, password.count,
                        s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        out.bindMemory(to: UInt8.self).baseAddress, 32)
                }
            }
        }
        guard status == Int32(kCCSuccess) else { throw VaultError.corrupted }
        return output
        #else
        let key = SymmetricKey(data: password)
        var block = Data(HMAC<SHA256>.authenticationCode(for: salt + Data([0, 0, 0, 1]), using: key))
        var result = [UInt8](block)
        for _ in 1..<max(iterations, 1) {
            block = Data(HMAC<SHA256>.authenticationCode(for: block, using: key))
            for (i, byte) in block.enumerated() { result[i] ^= byte }
        }
        return Data(result)
        #endif
    }

    static func randomBytes(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()   // générateur cryptographique du système
        return Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) })
    }
}

/// Une portion de fichier à lire (tout un fichier, ou un morceau d'une sauvegarde).
struct FileSlice {
    let handle: FileHandle
    let offset: UInt64
    let length: Int
}

/// Chiffrement AES-256-GCM. Chaque élément a sa propre clé, dérivée de la clé maîtresse.
/// Les fichiers sont traités par blocs de 1 Mo : une grosse vidéo ne remplit pas la mémoire.
struct VaultCipher: @unchecked Sendable {
    enum Purpose: String { case content, info, thumbnail, manifest }

    static let magic = Data("COF1".utf8)
    static let chunkSize = 1 << 20
    static let overhead = 28   // nonce (12) + sceau (16)

    let masterKey: SymmetricKey

    private func key(_ id: UUID, _ purpose: Purpose) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: masterKey,
                               salt: Data(id.uuidString.utf8),
                               info: Data("coffre.\(purpose.rawValue)".utf8),
                               outputByteCount: 32)
    }

    // MARK: Petites données

    func seal(_ data: Data, id: UUID, purpose: Purpose) throws -> Data {
        guard let combined = try AES.GCM.seal(data, using: key(id, purpose)).combined else { throw VaultError.corrupted }
        return combined
    }

    func open(_ data: Data, id: UUID, purpose: Purpose) throws -> Data {
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key(id, purpose))
        } catch { throw VaultError.corrupted }
    }

    // MARK: Fichiers

    func encryptFile(from source: URL, to destination: URL, id: UUID) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let writer = try ChunkWriter(destination: destination, key: key(id, .content))
        defer { writer.close() }
        var current = try input.readFully(Self.chunkSize)
        while true {
            try Task.checkCancellation()
            // On lit un bloc d'avance pour savoir si le bloc courant est le dernier.
            let next = current.count == Self.chunkSize ? try input.readFully(Self.chunkSize) : Data()
            try writer.write(current, isLast: next.isEmpty)
            if next.isEmpty { break }
            current = next
        }
    }

    /// Déchiffre bloc par bloc ; `sink` reçoit le clair et indique si c'est le dernier bloc.
    func decrypt(_ slice: FileSlice, id: UUID, sink: (Data, Bool) throws -> Void) throws {
        let key = key(id, .content)
        try slice.handle.seek(toOffset: slice.offset)
        guard slice.length >= Self.magic.count + Self.overhead,
              try slice.handle.readFully(Self.magic.count) == Self.magic else { throw VaultError.corrupted }
        var remaining = slice.length - Self.magic.count
        var index: UInt64 = 0
        while remaining > 0 {
            try Task.checkCancellation()
            try withPool {
                let size = min(remaining, Self.chunkSize + Self.overhead)
                let sealed = try slice.handle.readFully(size)
                guard sealed.count == size else { throw VaultError.corrupted }
                remaining -= size
                let isLast = remaining == 0
                let clear: Data
                do {
                    clear = try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key,
                                             authenticating: ChunkWriter.context(index: index, isLast: isLast))
                } catch { throw VaultError.corrupted }
                try sink(clear, isLast)
            }
            index += 1
        }
    }

    func decryptFile(_ source: URL, to destination: URL, id: UUID) throws {
        try withSlice(of: source) { slice in
            guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw VaultError.notEnoughSpace }
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            try decrypt(slice, id: id) { data, _ in try output.write(contentsOf: data) }
        }
    }

    func decryptData(_ source: URL, id: UUID) throws -> Data {
        try withSlice(of: source) { slice in
            var result = Data(capacity: slice.length)
            try decrypt(slice, id: id) { data, _ in result.append(data) }
            return result
        }
    }

    /// Passe un fichier d'un coffre à un autre sans jamais écrire le clair sur le disque.
    func transcode(_ slice: FileSlice, id: UUID, into other: VaultCipher, destination: URL) throws {
        let writer = try ChunkWriter(destination: destination, key: other.key(id, .content))
        defer { writer.close() }
        try decrypt(slice, id: id) { data, isLast in try writer.write(data, isLast: isLast) }
    }

    private func withSlice<T>(of url: URL, _ body: (FileSlice) throws -> T) throws -> T {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let length = Int(try handle.seekToEnd())
        return try body(FileSlice(handle: handle, offset: 0, length: length))
    }
}

/// Écrit la suite de blocs chiffrés. Le numéro du bloc et la marque « dernier » sont authentifiés :
/// un fichier tronqué ou dont les blocs ont été déplacés est refusé.
private final class ChunkWriter {
    private let output: FileHandle
    private let key: SymmetricKey
    private var index: UInt64 = 0

    init(destination: URL, key: SymmetricKey) throws {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw VaultError.notEnoughSpace }
        self.output = try FileHandle(forWritingTo: destination)
        self.key = key
        try output.write(contentsOf: VaultCipher.magic)
    }

    func write(_ clear: Data, isLast: Bool) throws {
        try withPool {
            let box = try AES.GCM.seal(clear, using: key, authenticating: Self.context(index: index, isLast: isLast))
            guard let combined = box.combined else { throw VaultError.corrupted }
            try output.write(contentsOf: combined)
        }
        index += 1
    }

    func close() { try? output.close() }

    static func context(index: UInt64, isLast: Bool) -> Data {
        withUnsafeBytes(of: index.bigEndian) { Data($0) } + Data([isLast ? 1 : 0])
    }
}

extension FileHandle {
    /// Lit exactement `count` octets, ou moins seulement en fin de fichier.
    func readFully(_ count: Int) throws -> Data {
        var result = Data()
        while result.count < count {
            guard let part = try read(upToCount: count - result.count), !part.isEmpty else { break }
            result.append(part)
        }
        return result
    }
}

/// Libère la mémoire à chaque bloc (utile sur iPhone pour les grosses vidéos).
func withPool<T>(_ body: () throws -> T) rethrows -> T {
    #if canImport(ObjectiveC)
    return try autoreleasepool(invoking: body)
    #else
    return try body()
    #endif
}
