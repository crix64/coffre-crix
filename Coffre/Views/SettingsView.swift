// Coffre/Views/SettingsView.swift
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Settings.faceID) private var faceID = false
    @AppStorage(Settings.masked) private var masked = false
    @AppStorage(Settings.autoLock) private var autoLock = 0.0

    @State private var codeChange: LockModel?
    @State private var askBackupPassword = false
    @State private var password = ""
    @State private var confirmation = ""
    @State private var showRestoreFile = false
    @State private var restoreFile: URL?
    @State private var askErase = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Ouverture") {
                    if BiometricKey.isAvailable {
                        Toggle("Face ID", isOn: Binding(get: { faceID }, set: { app.setFaceID($0) }))
                    }
                    Toggle("Masquer le code tapé", isOn: $masked)
                    Picker("Verrouillage auto", selection: $autoLock) {
                        Text("Dès que je quitte l'app").tag(0.0)
                        Text("Après 30 secondes").tag(30.0)
                        Text("Après 2 minutes").tag(120.0)
                    }
                    Button("Changer le code") {
                        codeChange = app.makeCodeChange { codeChange = nil; dismiss() }
                    }
                }
                Section {
                    Button("Sauvegarder le coffre") { password = ""; confirmation = ""; askBackupPassword = true }
                    Button("Restaurer une sauvegarde") { showRestoreFile = true }
                } header: { Text("Sauvegarde") } footer: {
                    Text("Vos fichiers n'existent que sur cet iPhone, et la sauvegarde iCloud ne les contient pas. Si vous supprimez l'app, perdez l'iPhone ou en changez, seule une sauvegarde Coffre permet de les retrouver. Rangez-la ailleurs (NAS, ordinateur) et retenez son mot de passe.")
                }
                Section {
                    Button("Tout effacer", role: .destructive) { askErase = true }
                } footer: { Text("Chiffrement AES-256. Aucune connexion Internet, aucun compte.") }
            }
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("OK") { dismiss() } } }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .fullScreenCover(item: $codeChange) { change in
            LockView(lock: change, onCancel: { codeChange = nil })
        }
        .alert("Mot de passe de la sauvegarde", isPresented: $askBackupPassword) {
            SecureField("10 caractères minimum", text: $password)
            SecureField("Le même, pour vérifier", text: $confirmation)
            Button("Annuler", role: .cancel) {}
            Button("Sauvegarder") { startBackup() }
        } message: { Text("Sans lui, la sauvegarde sera impossible à ouvrir.") }
        .fileImporter(isPresented: $showRestoreFile, allowedContentTypes: [.data]) { result in
            if case .success(let url) = result { password = ""; restoreFile = url }
        }
        .alert("Mot de passe de cette sauvegarde", isPresented: Binding(get: { restoreFile != nil }, set: { if !$0 { restoreFile = nil } })) {
            SecureField("Mot de passe", text: $password)
            Button("Annuler", role: .cancel) {}
            Button("Restaurer") {
                if let restoreFile { app.restore(from: restoreFile, password: password); dismiss() }
            }
        }
        .confirmationDialog("Effacer tout le coffre ?", isPresented: $askErase, titleVisibility: .visible) {
            Button("Tout effacer définitivement", role: .destructive) { dismiss(); app.eraseEverything() }
        } message: { Text("Tous les fichiers et le code seront détruits. C'est irréversible.") }
        .alert("Sauvegarde", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: { Text(verbatim: problem ?? "") }
    }

    private func startBackup() {
        if password.count < VaultBackup.minimumPasswordLength { problem = VaultError.shortPassword.localizedDescription }
        else if password != confirmation { problem = "Les deux mots de passe sont différents." }
        else { app.backup(password: password); dismiss() }
    }
}
