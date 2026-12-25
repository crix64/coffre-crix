// Coffre/Views/HomeView.swift
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// L'intérieur du coffre.
struct HomeView: View {
    @ObservedObject var app: AppModel

    @State private var filter: ItemKind?
    @State private var search = ""
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var viewed: VaultItem?
    @State private var renamed: VaultItem?
    @State private var newName = ""
    @State private var toDelete: [VaultItem] = []

    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var showScanner = false
    @State private var showSettings = false
    @State private var picks: [PhotosPickerItem] = []

    private var visible: [VaultItem] {
        app.items.filter { item in
            (filter == nil || item.kind == filter)
                && (search.isEmpty || item.name.localizedStandardContains(search))
        }
    }
    private var selectedItems: [VaultItem] { app.items.filter { selection.contains($0.id) } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filters
                if visible.isEmpty { empty } else { grid }
            }
            .background(Theme.background)
            .navigationTitle(selecting ? "\(selection.count) sélectionné(s)" : "Coffre")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .searchable(text: $search, prompt: "Rechercher un nom")
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) { bottomBar }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .photosPicker(isPresented: $showPhotos, selection: $picks, matching: .any(of: [.images, .videos]),
                      preferredItemEncoding: .current, photoLibrary: .shared())
        .onChange(of: picks) { _, chosen in
            guard !chosen.isEmpty else { return }
            app.addPhotos(chosen)
            picks = []
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): app.addFiles(urls)
            case .failure(let error): app.message = error.localizedDescription
            }
        }
        .fullScreenCover(isPresented: $showScanner) {
            DocumentScanner { pages in
                showScanner = false
                app.addScan(pages)
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(item: $viewed) { item in
            ItemViewer(app: app, first: item)
        }
        .sheet(isPresented: $showSettings) { SettingsView(app: app) }
        .modifier(HomeDialogs(app: app, renamed: $renamed, newName: $newName, toDelete: $toDelete, onDeleted: stopSelecting))
    }

    // MARK: Morceaux

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Tout", nil, app.items.count)
                chip("Photos", .photo, app.count(.photo))
                chip("Vidéos", .video, app.count(.video))
                chip("Documents", .document, app.count(.document))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private func chip(_ title: String, _ kind: ItemKind?, _ count: Int) -> some View {
        let active = filter == kind
        return Button { filter = kind } label: {
            Text(verbatim: "\(title)  \(count)")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(active ? Theme.background : Theme.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Capsule().fill(active ? Theme.accent : Theme.panel))
        }
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 8)], spacing: 8) {
                ForEach(visible) { item in
                    Button { tapped(item) } label: {
                        ItemTile(item: item, store: app.store, selected: selecting ? selection.contains(item.id) : nil)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { menu(for: item) }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder private func menu(for item: VaultItem) -> some View {
        Button("Exporter", systemImage: "square.and.arrow.up") { app.export([item]) }
        Button("Renommer", systemImage: "pencil") {
            newName = (item.name as NSString).deletingPathExtension
            renamed = item
        }
        Button("Supprimer", systemImage: "trash", role: .destructive) { toDelete = [item] }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: app.items.isEmpty ? "tray.and.arrow.down" : "magnifyingglass")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(Theme.accent)
            Text(app.items.isEmpty ? "Votre coffre est vide" : "Aucun résultat")
                .font(.headline)
                .foregroundStyle(Theme.text)
            if app.items.isEmpty {
                Text("Touchez + pour ajouter des photos, des vidéos, des fichiers ou scanner un document.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 40)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if selecting {
                Button("OK") { stopSelecting() }
            } else {
                Button { app.close(manually: true) } label: { Image(systemName: "lock.fill") }
                    .accessibilityLabel(Text("Verrouiller"))
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                Button("Sélectionner", systemImage: "checkmark.circle") { selecting = true }
                    .disabled(app.items.isEmpty)
                Button("Réglages", systemImage: "gearshape") { showSettings = true }
            } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityLabel(Text("Plus"))

            Menu {
                Button("Photos et vidéos", systemImage: "photo.on.rectangle") { showPhotos = true }
                Button("Fichiers de l'iPhone", systemImage: "folder") { showFiles = true }
                if DocumentScanner.isSupported {
                    Button("Scanner un document", systemImage: "doc.viewfinder") { showScanner = true }
                }
            } label: { Image(systemName: "plus.circle.fill") }
            .accessibilityLabel(Text("Ajouter"))
            .disabled(app.work != nil)
        }
    }

    @ViewBuilder private var bottomBar: some View {
        if let work = app.work {
            WorkBanner(work: work)
        } else if selecting {
            HStack {
                Button("Exporter", systemImage: "square.and.arrow.up") {
                    app.export(selectedItems)
                    stopSelecting()
                }
                Spacer()
                Button("Supprimer", systemImage: "trash") { toDelete = selectedItems }
                    .foregroundStyle(Theme.danger)
            }
            .disabled(selection.isEmpty)
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .background(Theme.panel)
        }
    }

    private func tapped(_ item: VaultItem) {
        guard selecting else { viewed = item; return }
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    private func stopSelecting() {
        selecting = false
        selection = []
    }
}

/// Avancement d'un chiffrement, d'une sauvegarde ou d'un export.
struct WorkBanner: View {
    let work: AppModel.Work

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: work.label).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Text("Gardez l'app ouverte").font(.caption).foregroundStyle(Theme.secondary)
            }
            if let fraction = work.fraction { ProgressView(value: fraction) } else { ProgressView().progressViewStyle(.linear) }
        }
        .tint(Theme.accent)
        .padding(16)
        .background(Theme.panel)
    }
}

/// Fenêtres de confirmation, à part pour garder l'écran principal lisible.
private struct HomeDialogs: ViewModifier {
    @ObservedObject var app: AppModel
    @Binding var renamed: VaultItem?
    @Binding var newName: String
    @Binding var toDelete: [VaultItem]
    let onDeleted: () -> Void

    func body(content: Content) -> some View {
        content
            .alert("Renommer", isPresented: Binding(get: { renamed != nil }, set: { if !$0 { renamed = nil } })) {
                TextField("Nom", text: $newName)
                Button("Annuler", role: .cancel) {}
                Button("Renommer") { if let renamed { app.rename(renamed, to: newName) } }
            }
            .confirmationDialog(toDelete.count > 1 ? "Supprimer \(toDelete.count) éléments ?" : "Supprimer cet élément ?",
                                isPresented: Binding(get: { !toDelete.isEmpty }, set: { if !$0 { toDelete = [] } }),
                                titleVisibility: .visible) {
                Button("Supprimer définitivement", role: .destructive) {
                    app.delete(toDelete)
                    onDeleted()
                }
            } message: { Text("Il n'y a pas de corbeille : c'est irréversible.") }
            .confirmationDialog("Supprimer aussi les originaux de l'app Photos ?",
                                isPresented: Binding(get: { !app.originals.isEmpty }, set: { if !$0 { app.originals = [] } }),
                                titleVisibility: .visible) {
                Button("Supprimer les originaux", role: .destructive) { app.deleteOriginals() }
                Button("Les garder", role: .cancel) {}
            } message: { Text("Tant qu'ils restent dans Photos, tout le monde peut les y voir.") }
            .alert("Coffre", isPresented: Binding(get: { app.message != nil }, set: { if !$0 { app.message = nil } })) {
                Button("OK") {}
            } message: { Text(verbatim: app.message ?? "") }
            .sheet(item: $app.sharedFiles) { files in
                ShareSheet(urls: files.urls) {
                    files.urls.forEach(ClearArea.remove)
                    app.sharedFiles = nil
                }
            }
    }
}
