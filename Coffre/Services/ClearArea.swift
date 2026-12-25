// Coffre/Services/ClearArea.swift
import Foundation

/// Seul endroit où un fichier existe brièvement en clair (ajout, aperçu, export).
/// Vidé au lancement, au verrouillage et dès qu'un fichier ne sert plus.
enum ClearArea {
    private static var root: URL { FileManager.default.temporaryDirectory.appendingPathComponent("clair", isDirectory: true) }

    /// Un emplacement neuf, dans son propre dossier pour garder le vrai nom du fichier.
    static func newFile(named name: String) throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        return folder.appendingPathComponent(safe(name))
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    static func wipe() { try? FileManager.default.removeItem(at: root) }

    private static func safe(_ name: String) -> String {
        let clean = name.components(separatedBy: CharacterSet(charactersIn: "/:\0")).joined(separator: "-")
        let ext = (clean as NSString).pathExtension
        let stem = String((clean as NSString).deletingPathExtension.prefix(80))
        let base = stem.isEmpty || stem.hasPrefix(".") ? "fichier" : stem
        return ext.isEmpty ? base : "\(base).\(ext)"
    }
}
