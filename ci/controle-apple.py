#!/usr/bin/env python3
# ci/controle-apple.py
# Vérifie en quelques secondes, avant le long build Mac, que la clé API est acceptée par Apple
# et que l'app existe dans App Store Connect. N'affiche jamais les secrets. Lecture seule.
# Variables nécessaires : ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8_BASE64
import base64
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

BUNDLE_ID = "com.crix.coffre"


def stop(message):
    print(f"::error::{message}")
    sys.exit(1)


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def der_to_raw(der):
    """Signature openssl (DER) vers le format JWT (r et s sur 32 octets chacun)."""
    pos = 2
    out = b""
    for _ in range(2):
        length = der[pos + 1]
        out += der[pos + 2:pos + 2 + length].lstrip(b"\0").rjust(32, b"\0")
        pos += 2 + length
    return out


def make_token(key_id, issuer, pem):
    now = int(time.time())
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    claims = {"iss": issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    text = ".".join(b64url(json.dumps(part).encode()) for part in (header, claims))
    with tempfile.NamedTemporaryFile() as key:   # lisible par nous seuls, effacé aussitôt
        key.write(pem)
        key.flush()
        result = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key.name], input=text.encode(), capture_output=True)
    if result.returncode != 0:
        stop("ASC_KEY_P8_BASE64 ne contient pas une clé valide. Refaire la commande base64 sur le fichier .p8.")
    return f"{text}.{b64url(der_to_raw(result.stdout))}"


def main():
    values = {name: os.environ.get(name, "") for name in ("ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8_BASE64")}
    for name, value in values.items():
        if not value.strip():
            stop(f"Secret {name} manquant ou vide.")
        if name != "ASC_KEY_P8_BASE64" and value != value.strip():
            stop(f"Secret {name} : espace ou retour à la ligne en trop, le recréer.")
    try:
        pem = base64.b64decode("".join(values["ASC_KEY_P8_BASE64"].split()), validate=True)
    except ValueError:
        stop("ASC_KEY_P8_BASE64 n'est pas du base64. Refaire la commande base64 sur le fichier .p8.")
    if b"BEGIN PRIVATE KEY" not in pem:
        stop("ASC_KEY_P8_BASE64 ne correspond pas à un fichier .p8.")

    token = make_token(values["ASC_KEY_ID"], values["ASC_ISSUER_ID"], pem)
    request = urllib.request.Request(
        f"https://api.appstoreconnect.apple.com/v1/apps?filter[bundleId]={BUNDLE_ID}&fields[apps]=bundleId",
        headers={"Authorization": f"Bearer {token}"})
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            apps = json.load(response)["data"]
    except urllib.error.HTTPError as error:
        if error.code == 401:
            stop("Apple refuse la clé : ASC_KEY_ID, ASC_ISSUER_ID et le fichier .p8 ne vont pas ensemble, ou la clé a été révoquée.")
        if error.code == 403:
            stop("Clé reconnue mais accès refusé : rôle insuffisant (choisir Admin) ou contrat Apple à accepter dans App Store Connect.")
        stop(f"Apple répond une erreur {error.code}.")
    except urllib.error.URLError as error:
        stop(f"App Store Connect injoignable : {error.reason}")

    print("Clé API acceptée par Apple.")
    if not any(app["attributes"]["bundleId"] == BUNDLE_ID for app in apps):
        stop(f"La clé est bonne, mais aucune app {BUNDLE_ID} n'existe dans App Store Connect : la créer (Apps > + > Nouvelle app).")
    print(f"App {BUNDLE_ID} trouvée : prêt pour l'envoi.")


if __name__ == "__main__":
    main()
