// Coffre/Scene/DoorScene.swift
import Foundation

/// Valeur animée : va de `from` à `to`, avec accélération douce ou léger rebond.
struct Tween: Equatable {
    enum Curve { case smooth, spring }
    var from: Double
    var to: Double
    var start: TimeInterval = 0
    var duration: TimeInterval = 0
    var curve: Curve = .smooth

    static func still(_ value: Double) -> Tween { Tween(from: value, to: value) }

    func value(at t: TimeInterval) -> Double {
        guard duration > 0 else { return to }
        let p = min(max((t - start) / duration, 0), 1)
        return from + (to - from) * (curve == .smooth ? Ease.smooth(p) : Ease.back(p))
    }
}

enum Ease {
    static func smooth(_ p: Double) -> Double { p * p * (3 - 2 * p) }
    static func out(_ p: Double) -> Double { 1 - pow(1 - p, 3) }
    /// Dépasse un peu la cible puis revient (comme un ressort).
    static func back(_ p: Double) -> Double { let q = p - 1; return 1 + 2.2 * q * q * q + 1.2 * q * q }
    /// Avancement 0…1 d'une étape qui commence à `start` et dure `duration`.
    static func step(_ t: Double, _ start: Double, _ duration: Double) -> Double { min(max((t - start) / duration, 0), 1) }
}

/// Tout l'état de l'écran d'ouverture. Aucune vue ici : juste des nombres en fonction du temps.
struct DoorScene: Equatable {
    struct Digit: Equatable { var value: Int; var time: TimeInterval }
    enum Phase: Equatable { case entry, checking(TimeInterval), denied(TimeInterval), opening(TimeInterval) }

    /// Déroulé de l'ouverture (secondes après la validation), calé sur la vidéo modèle.
    enum Opening {
        static let sweep = 0.30                                 // l'anneau passe au vert
        static func latch(_ i: Int) -> Double { 0.15 + 0.05 * Double(i) }   // les 8 verrous rentrent
        static let latchDuration = 0.14
        static let wheel = (start: 0.52, duration: 0.60)        // le volant tourne
        static let shackle = (start: 1.02, duration: 0.18)      // le cadenas s'ouvre
        static let doors = (start: 1.20, duration: 0.75)        // les deux battants s'écartent
        static let card = (start: 1.62, duration: 0.50)         // « Accès autorisé »
        static let zoom = (start: 2.85, duration: 0.50)         // on entre dans le coffre
        static let end = 3.35
    }
    enum Denied {
        static let hold = 0.55, fall = 0.06, end = 1.25
    }

    var title = "Entrez votre code"
    var subtitle = "Coffre verrouillé"
    var subtitleIsError = false
    var masked = false
    var digits: [Digit] = []
    var dial = Tween.still(0)
    var ring = Tween.still(0)
    var phase = Phase.entry
    var photos = 0, videos = 0, documents = 0

    var code: String { digits.map { String($0.value) }.joined() }
    var isFull: Bool { digits.count >= PasscodeRules.length }

    // MARK: Actions

    mutating func type(_ value: Int, at t: TimeInterval) {
        guard phase == .entry, !isFull else { return }
        digits.append(Digit(value: value, time: t))
        // Le cadran amène le chiffre tapé sous le repère (sauf si le code est masqué : il tourne au hasard).
        turnDial(to: masked ? Int.random(in: 0...9) : value, at: t)
        fillRing(at: t)
    }

    mutating func deleteLast(at t: TimeInterval) {
        guard phase == .entry, !digits.isEmpty else { return }
        digits.removeLast()
        turnDial(to: masked ? 0 : (digits.last?.value ?? 0), at: t)
        fillRing(at: t)
    }

    mutating func check(at t: TimeInterval) { phase = .checking(t) }

    mutating func deny(at t: TimeInterval) {
        phase = .denied(t)
        turnDial(to: 0, at: t + Denied.hold)
        ring = Tween(from: 1, to: 0, start: t + Denied.hold, duration: 0.45)
    }

    mutating func open(at t: TimeInterval) {
        phase = .opening(t)
        ring = .still(1)
    }

    /// Revient à la saisie, cases vides.
    mutating func reset(at t: TimeInterval) {
        phase = .entry
        digits = []
        turnDial(to: 0, at: t)
        fillRing(at: t)
    }

    private mutating func turnDial(to value: Int, at t: TimeInterval) {
        let current = dial.value(at: t)
        var delta = (-36 * Double(value) - current).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        dial = Tween(from: current, to: current + delta, start: t, duration: 0.42, curve: .spring)
    }

    private mutating func fillRing(at t: TimeInterval) {
        ring = Tween(from: ring.value(at: t), to: Double(digits.count) / Double(PasscodeRules.length), start: t, duration: 0.28)
    }

    // MARK: Lecture à un instant donné

    /// Vrai tant que quelque chose bouge : l'app ne redessine l'écran que dans ce cas.
    func isAnimating(at t: TimeInterval) -> Bool {
        if phase != .entry { return true }
        let ends = [dial.start + dial.duration, ring.start + ring.duration, (digits.last?.time ?? 0) + 0.25]
        return t < ends.max()! + 0.05
    }

    func openingTime(at t: TimeInterval) -> Double? {
        if case .opening(let start) = phase { return max(0, t - start) }
        return nil
    }
    func deniedTime(at t: TimeInterval) -> Double? {
        if case .denied(let start) = phase { return max(0, t - start) }
        return nil
    }
}
