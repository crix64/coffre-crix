#!/bin/bash
# ci/testflight.sh
# Archive l'app (signature ad hoc, aucun certificat à créer) puis l'envoie sur TestFlight
# (Apple signe à l'envoi). Même méthode que Pointage. Utilisé par GitHub Actions et Codemagic.
#
# Variables nécessaires : ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8_BASE64
# Facultatif : BUILD_NUMBER (par défaut : minutes depuis 1970, commun à GitHub et Codemagic)
set -uo pipefail

: "${ASC_KEY_ID:=}" "${ASC_ISSUER_ID:=}" "${ASC_KEY_P8_BASE64:=}"
if [ -z "$ASC_KEY_ID" ] || [ -z "$ASC_ISSUER_ID" ] || [ -z "$ASC_KEY_P8_BASE64" ]; then
  echo "::error::Secrets ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_P8_BASE64 manquants."
  exit 1
fi

WORK="${RUNNER_TEMP:-/tmp}/coffre-ci"
rm -rf "$WORK" && mkdir -p "$WORK/keys"
KEY="$WORK/keys/AuthKey_$ASC_KEY_ID.p8"
echo "$ASC_KEY_P8_BASE64" | base64 --decode > "$KEY"
AUTH=(-allowProvisioningUpdates
      -authenticationKeyPath "$KEY"
      -authenticationKeyID "$ASC_KEY_ID"
      -authenticationKeyIssuerID "$ASC_ISSUER_ID")

BUILD_NUMBER="${BUILD_NUMBER:-$(( $(date +%s) / 60 ))}"
ARCHIVE="$WORK/Coffre.xcarchive"
echo "Numéro de build : $BUILD_NUMBER"

echo "### Archive (signature ad hoc)"
xcodebuild archive \
  -project Coffre.xcodeproj \
  -scheme Coffre \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  "${AUTH[@]}" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="-" \
  AD_HOC_CODE_SIGNING_ALLOWED=YES \
  PROVISIONING_PROFILE_SPECIFIER="" \
  PROVISIONING_PROFILE="" \
  > "$WORK/archive.log" 2>&1
STATUS=$?
grep -E "error:|warning: .*(provision|sign)|\*\* ARCHIVE" "$WORK/archive.log" | sort -u | head -60
if [ $STATUS -ne 0 ]; then tail -60 "$WORK/archive.log"; exit $STATUS; fi

echo "### Envoi sur TestFlight"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportOptionsPlist ExportOptions.plist \
  -exportPath "$WORK/export" \
  "${AUTH[@]}" \
  > "$WORK/export.log" 2>&1
STATUS=$?
grep -E "error|Upload succeeded|EXPORT (SUCCEEDED|FAILED)|\*\* " "$WORK/export.log" | head -40
[ $STATUS -eq 0 ] || tail -60 "$WORK/export.log"
exit $STATUS
