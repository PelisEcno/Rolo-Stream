#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUNDLE_DIR="$PROJECT_ROOT/build/linux/x64/release/bundle"
OUTPUT_DIR="$PROJECT_ROOT/build/linux/x64/release"
ICON="$PROJECT_ROOT/design/logo/rolostream-icon.svg"
MEDIAFLOW_LICENSE="$PROJECT_ROOT/mediaflow-proxy-light/LICENSE"

if [[ ! -x "$BUNDLE_DIR/rolostream" || ! -x "$BUNDLE_DIR/mediaflow-proxy-light" ]]; then
  echo "Linux bundle is missing rolostream or mediaflow-proxy-light; build it first." >&2
  exit 1
fi

staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
cp -a "$BUNDLE_DIR" "$staging/bundle"
cp "$ICON" "$staging/rolostream-icon.svg"
cp "$MEDIAFLOW_LICENSE" "$staging/MEDIAFLOW-LICENSE.txt"
mkdir -p "$OUTPUT_DIR"
tar -C "$staging" -czf "$OUTPUT_DIR/rolostream-linux-x86_64.tar.gz" \
  bundle rolostream-icon.svg MEDIAFLOW-LICENSE.txt
(cd "$OUTPUT_DIR" && \
  sha256sum rolostream-linux-x86_64.tar.gz \
    > rolostream-linux-x86_64.tar.gz.sha256)
echo "Created $OUTPUT_DIR/rolostream-linux-x86_64.tar.gz"