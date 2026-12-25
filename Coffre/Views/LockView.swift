// Coffre/Views/LockView.swift
import SwiftUI

/// Écran d'ouverture : la porte animée et le clavier à chiffres.
struct LockView: View {
    @ObservedObject var lock: LockModel
    /// Présent seulement pour le changement de code (bouton Annuler).
    let onCancel: (() -> Void)?

    private let keyHeight: CGFloat = 52
    private let keyGap: CGFloat = 9
    private var keypadHeight: CGFloat { 4 * keyHeight + 3 * keyGap }

    var body: some View {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let size = CGSize(width: geometry.size.width, height: geometry.size.height + insets.top + insets.bottom)
            let bottom = max(insets.bottom, 14) + 6
            let layout = DoorRenderer.Layout(size: size, top: insets.top, keypadHeight: keypadHeight + bottom)

            ZStack(alignment: .bottom) {
                TimelineView(.animation(minimumInterval: nil, paused: !lock.animating)) { timeline in
                    let time = lock.animating ? timeline.date : Date()
                    Canvas { context, _ in
                        DoorRenderer(scene: lock.scene, layout: layout, t: time.timeIntervalSinceReferenceDate).draw(in: &context)
                    }
                }
                .frame(width: size.width, height: size.height)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: accessibilityText))
                .onTapGesture { lock.skipOpening() }

                keypad
                    .frame(maxWidth: 330)
                    .padding(.bottom, bottom)
                    .opacity(lock.keypadVisible ? (lock.waiting ? 0.35 : 1) : 0)
                    .offset(y: lock.keypadVisible ? 0 : 60)
                    .animation(.easeIn(duration: 0.3), value: lock.keypadVisible)
                    .allowsHitTesting(lock.keypadVisible)
            }
            .frame(width: size.width, height: size.height)
            .offset(x: 0, y: -insets.top)   // le dessin couvre aussi l'encoche et le bas de l'écran
        }
        .overlay(alignment: .topLeading) {
            if let onCancel {
                Button("Annuler", action: onCancel)
                    .foregroundStyle(DoorRenderer.RGB.ink.color(0.8))
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
            }
        }
        .preferredColorScheme(.light)
        .onAppear { lock.appBecameActive() }
    }

    private var accessibilityText: String {
        "\(lock.scene.title). \(lock.scene.subtitle). \(lock.scene.digits.count) chiffres saisis sur \(PasscodeRules.length)."
    }

    private var keypad: some View {
        VStack(spacing: keyGap) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: keyGap) {
                    ForEach(1..<4, id: \.self) { column in digitKey(row * 3 + column) }
                }
            }
            HStack(spacing: keyGap) {
                if lock.faceIDEnabled {
                    iconKey("faceid", label: "Ouvrir avec Face ID") { lock.useFaceID() }
                } else {
                    Color.clear.frame(height: keyHeight)
                }
                digitKey(0)
                iconKey("delete.left", label: "Effacer") { lock.deleteLast() }
            }
        }
    }

    private func digitKey(_ digit: Int) -> some View {
        Button { lock.press(digit) } label: {
            Text(verbatim: "\(digit)").font(.system(size: 25, weight: .semibold))
        }
        .buttonStyle(KeyStyle(height: keyHeight, filled: true))
        .disabled(lock.waiting)
    }

    private func iconKey(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 22, weight: .medium))
        }
        .buttonStyle(KeyStyle(height: keyHeight, filled: false))
        .accessibilityLabel(Text(verbatim: label))
    }
}

private struct KeyStyle: ButtonStyle {
    let height: CGFloat
    let filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(DoorRenderer.RGB.ink.color(0.9))
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(configuration.isPressed ? DoorRenderer.RGB.cyan.color(0.28) : Color.white.opacity(filled ? 0.9 : 0))
                    .shadow(color: Color.black.opacity(filled ? 0.10 : 0), radius: 3, x: 0, y: 1.5)
            )
            .contentShape(Rectangle())
    }
}
