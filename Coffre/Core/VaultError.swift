// Coffre/Core/VaultError.swift
import Foundation

/// Erreurs du coffre, avec un message affichable tel quel.
enum VaultError: LocalizedError, Equatable {
    case wrongCode
    case lockedOut(seconds: Int)
    case weakCode
    case corrupted
    case missingVault
    case badBackup
    case wrongBackupPassword
    case shortPassword
    case notEnoughSpace
    case keychain(Int)

    var errorDescription: String? {
        switch self {
        case .wrongCode: return "Code incorrect."
        case .lockedOut(let s): return "Trop d'essais. Réessayez dans \(Self.duration(s))."
        case .weakCode: return "Code trop facile à deviner."
        case .corrupted: return "Ce fichier est abîmé et ne peut pas être déchiffré."
        case .missingVault: return "Aucun coffre sur cet iPhone."
        case .badBackup: return "Ce fichier n'est pas une sauvegarde Coffre valide, ou il est incomplet."
        case .wrongBackupPassword: return "Mot de passe de sauvegarde incorrect."
        case .shortPassword: return "Le mot de passe doit faire au moins \(VaultBackup.minimumPasswordLength) caractères."
        case .notEnoughSpace: return "Pas assez d'espace libre sur l'iPhone."
        case .keychain(let code): return "Le trousseau de l'iPhone a refusé l'opération (erreur \(code))."
        }
    }

    static func duration(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) s" }
        return String(format: "%d min %02d", seconds / 60, seconds % 60)
    }
}
