// Coffre/App/LockModel.swift
import CryptoKit
import SwiftUI
import UIKit

/// Logique de l'écran d'ouverture : saisie, vérification, Face ID, attente après trop d'essais.
/// Sert aussi à créer le code et à le changer.
@MainActor
final class LockModel: ObservableObject, Identifiable {
    enum Mode: Equatable { case unlock, create, confirm(String) }
    enum Flow { case open, change }

    @Published private(set) var scene = DoorScene()
    @Published private(set) var animating = false
    @Published private(set) var waiting = false       // trop d'essais : clavier bloqué
    @Published private(set) var faceIDEnabled = false

    /// Ouvre les fichiers avec la clé et renvoie le nombre de photos, vidéos et documents.
    var prepare: ((SymmetricKey, Bool) async throws -> (Int, Int, Int))?
    var finished: ((Bool) -> Void)?

    private let auth: VaultAuth
    private let flow: Flow
    private var mode = Mode.unlock
    private var changedKey: SymmetricKey?
    private var session = 0            // change à chaque remise à zéro : périme les minuteries en cours
    private var running: Task<Void, Never>?
    private var busy = false
    private var askedFaceID = false
    private var isNewVault = false

    init(auth: VaultAuth, flow: Flow) {
        self.auth = auth
        self.flow = flow
    }

    private var now: TimeInterval { Date().timeIntervalSinceReferenceDate }

    var keypadVisible: Bool {
        if case .opening = scene.phase { return false }
        return true
    }

    // MARK: Cycle de vie

    /// `askFaceID` : faux après un verrouillage manuel, sinon Face ID rouvrirait aussitôt.
    func begin(_ newMode: Mode, askFaceID: Bool = true) {
        session += 1
        running?.cancel()
        mode = newMode
        busy = false
        waiting = false
        askedFaceID = !askFaceID
        isNewVault = false
        changedKey = nil
        animating = false
        scene = DoorScene()
        scene.masked = UserDefaults.standard.bool(forKey: Settings.masked)
        faceIDEnabled = newMode == .unlock && UserDefaults.standard.bool(forKey: Settings.faceID) && BiometricKey.isAvailable
        showPrompt()
        if newMode == .unlock { checkLockout() }
    }

    func appBecameActive() {
        guard UIApplication.shared.applicationState == .active, faceIDEnabled, !askedFaceID, scene.digits.isEmpty else { return }
        useFaceID()
    }

    private func showPrompt(error: String? = nil) {
        switch mode {
        case .unlock:
            scene.title = flow == .change ? "Code actuel" : "Entrez votre code"
            scene.subtitle = flow == .change ? "Pour vérifier que c'est bien vous" : "Coffre verrouillé"
        case .create:
            scene.title = flow == .change ? "Nouveau code" : "Créez votre code"
            scene.subtitle = "6 chiffres, à retenir absolument"
        case .confirm:
            scene.title = "Confirmez le code"
            scene.subtitle = "Tapez-le une deuxième fois"
        }
        scene.subtitleIsError = error != nil
        if let error { scene.subtitle = error }
    }

    // MARK: Clavier

    func press(_ digit: Int) {
        guard !busy, !waiting, scene.phase == .entry, !scene.isFull else { return }
        scene.type(digit, at: now)
        Haptics.tap()
        keepAnimating()
        if scene.isFull { submit() }
    }

    func deleteLast() {
        guard !busy, scene.phase == .entry, !scene.digits.isEmpty else { return }
        scene.deleteLast(at: now)
        Haptics.tap()
        keepAnimating()
    }

    private func submit() {
        let code = scene.code
        busy = true
        run {
            try await self.pause(0.4)       // laisse le dernier chiffre arriver
            switch self.mode {
            case .create:
                if PasscodeRules.isWeak(code) { try await self.deny("Trop facile à deviner, choisissez-en un autre") }
                else { self.next(.confirm(code)) }
            case .confirm(let first):
                if first != code {
                    self.mode = .create
                    try await self.deny("Les deux codes sont différents")
                } else { try await self.saveCode(code) }
            case .unlock:
                try await self.verify(code)
            }
        }
    }

    private func next(_ newMode: Mode) {
        mode = newMode
        scene.reset(at: now)
        scene.masked = UserDefaults.standard.bool(forKey: Settings.masked)
        showPrompt()
        busy = false
        keepAnimating()
    }

    private func verify(_ code: String) async throws {
        scene.check(at: now)
        keepAnimating()
        let auth = auth
        let started = now
        let result = await Task.detached(priority: .userInitiated) { Result { try auth.unlock(code: code) } }.value
        try Task.checkCancellation()
        try await pause(max(0, 0.45 - (now - started)))
        switch result {
        case .success(let key):
            try await accept(key)
        case .failure(VaultError.wrongCode):
            let left = (try? auth.attemptState().triesLeft) ?? 0
            let detail = left > 0 ? " · \(left) essai\(left > 1 ? "s" : "") restant\(left > 1 ? "s" : "")" : ""
            try await deny("Code incorrect\(detail)")
            checkLockout()
        case .failure(let error):
            try await deny(error.localizedDescription)
            checkLockout()
        }
    }

    private func saveCode(_ code: String) async throws {
        scene.check(at: now)
        keepAnimating()
        let auth = auth
        let existing = changedKey
        let key = try await Task.detached(priority: .userInitiated) { () throws -> SymmetricKey in
            if let existing { try auth.setCode(code, for: existing); return existing }
            return try auth.create(code: code)
        }.value
        try Task.checkCancellation()
        if flow == .change { Haptics.success(); finished?(false); return }
        isNewVault = true
        try await open(with: key)
    }

    /// Identité prouvée (code ou Face ID).
    private func accept(_ key: SymmetricKey) async throws {
        if flow == .change {
            changedKey = key
            faceIDEnabled = false
            next(.create)
        } else { try await open(with: key) }
    }

    // MARK: Face ID

    func useFaceID() {
        guard faceIDEnabled, !busy, scene.phase == .entry else { return }
        askedFaceID = true
        busy = true
        run {
            switch await BiometricKey.read() {
            case .key(let key):
                try Task.checkCancellation()
                try? self.auth.resetAttempts()
                self.waiting = false
                try await self.playFaceIDDigits()
                try await self.accept(key)
            case .cancelled:
                self.busy = false
            case .invalidated:
                self.faceIDEnabled = false
                UserDefaults.standard.set(false, forKey: Settings.faceID)
                self.showPrompt(error: "Face ID a changé : entrez votre code")
                self.busy = false
            }
        }
    }

    /// Avec Face ID, les cases se remplissent toutes seules (points, jamais le vrai code) et le cadran tourne.
    private func playFaceIDDigits() async throws {
        scene.reset(at: now)
        scene.masked = true
        for _ in 0..<PasscodeRules.length {
            scene.type(0, at: now)
            keepAnimating()
            try await pause(0.07)
        }
        scene.check(at: now)
        keepAnimating()
        try await pause(0.25)
    }

    // MARK: Animations

    private func deny(_ reason: String) async throws {
        showPrompt(error: reason)
        scene.deny(at: now)
        Haptics.failure()
        keepAnimating()
        try await pause(DoorScene.Denied.end)
        scene.reset(at: now)
        showPrompt(error: reason)
        busy = false
        keepAnimating()
    }

    private func open(with key: SymmetricKey) async throws {
        let counts = try await prepare?(key, isNewVault) ?? (0, 0, 0)
        try Task.checkCancellation()
        scene.photos = counts.0
        scene.videos = counts.1
        scene.documents = counts.2
        if UIAccessibility.isReduceMotionEnabled { finish(); return }

        scene.open(at: now)
        keepAnimating()
        let o = DoorScene.Opening.self
        var elapsed = 0.0
        for i in 0..<8 {                                   // un clic par verrou
            try await pause(o.latch(i) - elapsed)
            elapsed = o.latch(i)
            Haptics.tick()
        }
        try await pause(o.shackle.start - elapsed)
        Haptics.tap()
        try await pause(o.card.start - o.shackle.start)
        Haptics.success()
        try await pause(o.end - o.card.start)
        finish()
    }

    /// Un appui pendant l'ouverture passe directement au contenu.
    func skipOpening() {
        guard let t = scene.openingTime(at: now), t > 0.3 else { return }
        finish()
    }

    private func finish() {
        session += 1
        running?.cancel()
        animating = false
        finished?(isNewVault)
    }

    private func keepAnimating() {
        animating = true
        let current = session
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            if current == session, !scene.isAnimating(at: now) { animating = false }
        }
    }

    // MARK: Attente après trop d'essais

    private func checkLockout() {
        let remaining = (try? auth.lockoutRemaining()) ?? 0
        guard remaining > 0 else {
            if waiting { waiting = false; showPrompt() }
            return
        }
        waiting = true
        scene.subtitle = "Trop d'essais · réessayez dans \(VaultError.duration(Int(remaining.rounded(.up))))"
        scene.subtitleIsError = true
        let current = session
        Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if current == session, scene.phase == .entry { checkLockout() }
        }
    }

    // MARK: Outils

    private func pause(_ seconds: Double) async throws {
        if seconds > 0 { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
        try Task.checkCancellation()
    }

    /// Une seule action à la fois ; `begin` et `finish` l'annulent.
    private func run(_ body: @escaping () async throws -> Void) {
        running?.cancel()
        running = Task {
            do { try await body() } catch {
                guard !Task.isCancelled else { return }
                try? await deny(error.localizedDescription)
            }
        }
    }
}

@MainActor
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let notice = UINotificationFeedbackGenerator()

    static func tap() { light.impactOccurred() }
    static func tick() { rigid.impactOccurred(intensity: 0.6) }
    static func success() { notice.notificationOccurred(.success) }
    static func failure() { notice.notificationOccurred(.error) }
}
