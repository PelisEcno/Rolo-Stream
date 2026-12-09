#!/usr/bin/env bash
set -euo pipefail

REPOSITORY="PelisEcno/Rolo-Stream"
ASSET_BASE="${ROLOSTREAM_ASSET_BASE:-https://github.com/$REPOSITORY/releases/latest/download}"
ARCHIVE_URL="$ASSET_BASE/rolostream-linux-x86_64.tar.gz"
CHECKSUM_URL="$ARCHIVE_URL.sha256"
APP_ROOT="$HOME/.local/opt/rolostream"
APPLICATIONS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
ICON_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/512x512/apps"
SCALABLE_ICON_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/scalable/apps"
DOC_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/doc/rolostream"
TEMP_DIR="$(mktemp -d)"

cleanup() {
  rm -rf "$TEMP_DIR"
}
trap cleanup EXIT

for command_name in curl tar sha256sum; do
  command -v "$command_name" >/dev/null || {
    echo "Required command not found: $command_name" >&2
    exit 1
  }
done

curl --fail --location --silent --show-error "$ARCHIVE_URL" \
  --output "$TEMP_DIR/rolostream-linux-x86_64.tar.gz"
curl --fail --location --silent --show-error "$CHECKSUM_URL" \
  --output "$TEMP_DIR/rolostream-linux-x86_64.tar.gz.sha256"
(cd "$TEMP_DIR" && sha256sum --check rolostream-linux-x86_64.tar.gz.sha256)
tar -xzf "$TEMP_DIR/rolostream-linux-x86_64.tar.gz" -C "$TEMP_DIR"

if [[ ! -x "$TEMP_DIR/bundle/rolostream" || \
      ! -x "$TEMP_DIR/bundle/mediaflow-proxy-light" || \
      ! -f "$TEMP_DIR/rolostream-icon.svg" || \
      ! -f "$TEMP_DIR/MEDIAFLOW-LICENSE.txt" ]]; then
  echo "Downloaded archive is missing app, proxy, icon, or license files." >&2
  exit 1
fi

mkdir -p "$(dirname "$APP_ROOT")" "$APPLICATIONS_DIR" "$ICON_DIR" \
  "$SCALABLE_ICON_DIR" "$DOC_DIR"
rm -rf "$APP_ROOT"
mv "$TEMP_DIR/bundle" "$APP_ROOT"
install -m 0644 "$TEMP_DIR/rolostream-icon.svg" "$SCALABLE_ICON_DIR/rolostream.svg"
install -m 0644 "$TEMP_DIR/MEDIAFLOW-LICENSE.txt" "$DOC_DIR/MEDIAFLOW-LICENSE.txt"

cat > "$APPLICATIONS_DIR/rolostream.desktop" <<EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=RoloStream
Comment=Reproductor de anime
Exec="$APP_ROOT/rolostream"
Path="$APP_ROOT"
Icon=rolostream
Terminal=false
Categories=AudioVideo;Video;Player;
StartupNotify=true
EOF
chmod 0644 "$APPLICATIONS_DIR/rolostream.desktop"

if command -v update-desktop-database >/dev/null; then
  update-desktop-database "$APPLICATIONS_DIR" || true
fi
echo "RoloStream installed. Find it in your applications menu or run: $APP_ROOT/rolostream"