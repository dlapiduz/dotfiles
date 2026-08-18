#!/usr/bin/env bash
#
# Select a screen region, OCR it, and put the text on the clipboard.
#
# Omarchy's `omarchy capture text` ported off Hyprland: same
# tesseract -> wl-copy half, different capture step. slurp and grim need
# wlr-layer-shell and a screencopy protocol, and Mutter has neither, so GNOME
# goes through xdg-desktop-portal instead. Do NOT reach for
# org.gnome.Shell.Screenshot — it introspects fine and refuses every call.
# See DESKTOP.md.
#
# Bound to a key by `mise run linux-desktop`.
#
# The COSMIC branch is the literal Omarchy pipeline and stays dormant unless
# grim and slurp are installed.

set -uo pipefail

OCR_LANGS="${OCR_LANGS:-eng}"

TMP=$(mktemp -t capture-text-XXXXXX.png)
PORTAL_FILE=""
cleanup() {
  rm -f "$TMP"
  # The portal answers with ~/Pictures/Screenshot.png, a fixed path it
  # overwrites per request rather than a curated file. GNOME's own screenshot
  # UI is unaffected; that writes into ~/Pictures/Screenshots/.
  [[ -n $PORTAL_FILE ]] && rm -f "$PORTAL_FILE"
}
trap cleanup EXIT

note() {
  # Best effort: the text is already on the clipboard by the time we notify,
  # so a missing notification daemon must not fail the capture.
  command -v notify-send >/dev/null && notify-send "$@" 2>/dev/null || true
}

die() {
  note "OCR failed" "$1"
  echo "capture-text: $1" >&2
  exit 1
}

# Drives the portal's async Request/Response dance and prints the returned URI.
# Uses the system python for gi; mise's python has no gobject bindings.
portal_screenshot() {
  /usr/bin/python3 - <<'PY'
import os, sys, gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib

bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)

# The portal derives the Request object path from our bus name and token, so
# we can subscribe to the reply before the call is even made — no race.
token = "capture_text_%d" % os.getpid()
sender = bus.get_unique_name()[1:].replace(".", "_")
handle = "/org/freedesktop/portal/desktop/request/%s/%s" % (sender, token)

loop = GLib.MainLoop()
out = {}

def on_response(_conn, _sender, _path, _iface, _signal, params):
    response, results = params.unpack()
    out["response"] = response
    out["uri"] = results.get("uri")
    loop.quit()

bus.signal_subscribe(
    None, "org.freedesktop.portal.Request", "Response", handle, None,
    Gio.DBusSignalFlags.NONE, on_response,
)

bus.call_sync(
    "org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop",
    "org.freedesktop.portal.Screenshot", "Screenshot",
    GLib.Variant("(sa{sv})", ("", {
        "handle_token": GLib.Variant("s", token),
        "interactive": GLib.Variant("b", True),
    })),
    GLib.VariantType("(o)"), Gio.DBusCallFlags.NONE, -1, None,
)

# Don't hang forever if the user walks away mid-selection.
GLib.timeout_add_seconds(120, lambda: (loop.quit(), False)[1])
loop.run()

# response 0 = success, 1 = user cancelled, 2 = something went wrong.
if out.get("response") != 0 or not out.get("uri"):
    sys.exit(1)
print(out["uri"])
PY
}

capture_portal() {
  local uri
  uri=$(portal_screenshot) || return 1
  [[ -n $uri ]] || return 1

  # file:///home/... -> /home/..., undoing percent-encoding.
  PORTAL_FILE=$(/usr/bin/python3 -c \
    'import sys,urllib.parse;print(urllib.parse.unquote(urllib.parse.urlparse(sys.argv[1]).path))' \
    "$uri") || return 1

  [[ -s $PORTAL_FILE ]] || return 1
  cp "$PORTAL_FILE" "$TMP" || return 1
}

capture_wlroots() {
  local sel
  sel=$(slurp 2>/dev/null) || return 1
  [[ -n $sel ]] || return 1
  grim -g "$sel" "$TMP" 2>/dev/null || return 1
}

if gdbus introspect --session --dest org.freedesktop.portal.Desktop \
     --object-path /org/freedesktop/portal/desktop >/dev/null 2>&1; then
  capture_portal || exit 0        # cancelled, or the portal declined
elif command -v slurp >/dev/null && command -v grim >/dev/null; then
  capture_wlroots || exit 0
else
  die "no supported capture backend (need xdg-desktop-portal, or grim + slurp)"
fi

[[ -s $TMP ]] || die "screenshot was empty"

# --psm 6 treats the region as a single uniform block, which is what a dragged
# selection almost always is. preserve_interword_spaces keeps column alignment
# readable when the region is a table or a code snippet.
TEXT=$(tesseract "$TMP" stdout \
  --oem 1 --psm 6 -l "$OCR_LANGS" --dpi 300 \
  -c preserve_interword_spaces=1 2>/dev/null)

# Trim leading/trailing whitespace; tesseract pads its output with newlines.
TEXT="${TEXT#"${TEXT%%[![:space:]]*}"}"
TEXT="${TEXT%"${TEXT##*[![:space:]]}"}"

[[ -n $TEXT ]] || die "no text found in that region"

printf '%s' "$TEXT" | wl-copy
note "Text copied to clipboard" "$(printf '%s' "$TEXT" | head -c 120)"
