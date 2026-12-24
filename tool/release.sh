#!/usr/bin/env bash
# Publica una versión: compila el APK, crea el release en GitHub y sube el changelog a Firestore.
#
# Uso: tool/release.sh [ruta/al/RoloStream.ipa] [--mandatory]
#
# Antes:
#   1. Sube `version:` en pubspec.yaml (y `appVersion` en lib/ui/screens/about_screen.dart).
#   2. Escribe release/notes/<versión>.md (una novedad por línea con "-").
#   3. Haz commit y push de esos cambios.
# Requiere `gh` autenticado y la cuenta de servicio de Firebase (ver tool/publish_changelog.py).
set -euo pipefail
cd "$(dirname "$0")/.."

REPO=PelisEcno/Rolo-Stream
VERSION=$(sed -nE 's/^version: *([0-9]+\.[0-9]+\.[0-9]+).*/\1/p' pubspec.yaml)
NOTES=release/notes/$VERSION.md
IPA=""
FLAGS=()
for a in "$@"; do
  case "$a" in
    --mandatory) FLAGS+=(--mandatory) ;;
    *.ipa) IPA=$a ;;
    *) echo "Argumento desconocido: $a" >&2; exit 1 ;;
  esac
done

[ -f "$NOTES" ] || { echo "Falta $NOTES" >&2; exit 1; }
grep -q "const appVersion = '$VERSION'" lib/ui/screens/about_screen.dart \
  || { echo "appVersion de about_screen.dart no es $VERSION" >&2; exit 1; }
[ -z "$(git status --porcelain -- pubspec.yaml "$NOTES" lib)" ] \
  || { echo "Haz commit de los cambios antes de publicar" >&2; exit 1; }
if gh release view "v$VERSION" --repo "$REPO" >/dev/null 2>&1; then
  echo "El release v$VERSION ya existe" >&2; exit 1
fi
[ -f android/key.properties ] \
  || echo "AVISO: sin android/key.properties el APK se firma con la clave debug de esta máquina." >&2

flutter build apk --release
APK=build/RoloStream-$VERSION.apk
cp build/app/outputs/flutter-apk/app-release.apk "$APK"

ASSETS=("$APK")
[ -n "$IPA" ] && { cp "$IPA" "build/RoloStream-$VERSION.ipa"; ASSETS+=("build/RoloStream-$VERSION.ipa"); }

gh release create "v$VERSION" "${ASSETS[@]}" --repo "$REPO" \
  --title "RoloStream $VERSION" --notes-file "$NOTES" --target "$(git rev-parse HEAD)"

SA=${FIREBASE_SA:-$HOME/.config/rolostream/firebase-sa.json}
if [ -f "$SA" ]; then
  python3 tool/publish_changelog.py "$VERSION" "${FLAGS[@]}"
else
  # La app muestra igual la descripción del release; se puede subir después con
  # python3 tool/publish_changelog.py $VERSION
  echo "AVISO: sin cuenta de servicio ($SA) no se subió el changelog a Firestore." >&2
fi
echo "Listo: https://github.com/$REPO/releases/tag/v$VERSION"
