// Coffre/Views/Theme.swift
import SwiftUI

/// Intérieur du coffre : mêmes verts que la carte « Accès autorisé ».
enum Theme {
    static let background = DoorRenderer.RGB.interior.color()
    static let panel = Color(red: 0.055, green: 0.145, blue: 0.098)
    static let border = DoorRenderer.RGB.green.color(0.28)
    static let accent = Color(red: 0.30, green: 0.88, blue: 0.52)
    static let text = Color.white
    static let secondary = Color(red: 0.62, green: 0.78, blue: 0.69)
    static let danger = Color(red: 1.0, green: 0.42, blue: 0.44)
}
