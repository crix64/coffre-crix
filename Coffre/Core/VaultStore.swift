// Coffre/Core/VaultStore.swift
import Foundation

enum ItemKind: String, Codable, CaseIterable, Sendable {
    case photo, video, document

    private static let photoExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tif", "tiff", "bmp", "dng"]
    private static let videoExtensions: Set<String> = ["mov", "mp4", "m4v", "avi", "mkv", "3gp", "webm"]

    init(fileName: String) {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if Self.photoExtensions.contains(ext) { self = .photo }
        else if Self.videoExtensions.contains(ext) { self = .video }
        else { self = .document }
    }
}

/// Fiche d'un élément. Elle est elle-même chiffrée : même les noms de fichiers sont secrets.
struct VaultItem: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var kind: ItemKind
    var size: Int64
    var addedAt: Date
    var hasThumbnail: Bool

    var fileExtension: String { (name as NSString).pathExtension.uppercased() }
}

/// Les fichiers du coffre. Chaque élément = 3 fichiers chiffrés indépendants
/// (.bin contenu, .info fiche, .mini vignette) : un fichier abîmé n'affecte jamais les autres.
final class VaultStore: @unchecked Sendable {
    let root: URL
    let cipher: VaultCipher
    private var itemsFolder: URL { root.appendingPathComponent("items", isDirectory: true) }
    private var stagingFolder: URL { root.appendingPathComponent("staging", isDirectory: true) }
    private var files: FileManager { .default }

    init(root: URL, cipher: VaultCipher) throws {
        self.root = root
        self.cipher = cipher
        try files.createDirectory(at: itemsFolder, withIntermediateDirectories: true)
        try files.createDirectory(at: stagingFolder, withIntermediateDirectories: true)
    }

    static func exists(at root: URL) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent("items").path)
    }

    /// Au démarrage de l'app : efface les ajouts interrompus.
    static func cleanStaging(at root: URL) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent("staging"))
    }

    func url(_ id: UUID, _ part: String) -> URL { itemsFolder.appendingPathComponent("\(id.uuidString).\(part)") }

    // MARK: Lecture

    func loadItems() throws -> (items: [VaultItem], damaged: Int) {
        var items: [VaultItem] = []
        var damaged = 0
        for file in try files.contentsOfDirectory(at: itemsFolder, includingPropertiesForKeys: nil) where file.pathExtension == "info" {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  let sealed = try? Data(contentsOf: file),
                  let clear = try? cipher.open(sealed, id: id, purpose: .info),
                  let item = try? JSONDecoder().decode(VaultItem.self, from: clear),
                  files.fileExists(atPath: url(id, "bin").path)
            else { damaged += 1; continue }
            items.append(item)
        }
        return (items.sorted { $0.addedAt > $1.addedAt }, damaged)
    }

    func thumbnail(_ item: VaultItem) -> Data? {
        guard item.hasThumbnail, let sealed = try? Data(contentsOf: url(item.id, "mini")) else { return nil }
        return try? cipher.open(sealed, id: item.id, purpose: .thumbnail)
    }

    func data(_ item: VaultItem) throws -> Data { try cipher.decryptData(url(item.id, "bin"), id: item.id) }

    func decrypt(_ item: VaultItem, to destination: URL) throws {
        try cipher.decryptFile(url(item.id, "bin"), to: destination, id: item.id)
    }

    // MARK: Écriture

    func add(file source: URL, name: String, thumbnail: Data?) throws -> VaultItem {
        let size = (try files.attributesOfItem(atPath: source.path)[.size] as? NSNumber)?.int64Value ?? 0
        let item = VaultItem(id: UUID(), name: name, kind: ItemKind(fileName: name), size: size,
                             addedAt: Date(), hasThumbnail: thumbnail != nil)
        try commit(item, thumbnail: thumbnail) { try cipher.encryptFile(from: source, to: $0, id: item.id) }
        do { try verify(item) } catch { try? delete(item); throw error }
        return item
    }

    /// Relit ce qui vient d'être écrit : l'app peut ensuite proposer de supprimer l'original sans risque.
    func verify(_ item: VaultItem) throws {
        let handle = try FileHandle(forReadingFrom: url(item.id, "bin"))
        defer { try? handle.close() }
        var total: Int64 = 0
        let length = Int(try handle.seekToEnd())
        try cipher.decrypt(FileSlice(handle: handle, offset: 0, length: length), id: item.id) { data, _ in total += Int64(data.count) }
        guard total == item.size else { throw VaultError.corrupted }
    }

    /// Écrit d'abord à côté (staging), puis met en place : une coupure en plein milieu
    /// ne laisse jamais un élément à moitié écrit dans le coffre. La fiche est posée en dernier.
    func commit(_ item: VaultItem, thumbnail: Data?, writeContent: (URL) throws -> Void) throws {
        try files.createDirectory(at: stagingFolder, withIntermediateDirectories: true)
        let staged = stagingFolder.appendingPathComponent(UUID().uuidString)
        do {
            try writeContent(staged)
            try Task.checkCancellation()
            if let thumbnail {
                try cipher.seal(thumbnail, id: item.id, purpose: .thumbnail).write(to: url(item.id, "mini"), options: .atomic)
            }
            try files.moveItem(at: staged, to: url(item.id, "bin"))
            try writeInfo(item)
        } catch {
            try? files.removeItem(at: staged)
            for part in ["mini", "bin", "info"] { try? files.removeItem(at: url(item.id, part)) }
            throw Self.readable(error)
        }
    }

    func rename(_ item: VaultItem, to name: String) throws -> VaultItem {
        var copy = item
        copy.name = name
        try writeInfo(copy)
        return copy
    }

    func delete(_ item: VaultItem) throws {
        // La fiche part en premier : si ça s'interrompt, l'élément a bien disparu du coffre.
        for part in ["info", "bin", "mini"] {
            let file = url(item.id, part)
            if files.fileExists(atPath: file.path) { try files.removeItem(at: file) }
        }
    }

    private func writeInfo(_ item: VaultItem) throws {
        try cipher.seal(JSONEncoder().encode(item), id: item.id, purpose: .info).write(to: url(item.id, "info"), options: .atomic)
    }

    private static func readable(_ error: Error) -> Error {
        let e = error as NSError
        let full = (e.domain == NSPOSIXErrorDomain && e.code == 28)
            || (e.domain == NSCocoaErrorDomain && e.code == CocoaError.fileWriteOutOfSpace.rawValue)
        return full ? VaultError.notEnoughSpace : error
    }
}
