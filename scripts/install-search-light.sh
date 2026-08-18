#!/usr/bin/env bash
#
# Install the Search Light GNOME extension from source.
#
# Run with: mise run search-light
#
# Floats GNOME's own search widget as a centred box instead of the fullscreen
# overview — the closest thing to Omarchy's Super+Space launcher.
#
# Source install because the published build on extensions.gnome.org stops at
# GNOME 49; upstream merged 50 support but it has not cleared review. That
# means no auto-updates — re-run this to update. Check whether the website has
# caught up (if so, install from there instead):
#
#   curl -s "https://extensions.gnome.org/extension-info/?uuid=search-light@icedman.github.com&shell_version=50" \
#     | python3 -c 'import json,sys; print(sorted(json.load(sys.stdin)["shell_version_map"]))'
#
set -uo pipefail

UUID="search-light@icedman.github.com"
REPO="https://github.com/icedman/search-light.git"
EXT_DIR="$HOME/.local/share/gnome-shell/extensions/$UUID"

if [ "$(uname -s)" = "Darwin" ]; then
  echo "==> macOS: not applicable."
  exit 0
fi

command -v gnome-shell >/dev/null 2>&1 || {
  echo "==> gnome-shell not installed; nothing to do."
  exit 0
}
command -v glib-compile-schemas >/dev/null 2>&1 || {
  echo "==> glib-compile-schemas missing (dnf install glib2-devel)." >&2
  exit 1
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo "==> Cloning $REPO"
git clone --depth 1 "$REPO" "$TMP/search-light" >/dev/null 2>&1 || {
  echo "==> clone failed" >&2
  exit 1
}

cd "$TMP/search-light" || exit 1

# Refuse to install a build that doesn't claim support for the running shell —
# gnome-shell would silently skip loading it anyway.
SHELL_MAJOR=$(gnome-shell --version | grep -oE '[0-9]+' | head -1)
if ! grep -q "\"$SHELL_MAJOR\"" metadata.json; then
  echo "==> Upstream does not list GNOME $SHELL_MAJOR in metadata.json:" >&2
  grep -A4 'shell-version' metadata.json >&2
  exit 1
fi

echo "==> Compiling schemas"
glib-compile-schemas --strict --targetdir=schemas/ schemas || exit 1

echo "==> Installing to $EXT_DIR"
rm -rf "$EXT_DIR"
mkdir -p "$EXT_DIR"
# Mirrors the Makefile's `publish` target. The `install` target does `cp -R ./*`
# which drags .git and lint config into the extension directory too.
cp LICENSE ./*.js metadata.json stylesheet.css README.md CHANGELOG.md "$EXT_DIR"/ 2>/dev/null
cp -r ui preferences effects apps schemas "$EXT_DIR"/ 2>/dev/null

echo
echo "==> Installed version $(python3 -c 'import json;print(json.load(open("metadata.json"))["version"])' 2>/dev/null)."
echo "    Settings (shortcut, blur) are applied by: mise run linux-desktop"
echo
echo "    gnome-shell only scans for extensions at startup, so LOG OUT AND BACK"
echo "    IN before it will load. On Wayland there is no way to restart the"
echo "    shell in place."
