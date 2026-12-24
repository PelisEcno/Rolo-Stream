#!/usr/bin/env python3
"""Sube las novedades de una versión a Firestore (colección `changelog`, documento = versión).

Uso:
    python3 tool/publish_changelog.py 1.1.0 [--mandatory]

Lee release/notes/<versión>.md (una novedad por línea que empiece con "-").
Credenciales: el JSON de una cuenta de servicio de Firebase (Configuración del proyecto →
Cuentas de servicio → Generar nueva clave privada), en $FIREBASE_SA o en
~/.config/rolostream/firebase-sa.json. Nunca dentro del repo.

Solo usa la biblioteca estándar y `openssl` para firmar el JWT.
"""
import base64
import datetime
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.parse
import urllib.request

PROJECT = "rolostream-f12e5"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def access_token(sa: dict) -> str:
    now = int(time.time())
    header = b64url(json.dumps({"alg": "RS256", "typ": "JWT"}).encode())
    claims = b64url(json.dumps({
        "iss": sa["client_email"],
        "scope": "https://www.googleapis.com/auth/datastore",
        "aud": sa["token_uri"],
        "iat": now,
        "exp": now + 600,
    }).encode())
    unsigned = f"{header}.{claims}".encode()
    with tempfile.NamedTemporaryFile("w", suffix=".pem", delete=False) as key:
        key.write(sa["private_key"])
        key_path = key.name
    try:
        os.chmod(key_path, 0o600)
        sig = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", key_path],
            input=unsigned, capture_output=True, check=True,
        ).stdout
    finally:
        os.remove(key_path)
    body = urllib.parse.urlencode({
        "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
        "assertion": f"{unsigned.decode()}.{b64url(sig)}",
    }).encode()
    with urllib.request.urlopen(urllib.request.Request(sa["token_uri"], data=body)) as res:
        return json.load(res)["access_token"]


def read_notes(version: str) -> list:
    path = os.path.join(ROOT, "release", "notes", f"{version}.md")
    with open(path, encoding="utf-8") as f:
        notes = [l.strip()[1:].strip() for l in f if l.strip().startswith("-")]
    if not notes:
        sys.exit(f"{path} no tiene novedades (líneas que empiecen con '-')")
    return notes


def main() -> None:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if len(args) != 1:
        sys.exit(__doc__)
    version = args[0].lstrip("v")
    mandatory = "--mandatory" in sys.argv
    sa_path = os.environ.get("FIREBASE_SA") or os.path.expanduser("~/.config/rolostream/firebase-sa.json")
    try:
        with open(sa_path, encoding="utf-8") as f:
            sa = json.load(f)
    except FileNotFoundError:
        sys.exit(f"Falta la cuenta de servicio: {sa_path} (o define FIREBASE_SA)")

    notes = read_notes(version)
    doc = {"fields": {
        "version": {"stringValue": version},
        "date": {"timestampValue": datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z")},
        "notes": {"arrayValue": {"values": [{"stringValue": n} for n in notes]}},
        "mandatory": {"booleanValue": mandatory},
    }}
    url = (f"https://firestore.googleapis.com/v1/projects/{PROJECT}/databases/(default)"
           f"/documents/changelog/{urllib.parse.quote(version)}")
    req = urllib.request.Request(
        url, data=json.dumps(doc).encode(), method="PATCH",
        headers={"Authorization": f"Bearer {access_token(sa)}", "Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req) as res:
        res.read()
    print(f"Changelog {version} publicado ({len(notes)} novedades{', obligatoria' if mandatory else ''}).")


if __name__ == "__main__":
    main()
