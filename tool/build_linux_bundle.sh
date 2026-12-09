#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROXY_DIR="$PROJECT_ROOT/mediaflow-proxy-light"

if [[ ! -f "$PROXY_DIR/Cargo.toml" ]]; then
  command -v git >/dev/null || {
    echo "git is required to fetch MediaFlow Proxy Light" >&2
    exit 1
  }
  git clone --depth 1 https://github.com/PelisEcno/mediaflow-proxy-light.git "$PROXY_DIR"
fi

command -v cargo >/dev/null || {
  echo "Install Rust/Cargo before building the Linux bundle" >&2
  exit 1
}

cd "$PROJECT_ROOT"
flutter build linux --release "$@"