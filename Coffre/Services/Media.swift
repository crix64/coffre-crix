// Coffre/Services/Media.swift
import CoreTransferable
import ImageIO
import Photos
import QuickLookThumbnailing
import UIKit
import UniformTypeIdentifiers

/// Photo ou vidéo choisie dans la photothèque, copiée telle quelle (qualité d'origine).
struct PickedMedia: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in try PickedMedia(copying: received.file) }
        FileRepresentation(importedContentType: .image) { received in try PickedMedia(copying: received.file) }
    }

    init(copying file: URL) throws {
        url = try ClearArea.newFile(named: file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: url)
    }
}

enum Media {
    /// Vignette carrée (photo, première image d'une vidéo, première page d'un PDF…).
    static func thumbnail(of url: URL) async -> Data? {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 180, height: 180), scale: 2,
                                                   representationTypes: .thumbnail)
        guard let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else { return nil }
        return result.uiImage.jpegData(compressionQuality: 0.75)
    }

    /// Image prête à afficher, réduite si elle est énorme (une photo de 48 Mpx saturerait la mémoire).
    static func displayImage(from data: Data, maxPixels: Int = 4096) -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixels]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// Copie un fichier de l'app Fichiers (y compris s'il doit d'abord être téléchargé d'iCloud Drive).
    static func copyFromFiles(_ source: URL) throws -> URL {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let destination = try ClearArea.newFile(named: source.lastPathComponent)
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
            do { try FileManager.default.copyItem(at: url, to: destination) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }
        return destination
    }

    /// Assemble les pages scannées en un seul PDF.
    static func pdf(from pages: [UIImage]) throws -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH'h'mm"
        let url = try ClearArea.newFile(named: "Scan \(formatter.string(from: Date())).pdf")
        let a4 = CGRect(x: 0, y: 0, width: 595, height: 842)
        try UIGraphicsPDFRenderer(bounds: a4).writePDF(to: url) { context in
            for page in pages {
                context.beginPage()
                let scale = min(a4.width / page.size.width, a4.height / page.size.height)
                let size = CGSize(width: page.size.width * scale, height: page.size.height * scale)
                page.draw(in: CGRect(x: (a4.width - size.width) / 2, y: (a4.height - size.height) / 2, width: size.width, height: size.height))
            }
        }
        return url
    }

    /// Demande à iOS de supprimer les originaux de la photothèque (iOS affiche sa propre confirmation).
    static func deleteOriginals(_ identifiers: [String]) async throws -> Int {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { return 0 }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        guard assets.count > 0 else { return 0 }
        try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(assets) }
        return assets.count
    }
}
