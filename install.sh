#!/usr/bin/env bash
# deepidle installer.
#   curl -fsSL https://github.com/AsierLambarri/deepidle/raw/main/install.sh | bash
#   or, from a clone:  ./install.sh
# Options (environment variables, e.g. curl ... | DEEPIDLE_DRY_RUN=1 bash):
#   DEEPIDLE_DRY_RUN=1              only show which fixes apply to this machine; change nothing
#   DEEPIDLE_ONLY="hpet ethernet"   install only these     DEEPIDLE_SKIP="modes wifi"   skip these
#   DEEPIDLE_REF=v1.0               branch or tag to download (default main)
# Fixes: table hpet ssd-ltr ethernet modes wifi. Each is installed only on hardware where it was tested (README).
main() {   # everything is inside a function, so a partly downloaded script never runs
  set -euo pipefail
  local url="${DEEPIDLE_REPO_URL:-https://github.com/AsierLambarri/deepidle}" ref="${DEEPIDLE_REF:-main}" src here=""
  here=$(cd "$(dirname "${BASH_SOURCE[0]:-.}")" 2>/dev/null && pwd) || true
  if [ -n "$here" ] && [ -f "$here/lib/install-root.sh" ]; then
    src=$here
  else
    command -v curl >/dev/null && command -v tar >/dev/null || { echo "deepidle: needs curl and tar"; exit 1; }
    DEEPIDLE_TMP=$(mktemp -d /tmp/deepidle.XXXXXX); trap 'rm -rf "$DEEPIDLE_TMP"' EXIT; src=$DEEPIDLE_TMP
    echo "deepidle: downloading $url ($ref)"
    curl -fsSL "$url/archive/$ref.tar.gz" | tar -xz -C "$src" --strip-components=1
  fi
  local sudo=""; [ "$(id -u)" = 0 ] || { sudo=sudo; echo "deepidle: asking for your password (sudo) to install system files"; }
  $sudo env DEEPIDLE_DRY_RUN="${DEEPIDLE_DRY_RUN:-}" DEEPIDLE_ONLY="${DEEPIDLE_ONLY:-}" DEEPIDLE_SKIP="${DEEPIDLE_SKIP:-}" \
    DEEPIDLE_ROOT="${DEEPIDLE_ROOT:-}" DEEPIDLE_REPO_URL="$url" DEEPIDLE_USER="${SUDO_USER:-$(id -un)}" \
    bash "$src/lib/install-root.sh" "$src"
}
main "$@"
