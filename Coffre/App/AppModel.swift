// Coffre/App/AppModel.swift
import CryptoKit
import PhotosUI
import SwiftUI
import UIKit

enum Settings {
    static let faceID = "faceID", masked = "codeMasque", autoLock = "verrouillageAuto"
}

/// État général : coffre fermé/ouvert, liste des éléments, travaux en cours.
@MainActor
final class AppModel: ObservableObject {
    enum Screen: Equatable { case loading, unavailable(String), locked, open }
    struct Work: Equatable { var label: String; var fraction: Double? }

    @Published private(set) var screen = Screen.loading
    @Published private(set) var items: [VaultItem] = []
    @Published private(set) var work: Work? {
        // Pas de mise en veille pendant un chiffrement : l'iPhone verrouillé l'interromprait.
        didSet { UIApplication.shared.isIdleTimerDisabled = work != nil }
    }
    @Published var message: String?
    @Published var originals: [String] = []      // photos importées dont on peut supprimer l'original
    @Published var sharedFiles: SharedFiles?

    let auth: VaultAuth
    let lock: LockModel
    private(set) var store: VaultStore?
    private var task: Task<Void, Never>?
    private var leftAt: TimeInterval?
    private var started = false
    private let root = URL.applicationSupportDirectory.appendingPathComponent("Coffre", isDirectory: true)

    init() {
        // Horloge qui avance même en veille et que l'utilisateur ne peut pas modifier.
        let auth = VaultAuth(store: KeychainStore(), clock: { AppModel.uptime() })
        self.auth = auth
        lock = LockModel(auth: auth, flow: .open)
        lock.prepare = { [weak self] key, isNew in try await self?.prepare(key, isNew: isNew) ?? (0, 0, 0) }
        lock.finished = { [weak self] isNew in self?.opened(isNew: isNew) }
    }

    nonisolated static func uptime() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    // MARK: Ouverture et fermeture

    func start() {
        guard !started else { return }
        started = true
        ClearArea.wipe()
        VaultStore.cleanStaging(at: root)
        refresh()
    }

    func refresh(askFaceID: Bool = true) {
        do {
            let hasVault = try auth.exists() && VaultStore.exists(at: root)
            lock.begin(hasVault ? .unlock : .create, askFaceID: askFaceID)
            screen = .locked
        } catch {
            // Trousseau momentanément illisible : surtout ne pas proposer de recréer un coffre.
            screen = .unavailable(error.localizedDescription)
        }
    }

    private func prepare(_ key: SymmetricKey, isNew: Bool) async throws -> (Int, Int, Int) {
        let root = root
        let loaded = try await Task.detached(priority: .userInitiated) { () throws -> (VaultStore, [VaultItem], Int) in
            if isNew { try? FileManager.default.removeItem(at: root) }   // restes illisibles d'une ancienne installation
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                    attributes: [.protectionKey: FileProtectionType.complete])
            // Exclu de la sauvegarde iCloud : sans les clés de cet iPhone, elle serait illisible.
            var folder = root
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            let store = try VaultStore(root: root, cipher: VaultCipher(masterKey: key))
            let content = try store.loadItems()
            return (store, content.items, content.damaged)
        }.value
        try Task.checkCancellation()   // refermé entre-temps
        if isNew {
            BiometricKey.delete()
            UserDefaults.standard.set(false, forKey: Settings.faceID)
        }
        store = loaded.0
        items = loaded.1
        if loaded.2 > 0 { message = "\(loaded.2) élément(s) abîmé(s) ne peuvent pas être lus." }
        return (count(.photo), count(.video), count(.document))
    }

    private func opened(isNew: Bool) {
        withAnimation(.easeOut(duration: 0.35)) { screen = .open }
        guard isNew else { return }
        if BiometricKey.isAvailable { setFaceID(true) }
        say("Votre coffre est prêt. Important : personne ne peut retrouver un code oublié. "
            + "Pensez à faire une sauvegarde (Réglages) : c'est le seul moyen de récupérer vos fichiers si vous changez d'iPhone ou supprimez l'app.")
    }

    func close(manually: Bool = false) {
        guard store != nil || screen == .open else { return }
        task?.cancel()
        task = nil
        work = nil
        store = nil
        items = []
        originals = []
        sharedFiles = nil
        message = nil
        ThumbnailCache.shared.removeAll()
        ClearArea.wipe()
        refresh(askFaceID: !manually)
    }

    func scenePhaseChanged(to phase: ScenePhase) {
        switch phase {
        case .active:
            if let leftAt, Self.uptime() - leftAt >= UserDefaults.standard.double(forKey: Settings.autoLock) { close() }
            leftAt = nil
            PrivacyShield.hide()
            if case .unavailable = screen { refresh() }
            if screen == .locked { lock.appBecameActive() }
        case .inactive:
            if screen == .open { PrivacyShield.show() }
        case .background:
            if screen == .open {
                PrivacyShield.show()
                leftAt = Self.uptime()
                if UserDefaults.standard.double(forKey: Settings.autoLock) == 0 { close() }
            } else if screen == .locked {
                // Ouverture en cours d'animation : on referme.
                store = nil
                items = []
                refresh()
            }
        @unknown default: break
        }
    }

    /// Message affiché une fois la transition d'écran terminée (sinon iOS l'ignorerait).
    private func say(_ text: String) {
        Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            if screen == .open { message = text }
        }
    }

    // MARK: Contenu

    func count(_ kind: ItemKind) -> Int { items.filter { $0.kind == kind }.count }

    func rename(_ item: VaultItem, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let store, !clean.isEmpty else { return }
        // On garde l'extension, sinon l'iPhone ne saurait plus ouvrir le fichier.
        let ext = (item.name as NSString).pathExtension
        let full = ext.isEmpty || clean.lowercased().hasSuffix(".\(ext.lowercased())") ? clean : "\(clean).\(ext)"
        do {
            let renamed = try store.rename(item, to: full)
            if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = renamed }
        } catch { message = error.localizedDescription }
    }

    func delete(_ selection: [VaultItem]) {
        guard let store else { return }
        for item in selection {
            do {
                try store.delete(item)
                items.removeAll { $0.id == item.id }
            } catch { message = error.localizedDescription }
        }
    }

    // MARK: Ajouts

    func addPhotos(_ picks: [PhotosPickerItem]) {
        add(count: picks.count, file: { index in
            guard let media = try await picks[index].loadTransferable(type: PickedMedia.self) else { throw CocoaError(.fileReadUnknown) }
            return media.url
        }, done: { [weak self] succeeded in
            self?.originals = succeeded.compactMap { picks[$0].itemIdentifier }
        })
    }

    func addFiles(_ urls: [URL]) {
        add(count: urls.count, file: { index in try Media.copyFromFiles(urls[index]) })
    }

    func addScan(_ pages: [UIImage]) {
        guard !pages.isEmpty else { return }
        add(count: 1, file: { _ in try Media.pdf(from: pages) })
    }

    private func add(count: Int, file: @escaping @Sendable (Int) async throws -> URL,
                     done: (([Int]) -> Void)? = nil) {
        guard let store, count > 0, work == nil else { return }
        work = Work(label: "Chiffrement…", fraction: 0)
        task = Task { [weak self] in
            var succeeded: [Int] = []
            var failure: Error?
            for index in 0..<count {
                self?.work = Work(label: count > 1 ? "Chiffrement \(index + 1) / \(count)" : "Chiffrement…",
                                  fraction: count > 1 ? Double(index) / Double(count) : nil)
                do {
                    let item = try await Self.encrypt(into: store) { try await file(index) }
                    guard !Task.isCancelled else { return }
                    self?.items.insert(item, at: 0)
                    succeeded.append(index)
                } catch {
                    if Task.isCancelled { return }   // coffre refermé pendant l'ajout
                    failure = error
                }
            }
            guard let self else { return }
            self.work = nil
            if let failure {
                self.message = "\(count - succeeded.count) fichier(s) sur \(count) n'ont pas pu être ajoutés : \(failure.localizedDescription)"
                return   // en cas de souci, on ne propose surtout pas d'effacer des originaux
            }
            done?(succeeded)
        }
    }

    /// Copie, vignette, chiffrement, puis effacement de la copie en clair. Hors du fil principal.
    private nonisolated static func encrypt(into store: VaultStore, file: @Sendable () async throws -> URL) async throws -> VaultItem {
        let clear = try await file()
        defer { ClearArea.remove(clear) }
        let thumbnail = await Media.thumbnail(of: clear)
        return try store.add(file: clear, name: clear.lastPathComponent, thumbnail: thumbnail)
    }

    func deleteOriginals() {
        let identifiers = originals
        originals = []
        Task {
            do {
                let count = try await Media.deleteOriginals(identifiers)
                message = count == 0
                    ? "iOS n'a pas donné accès à ces photos. Supprimez-les vous-même dans l'app Photos."
                    : "Originaux supprimés. Ils restent 30 jours dans « Supprimés récemment » : videz cet album dans Photos pour les effacer vraiment."
            } catch { /* refus dans la fenêtre d'iOS : les photos restent en place */ }
        }
    }

    // MARK: Export et sauvegarde

    func export(_ selection: [VaultItem]) {
        run("Préparation…") { store, _ in
            try selection.map { item in
                let url = try ClearArea.newFile(named: item.name)
                try store.decrypt(item, to: url)
                return url
            }
        } then: { [weak self] urls in self?.sharedFiles = SharedFiles(urls: urls) }
    }

    func backup(password: String) {
        run("Sauvegarde…") { store, progress in
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            let url = try ClearArea.newFile(named: "Sauvegarde \(formatter.string(from: Date())).coffre")
            try VaultBackup.export(store, password: password, to: url, progress: progress)
            return [url]
        } then: { [weak self] urls in self?.sharedFiles = SharedFiles(urls: urls) }
    }

    func restore(from source: URL, password: String) {
        run("Restauration…") { store, progress in
            let copy = try Media.copyFromFiles(source)
            defer { ClearArea.remove(copy) }
            let result = try VaultBackup.restore(from: copy, password: password, into: store, progress: progress)
            return (result, try store.loadItems().items)
        } then: { [weak self] result, items in
            self?.items = items
            self?.message = "\(result.added) élément(s) restauré(s)" + (result.skipped > 0 ? ", \(result.skipped) déjà présent(s)." : ".")
        }
    }

    private func run<T>(_ label: String,
                        _ body: @escaping @Sendable (VaultStore, @escaping (Double) -> Void) throws -> T,
                        then: @escaping (T) -> Void) {
        guard let store, work == nil else { return }
        work = Work(label: label, fraction: nil)
        let started = Self.uptime()
        /// Laisse aux Réglages le temps de se fermer avant d'afficher le résultat.
        let settle = { try await Task.sleep(nanoseconds: UInt64(max(0, 0.8 - (AppModel.uptime() - started)) * 1_000_000_000)) }
        task = Task { [weak self] in
            do {
                let result = try await Self.offMain {
                    var last = 0.0
                    return try body(store) { value in
                        guard value - last > 0.01 else { return }
                        last = value
                        Task { @MainActor in if self?.work != nil { self?.work?.fraction = value } }
                    }
                }
                try await settle()
                self?.work = nil
                then(result)
            } catch {
                try? await settle()
                guard !Task.isCancelled else { return }
                self?.work = nil
                self?.message = error.localizedDescription
            }
        }
    }

    private nonisolated static func offMain<T>(_ body: @Sendable () throws -> T) async throws -> T { try body() }

    // MARK: Réglages

    func setFaceID(_ enabled: Bool) {
        guard let store else { return }
        do {
            if enabled { try BiometricKey.save(store.cipher.masterKey) } else { BiometricKey.delete() }
            UserDefaults.standard.set(enabled, forKey: Settings.faceID)
        } catch { message = error.localizedDescription }
    }

    /// Écran de changement de code : vérifie d'abord l'ancien code (ou Face ID).
    func makeCodeChange(finished: @escaping () -> Void) -> LockModel {
        let model = LockModel(auth: auth, flow: .change)
        model.finished = { [weak self] _ in
            finished()
            self?.say("Votre nouveau code est enregistré.")
        }
        model.begin(.unlock)
        return model
    }

    func eraseEverything() {
        do {
            try auth.erase()
            BiometricKey.delete()
            UserDefaults.standard.set(false, forKey: Settings.faceID)
            try? FileManager.default.removeItem(at: root)
            close()
        } catch { message = error.localizedDescription }
    }
}

struct SharedFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
}
