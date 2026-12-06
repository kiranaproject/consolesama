#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

# Build script for consolesama (Samarinda Terminal) supporting Pasbuild, FTML, and tests

find_ftml_embed() {
  if command -v ftml_embed >/dev/null 2>&1; then
    command -v ftml_embed
  elif [ -x "${HOME}/.local/bin/ftml_embed" ]; then
    echo "${HOME}/.local/bin/ftml_embed"
  else
    echo "==> ftml_embed not found, building from florialib..." >&2
    (cd ../florialib && ./build.sh install >/dev/null 2>&1)
    echo "${HOME}/.local/bin/ftml_embed"
  fi
}

ensure_ftml() {
  if [ ! -f src/main/pascal/consolesama.res ] || [ src/main/ftml/consolesama.ftml -nt src/main/pascal/consolesama.res ]; then
    echo "==> Regenerating FTML resource (.res) using ftml_embed..."
    local FTML_EMBED
    FTML_EMBED="$(find_ftml_embed)"
    "${FTML_EMBED}" \
      --res src/main/pascal/consolesama.res \
      src/main/ftml/consolesama.ftml
    touch src/main/pascal/consolesama.window.pas 2>/dev/null || true
    rm -rf target/units target/test-units 2>/dev/null || true
  fi
}

TARGET="${1:-compile}"

case "${TARGET}" in
  test)
    echo "==> Running tests with pasbuild..."
    shift 1 || true
    ensure_ftml
    pasbuild test "$@"
    ;;
  clean)
    echo "==> Cleaning target artifacts..."
    shift 1 || true
    rm -f src/main/pascal/consolesama.res src/main/pascal/consolesama.ftml.res.pas
    pasbuild clean "$@"
    ;;
  ftml)
    echo "==> Embedding FTML (.res) using ftml_embed..."
    FTML_EMBED="$(find_ftml_embed)"
    "${FTML_EMBED}" \
      --res src/main/pascal/consolesama.res \
      src/main/ftml/consolesama.ftml
    touch src/main/pascal/consolesama.window.pas 2>/dev/null || true
    rm -rf target/units target/test-units 2>/dev/null || true
    ;;
  run)
    ensure_ftml
    pasbuild compile
    exec ./target/consolesama "$@"
    ;;
  compile|fpc|*)
    echo "==> Compiling consolesama with pasbuild..."
    if [ "${TARGET}" = "compile" ] || [ "${TARGET}" = "fpc" ]; then
      shift 1 || true
    fi
    ensure_ftml
    pasbuild compile "$@"
    ;;
esac
