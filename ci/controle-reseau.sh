#!/bin/bash
# ci/controle-reseau.sh
# Verrou anti-espionnage : Coffre ne doit contenir AUCUN code réseau.
# Si une de ces API apparaît dans le code de l'app, le build échoue.
# Pour autoriser volontairement un jour une exception, il faudra modifier CE fichier.
set -uo pipefail

INTERDITS=(
  'URLSession' 'URLRequest' 'NSURLConnection' 'URLSessionWebSocketTask'
  'import Network' 'NWConnection' 'NWListener' 'NWPathMonitor'
  'CFStream' 'Socket' 'socket\(' 'getaddrinfo'
  'import WebKit' 'WKWebView' 'SFSafariViewController' 'ASWebAuthenticationSession'
  'import CloudKit' 'CKContainer' 'MultipeerConnectivity' 'NSUbiquitous'
  'https?://' 'ftp://' 'wss?://'
  'contentsOf: *URL\(string'
)

MOTIF=$(IFS='|'; echo "${INTERDITS[*]}")
TROUVE=$(grep -rnE "$MOTIF" Coffre --include='*.swift' --include='*.plist' --include='*.m' --include='*.c' 2>/dev/null)

if [ -n "$TROUVE" ]; then
  echo "::error::Code réseau détecté dans Coffre : build refusé."
  echo "$TROUVE"
  exit 1
fi

# Aucune bibliothèque externe (Swift Package, CocoaPods) ne doit être ajoutée non plus.
if grep -qE "^ *packages:|Package\.swift" project.yml 2>/dev/null || [ -f Podfile ] || [ -f Package.swift ]; then
  echo "::error::Dépendance externe détectée (packages / Podfile) : build refusé."
  exit 1
fi

echo "Contrôle réseau OK : aucun code réseau ni dépendance externe dans l'app."
