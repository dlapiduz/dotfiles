#!/usr/bin/env bash
#
# GNOME extensions — install them and enable them, from one declarative list.
#
# Run with: mise run gnome-bootstrap
#
# Why this is separate from linux-desktop.sh: that script owns *settings* — key
# repeat, energy, keybindings — and only ever configures an extension it finds
# already present. Nothing owned installing them, so the set was scattered four
# ways: caffeine and appindicator were `dnf:` entries in mise.linux.toml,
# search-light had its own task, GPaste was installed by hand and declared
# nowhere at all, and Tiling Shell was a manual click on extensions.gnome.org
# that linux-desktop.sh silently skipped whenever it was missing. A fresh box
# therefore came up looking subtly wrong with no error anywhere.
#
# EXTENSIONS below is now the single source of truth. Add a row and both
# machines converge.
#
# Two phases, deliberately split:
#
#   install   works anywhere, including over SSH
#   enable    needs a live GNOME session — `gnome-extensions enable` from
#             outside one writes the UUID into enabled-extensions and
#             gnome-shell prunes it again at startup (see DESKTOP.md)
#
# So an SSH run installs everything and then tells you to re-run inside GNOME,
# rather than reporting success for something that gets silently undone.
#
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# uuid | source | argument
#
#   dnf     Fedora package; argument is the package name. Dependencies come
#           with it — gnome-shell-extension-gpaste pulls gpaste-ui and the
#           daemon, so the extension package alone is enough.
#   ego     extensions.gnome.org. Auto-updates itself once installed.
#   script  built from source by another script in this repo, because the
#           published build is too old. Argument is the path.
EXTENSIONS=(
  # Stay awake, on the chord Omarchy uses. Super+Ctrl+I.
  "caffeine@patapon.info|dnf|gnome-shell-extension-caffeine"

  # GNOME 45+ dropped legacy tray icons outright. Without this, Seafile, Slack,
  # Signal and 1Password have nowhere to put their indicator. COSMIC's panel
  # has a native tray, so this is only needed on the GNOME side.
  "appindicatorsupport@rgcjonas.gmail.com|dnf|gnome-shell-extension-appindicator"

  # Clipboard history, Super+Ctrl+V. The extension package pulls gpaste-ui and
  # the daemon with it.
  "GPaste@gnome-shell-extensions.gnome.org|dnf|gnome-shell-extension-gpaste"

  # Rectangle-style window snapping, Super+arrows. Not a tiling WM —
  # enable-autotiling stays false, so windows only move when asked.
  "tilingshell@ferrarodomenico.com|ego|"

  # Super+Space launcher. Source-only: the published build stops at GNOME 49
  # and the GNOME 50 support upstream merged has not cleared review, so this
  # one does not auto-update — re-run to update it.
  "search-light@icedman.github.com|script|scripts/install-search-light.sh"

  # Tailscale toggle + status in Quick Settings, for the dnf:tailscale in
  # mise.linux.toml. This fork (alexjfinch), not the original (joaophi) it's
  # forked from — the original's last published build stops at GNOME 48,
  # this one tracks current shell versions.
  #
  # Toggling from the panel needs, by hand, one-time:
  #   sudo tailscale set --operator=$USER
  # without it every toggle re-prompts for a password.
  "tailscale-gnome-qs@tailscale-qs.github.io|ego|"
)

say()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
warn() { printf '\033[1;33m    ! %s\033[0m\n' "$*"; }

# --- platform guards -------------------------------------------------------
if [ "$(uname -s)" = "Darwin" ]; then
  echo "==> macOS: no GNOME here."
  exit 0
fi

command -v gnome-shell >/dev/null 2>&1 || {
  echo "==> gnome-shell not installed; nothing to do."
  exit 0
}

# extensions.gnome.org serves a different build per shell generation, so the
# major version is part of the query. "50.4" -> "50".
SHELL_MAJOR=$(gnome-shell --version | grep -oE '[0-9]+' | head -1)

# Is this a *live* GNOME session, as opposed to SSH or a COSMIC login?
#
# Two ways to fail. COSMIC sets DCONF_PROFILE and dconf then keeps a separate
# database per profile, so writes never reach the database GNOME reads. And
# over SSH there is no session bus to talk to at all. Asking gnome-shell
# directly covers both without guessing at XDG_CURRENT_DESKTOP.
in_gnome_session() {
  [ -n "${DCONF_PROFILE:-}" ] && return 1
  gdbus introspect --session --dest org.gnome.Shell \
    --object-path /org/gnome/Shell >/dev/null 2>&1
}

installed() { gnome-extensions list 2>/dev/null | grep -qx "$1"; }

# --- install ---------------------------------------------------------------
install_dnf() {
  local pkg="$1"
  if rpm -q "$pkg" >/dev/null 2>&1; then
    info "$pkg already installed"
  else
    info "dnf install $pkg"
    sudo dnf install -y "$pkg" >/dev/null || { warn "dnf install $pkg failed"; return 1; }
  fi
}

install_ego() {
  local uuid="$1" tmp url json
  json=$(curl -fsSL "https://extensions.gnome.org/extension-info/?uuid=${uuid}&shell_version=${SHELL_MAJOR}") || {
    warn "could not reach extensions.gnome.org for $uuid"; return 1; }

  # download_url comes back as a site-relative path, and is absent entirely
  # when the extension has no build for this shell version.
  url=$(printf '%s' "$json" | python3 -c \
    'import json,sys; print(json.load(sys.stdin).get("download_url") or "")') || return 1
  [ -n "$url" ] || { warn "$uuid has no build for GNOME $SHELL_MAJOR"; return 1; }

  tmp=$(mktemp -d)
  curl -fsSL -o "$tmp/ext.zip" "https://extensions.gnome.org${url}" || {
    rm -rf "$tmp"; warn "download failed for $uuid"; return 1; }
  # --force so re-running upgrades in place instead of erroring out.
  gnome-extensions install --force "$tmp/ext.zip" || {
    rm -rf "$tmp"; warn "install failed for $uuid"; return 1; }
  rm -rf "$tmp"
  info "installed $uuid from extensions.gnome.org"
}

say "Installing extensions (GNOME $SHELL_MAJOR)"
for row in "${EXTENSIONS[@]}"; do
  IFS='|' read -r uuid source arg <<<"$row"
  if installed "$uuid"; then
    info "$uuid — present"
    continue
  fi
  case "$source" in
    dnf)    install_dnf "$arg" ;;
    ego)    install_ego "$uuid" ;;
    script) info "running $arg"; bash "$REPO/$arg" ;;
    *)      warn "unknown source '$source' for $uuid" ;;
  esac
done

# --- enable ----------------------------------------------------------------
if ! in_gnome_session; then
  cat <<EOF

$(say "Not in a GNOME session — skipping the enable half")
    Everything above is installed, but enabling has to happen from inside a
    running GNOME session: gnome-shell prunes unknown UUIDs out of
    enabled-extensions at startup, so enabling from here would look like it
    worked and then quietly revert.

    Log into GNOME on this machine and run:

      mise run gnome-bootstrap

EOF
  exit 0
fi

say "Enabling extensions"
needs_relogin=0
for row in "${EXTENSIONS[@]}"; do
  IFS='|' read -r uuid source arg <<<"$row"
  if ! installed "$uuid"; then
    # A freshly installed extension is not visible to the running gnome-shell
    # until it restarts, which on Wayland means logging out and back in.
    warn "$uuid not visible yet — needs a re-login"
    needs_relogin=1
    continue
  fi
  # "Enabled: Yes", not "State:" — State reports the *load* result (ACTIVE,
  # INACTIVE, ERROR, OUT_OF_DATE), which is a different question.
  if gnome-extensions info "$uuid" 2>/dev/null | grep -q "Enabled: Yes"; then
    info "$uuid — already enabled"
  elif gnome-extensions enable "$uuid" 2>/dev/null; then
    info "$uuid — enabled"
  else
    warn "$uuid — enable failed"
    needs_relogin=1
  fi
done

say "Done"
gnome-extensions list --enabled | sed 's/^/    /'

if [ "$needs_relogin" -eq 1 ]; then
  cat <<'EOF'

    Some extensions were installed during this run and gnome-shell has not
    loaded them yet. Log out and back in, then re-run this task to enable
    them. (Wayland has no shell-restart shortcut; Alt+F2 r is X11-only.)
EOF
fi

cat <<'EOF'

    Extension *settings* — the Super+Space, Super+Ctrl+I and Super+Ctrl+Space
    bindings — are applied by `mise run linux-desktop`, not here.
EOF
