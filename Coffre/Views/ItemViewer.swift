// Coffre/Views/ItemViewer.swift
import SwiftUI
import UIKit

/// Affiche un élément. Les photos sont déchiffrées en mémoire seulement et se balaient de l'une à l'autre ;
/// les autres fichiers passent par l'aperçu d'iOS, via une copie temporaire effacée à la fermeture.
struct ItemViewer: View {
    @ObservedObject var app: AppModel
    let first: VaultItem

    @Environment(\.dismiss) private var dismiss
    @State private var current: UUID?

    private var photos: [VaultItem] { app.items.filter { $0.kind == .photo } }
    private var item: VaultItem { photos.first { $0.id == current } ?? first }

    var body: some View {
        NavigationStack {
            Group {
                if first.kind == .photo { pager } else { FilePreview(item: first, store: app.store) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Fermer") { dismiss() } }
            }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .onAppear { current = first.id }
    }

    private var pager: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(photos) { photo in
                    PhotoPage(item: photo, store: app.store)
                        .containerRelativeFrame([.horizontal, .vertical])
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $current)
    }
}

private enum Loading<Value> { case waiting, ready(Value), failed(String) }

private struct PhotoPage: View {
    let item: VaultItem
    let store: VaultStore?
    @State private var state = Loading<UIImage>.waiting

    var body: some View {
        Group {
            switch state {
            case .waiting: ProgressView()
            case .ready(let image): ZoomableImage(image: image)
            case .failed(let reason): Text(verbatim: reason).foregroundStyle(Theme.secondary).padding(32)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel(Text(verbatim: item.name))
        .task {
            guard let store else { return }
            let item = item
            let result = await Task.detached(priority: .userInitiated) { () -> Result<UIImage, Error> in
                Result {
                    guard let image = Media.displayImage(from: try store.data(item)) else { throw VaultError.corrupted }
                    return image
                }
            }.value
            switch result {
            case .success(let image): state = .ready(image)
            case .failure(let error): state = .failed(error.localizedDescription)
            }
        }
    }
}

private struct FilePreview: View {
    let item: VaultItem
    let store: VaultStore?
    @State private var state = Loading<URL>.waiting

    var body: some View {
        Group {
            switch state {
            case .waiting: ProgressView("Déchiffrement…")
            case .ready(let url): QuickLookView(url: url)
            case .failed(let reason): Text(verbatim: reason).foregroundStyle(Theme.secondary).padding(32)
            }
        }
        .task {
            guard let store else { return }
            do {
                let url = try await Self.decrypt(item, store)
                if Task.isCancelled { ClearArea.remove(url) } else { state = .ready(url) }
            } catch { state = .failed(error.localizedDescription) }
        }
        .onDisappear { if case .ready(let url) = state { ClearArea.remove(url) } }
    }

    private nonisolated static func decrypt(_ item: VaultItem, _ store: VaultStore) async throws -> URL {
        let url = try ClearArea.newFile(named: item.name)
        do { try store.decrypt(item, to: url) } catch { ClearArea.remove(url); throw error }
        return url
    }
}
