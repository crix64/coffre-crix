// Coffre/Services/PrivacyShield.swift
import SwiftUI
import UIKit

/// Cache le contenu dans le sélecteur d'apps : une fenêtre opaque au-dessus de tout, même des aperçus ouverts.
@MainActor
enum PrivacyShield {
    private static var window: UIWindow?

    static func show() {
        guard window == nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let shield = UIWindow(windowScene: scene)
        shield.windowLevel = .alert + 1
        shield.rootViewController = UIHostingController(rootView: ShieldView())
        shield.isHidden = false
        window = shield
    }

    static func hide() {
        window?.isHidden = true
        window = nil
    }
}

private struct ShieldView: View {
    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 64, weight: .regular))
                .foregroundStyle(Theme.accent)
        }
    }
}
