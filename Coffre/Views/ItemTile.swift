// Coffre/Views/ItemTile.swift
import SwiftUI
import UIKit

/// Vignettes déchiffrées, gardées en mémoire seulement tant que le coffre est ouvert.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()
    private let cache: NSCache<NSUUID, UIImage> = {
        let cache = NSCache<NSUUID, UIImage>()
        cache.countLimit = 400
        return cache
    }()

    func image(_ id: UUID) -> UIImage? { cache.object(forKey: id as NSUUID) }
    func store(_ image: UIImage, _ id: UUID) { cache.setObject(image, forKey: id as NSUUID) }
    func removeAll() { cache.removeAllObjects() }
}

struct ItemTile: View {
    let item: VaultItem
    let store: VaultStore?
    /// nil = pas en mode sélection
    let selected: Bool?

    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { picture }
            .overlay(alignment: .bottom) { caption }
            .overlay(alignment: .topTrailing) { badge }
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected == true ? Theme.accent : Theme.border, lineWidth: selected == true ? 3 : 1))
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: item.name))
            .task(id: item.id) { await load() }
    }

    @ViewBuilder private var picture: some View {
        if let image {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 30, weight: .light))
                Text(verbatim: item.fileExtension).font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(Theme.accent)
            .padding(.bottom, 18)
        }
    }

    @ViewBuilder private var caption: some View {
        if item.kind != .photo {
            HStack(spacing: 4) {
                if item.kind == .video { Image(systemName: "play.fill").font(.system(size: 9)) }
                Text(verbatim: item.name).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.62))
        }
    }

    @ViewBuilder private var badge: some View {
        if let selected {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(selected ? Theme.accent : Color.white)
                .shadow(color: Color.black.opacity(0.6), radius: 3, x: 0, y: 0)
                .padding(6)
        }
    }

    private var symbol: String {
        switch item.kind {
        case .photo: return "photo"
        case .video: return "film"
        case .document:
            switch item.fileExtension {
            case "PDF": return "doc.richtext"
            case "ZIP", "RAR", "7Z": return "doc.zipper"
            case "MP3", "M4A", "WAV", "AAC", "FLAC": return "waveform"
            case "XLS", "XLSX", "CSV", "NUMBERS": return "tablecells"
            default: return "doc.text"
            }
        }
    }

    private func load() async {
        if let cached = ThumbnailCache.shared.image(item.id) { image = cached; return }
        guard let store, item.hasThumbnail else { return }
        let item = item
        let loaded = await Task.detached(priority: .utility) { () -> UIImage? in
            guard let data = store.thumbnail(item) else { return nil }
            return UIImage(data: data)
        }.value
        guard let loaded, !Task.isCancelled else { return }
        ThumbnailCache.shared.store(loaded, item.id)
        image = loaded
    }
}
