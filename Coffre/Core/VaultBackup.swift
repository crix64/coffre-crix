// Coffre/Core/VaultBackup.swift
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Sauvegarde du coffre dans un seul fichier .coffre, protégé par un mot de passe.
/// Seul moyen de retrouver ses fichiers sur un autre iPhone (les clés ne quittent jamais celui-ci).
enum VaultBackup {
    static let minimumPasswordLength = 10
    static let magic = Data("COFFRE01".utf8)

    private struct Entry: Codable { let id: UUID; let info: Int; let bin: Int; let mini: Int }
    private static let manifestID = UUID(uuidString: "00000000-0000-0000-0000-00000000C0FF")!
    private static let wrappedLength = 32 + VaultCipher.overhead
    private static let headerLength = 8 + 16 + 4 + 32 + VaultCipher.overhead + 4

    static func export(_ store: VaultStore, password: String, to destination: URL,
                       iterations: Int = 600_000, progress: (Double) -> Void = { _ in }) throws {
        guard password.count >= minimumPasswordLength else { throw VaultError.shortPassword }
        let entries = try store.loadItems().items.map { item in
            Entry(id: item.id, info: try size(store.url(item.id, "info")), bin: try size(store.url(item.id, "bin")),
                  mini: item.hasThumbnail ? ((try? size(store.url(item.id, "mini"))) ?? 0) : 0)
        }
        let salt = KeyDerivation.randomBytes(16)
        let wrapping = SymmetricKey(data: try KeyDerivation.pbkdf2(password: Data(password.utf8), salt: salt, iterations: iterations))
        let raw = store.cipher.masterKey.withUnsafeBytes { Data($0) }
        guard let wrapped = try AES.GCM.seal(raw, using: wrapping).combined else { throw VaultError.corrupted }
        let manifest = try store.cipher.seal(JSONEncoder().encode(entries), id: manifestID, purpose: .manifest)

        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw VaultError.notEnoughSpace }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        do {
            try output.write(contentsOf: magic + salt + bytes(iterations) + wrapped + bytes(manifest.count) + manifest)
            let total = max(1, entries.reduce(0) { $0 + $1.info + $1.bin + $1.mini })
            var done = 0
            for entry in entries {
                for (part, length) in [("info", entry.info), ("bin", entry.bin), ("mini", entry.mini)] where length > 0 {
                    // Les fichiers sont déjà chiffrés : on les recopie tels quels.
                    let input = try FileHandle(forReadingFrom: store.url(entry.id, part))
                    defer { try? input.close() }
                    var left = length
                    while left > 0 {
                        try Task.checkCancellation()
                        try withPool {
                            let chunk = try input.readFully(min(left, VaultCipher.chunkSize))
                            guard !chunk.isEmpty else { throw VaultError.corrupted }
                            try output.write(contentsOf: chunk)
                            left -= chunk.count
                            done += chunk.count
                        }
                        progress(Double(done) / Double(total))
                    }
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    /// Ajoute le contenu d'une sauvegarde au coffre ouvert. Les éléments déjà présents sont ignorés.
    static func restore(from source: URL, password: String, into store: VaultStore,
                        progress: (Double) -> Void = { _ in }) throws -> (added: Int, skipped: Int) {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let fileLength = Int(try input.seekToEnd())
        try input.seek(toOffset: 0)
        let header = [UInt8](try input.readFully(headerLength))
        guard header.count == headerLength, Data(header[0..<8]) == magic else { throw VaultError.badBackup }
        let iterations = number(header[24..<28])
        let manifestLength = number(header[(28 + wrappedLength)...])
        guard (1...5_000_000).contains(iterations), manifestLength <= fileLength - headerLength else { throw VaultError.badBackup }

        let wrapping = SymmetricKey(data: try KeyDerivation.pbkdf2(password: Data(password.utf8), salt: Data(header[8..<24]), iterations: iterations))
        let raw: Data
        do {
            raw = try AES.GCM.open(AES.GCM.SealedBox(combined: Data(header[28..<(28 + wrappedLength)])), using: wrapping)
        } catch { throw VaultError.wrongBackupPassword }
        let old = VaultCipher(masterKey: SymmetricKey(data: raw))

        guard let clear = try? old.open(input.readFully(manifestLength), id: manifestID, purpose: .manifest),
              let entries = try? JSONDecoder().decode([Entry].self, from: clear) else { throw VaultError.badBackup }
        let expected = entries.reduce(headerLength + manifestLength) { $0 + $1.info + $1.bin + $1.mini }
        guard expected == fileLength else { throw VaultError.badBackup }

        let present = Set(try store.loadItems().items.map(\.id))
        var offset = UInt64(headerLength + manifestLength)
        var added = 0, skipped = 0
        for (index, entry) in entries.enumerated() {
            let start = offset
            offset += UInt64(entry.info + entry.bin + entry.mini)
            defer { progress(Double(index + 1) / Double(entries.count)) }
            if present.contains(entry.id) { skipped += 1; continue }

            try input.seek(toOffset: start)
            let info = try old.open(input.readFully(entry.info), id: entry.id, purpose: .info)
            var item = try JSONDecoder().decode(VaultItem.self, from: info)
            var thumbnail: Data?
            if entry.mini > 0 {
                try input.seek(toOffset: start + UInt64(entry.info + entry.bin))
                thumbnail = try? old.open(input.readFully(entry.mini), id: entry.id, purpose: .thumbnail)
            }
            item.hasThumbnail = thumbnail != nil
            let slice = FileSlice(handle: input, offset: start + UInt64(entry.info), length: entry.bin)
            try store.commit(item, thumbnail: thumbnail) {
                try old.transcode(slice, id: entry.id, into: store.cipher, destination: $0)
            }
            added += 1
        }
        return (added, skipped)
    }

    private static func size(_ url: URL) throws -> Int {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
    }
    private static func bytes(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
    private static func number<S: Sequence>(_ bytes: S) -> Int where S.Element == UInt8 { bytes.reduce(0) { $0 << 8 | Int($1) } }
}
