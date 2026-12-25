#!/usr/bin/env bash
# deepidle uninstaller.
#   curl -fsSL https://github.com/AsierLambarri/deepidle/raw/main/uninstall.sh | bash
#   or, from a clone:  ./uninstall.sh
main() {   # everything is inside a function, so a partly downloaded script never runs
  set -euo pipefail
  local url="${DEEPIDLE_REPO_URL:-https://github.com/AsierLambarri/deepidle}" ref="${DEEPIDLE_REF:-main}" src here=""
  here=$(cd "$(dirname "${BASH_SOURCE[0]:-.}")" 2>/dev/null && pwd) || true
  if [ -n "$here" ] && [ -f "$here/lib/uninstall-root.sh" ]; then
    src=$here
  else
    command -v curl >/dev/null && command -v tar >/dev/null || { echo "deepidle: needs curl and tar"; exit 1; }
    DEEPIDLE_TMP=$(mktemp -d /tmp/deepidle.XXXXXX); trap 'rm -rf "$DEEPIDLE_TMP"' EXIT; src=$DEEPIDLE_TMP
    echo "deepidle: downloading $url ($ref)"
    curl -fsSL "$url/archive/$ref.tar.gz" | tar -xz -C "$src" --strip-components=1
  fi
  local sudo=""; [ "$(id -u)" = 0 ] || { sudo=sudo; echo "deepidle: asking for your password (sudo) to uninstall system files"; }
  $sudo env DEEPIDLE_DRY_RUN="${DEEPIDLE_DRY_RUN:-}" DEEPIDLE_ONLY="${DEEPIDLE_ONLY:-}" DEEPIDLE_SKIP="${DEEPIDLE_SKIP:-}" \
    DEEPIDLE_ROOT="${DEEPIDLE_ROOT:-}" DEEPIDLE_REPO_URL="$url" DEEPIDLE_USER="${SUDO_USER:-$(id -un)}" \
    bash "$src/lib/uninstall-root.sh" "$src"
}
main "$@"
