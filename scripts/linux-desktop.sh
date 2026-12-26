#!/usr/bin/env bash
#
# Linux desktop settings — the counterpart to [bootstrap.macos.defaults] and
# scripts/macos-extras.sh. Applies the same key-repeat and energy behaviour to
# COSMIC and/or GNOME, whichever is installed.
#
# Run with: mise run linux-desktop
#
# Values are translated from the macOS settings in mise.toml:
#
#   macOS                              equivalent
#   ---------------------------------  ---------------------------------------
#   InitialKeyRepeat = 15  (x15ms)     225 ms before the first repeat
#   KeyRepeat = 2          (x15ms)     30 ms between repeats -> 33 repeats/sec
#   pmset displaysleep 30              screen off after 30 min
#   pmset -c sleep 0                   never suspend on AC
#   pmset -b sleep 60                  suspend after 60 min on battery
#
# macOS stores key repeat as a count of 15 ms ticks; COSMIC wants a delay in ms
# plus a *rate* in Hz, and GNOME wants a delay plus an *interval* in ms.
#
set -uo pipefail

if [ "$(uname -s)" = "Darwin" ]; then
  echo "==> macOS; use `mise run macos` instead."
  exit 0
fi

REPEAT_DELAY_MS=225
REPEAT_INTERVAL_MS=30
REPEAT_RATE_HZ=33          # 1000 / 30, rounded

SCREEN_OFF_MIN=30
SUSPEND_AC_MIN=0           # 0 = never suspend while on AC
SUSPEND_BATTERY_MIN=60

applied=0

ac_label() { [ "$SUSPEND_AC_MIN" -eq 0 ] && echo "never" || echo "${SUSPEND_AC_MIN}m"; }

###############################################################################
# COSMIC                                                                      #
###############################################################################
# Config is one file per key under ~/.config/cosmic/<component>/v1/<key>,
# each holding a RON value.

COSMIC_COMP="$HOME/.config/cosmic/com.system76.CosmicComp/v1"
COSMIC_IDLE="$HOME/.config/cosmic/com.system76.CosmicIdle/v1"

if command -v cosmic-comp >/dev/null 2>&1 || [ -d "$HOME/.config/cosmic" ]; then
  echo "==> COSMIC: key repeat (${REPEAT_DELAY_MS}ms delay, ${REPEAT_RATE_HZ}Hz)"
  mkdir -p "$COSMIC_COMP"
  xkb="$COSMIC_COMP/xkb_config"
  if [ -f "$xkb" ]; then
    # Rewrite only the two repeat fields, preserving layout/model/variant.
    sed -i -E "s/repeat_delay: *[0-9]+/repeat_delay: ${REPEAT_DELAY_MS}/; \
               s/repeat_rate: *[0-9]+/repeat_rate: ${REPEAT_RATE_HZ}/" "$xkb"
  else
    cat > "$xkb" <<RON
(
    rules: "",
    model: "pc105",
    layout: "us",
    variant: "",
    options: None,
    repeat_delay: ${REPEAT_DELAY_MS},
    repeat_rate: ${REPEAT_RATE_HZ},
)
RON
  fi

  echo "==> COSMIC: energy (screen ${SCREEN_OFF_MIN}m, AC $(ac_label), battery ${SUSPEND_BATTERY_MIN}m)"
  mkdir -p "$COSMIC_IDLE"
  # cosmic-idle stores Option<u32> milliseconds; None means never.
  printf 'Some(%d)' "$((SCREEN_OFF_MIN * 60 * 1000))"      > "$COSMIC_IDLE/screen_off_time"
  printf 'Some(%d)' "$((SUSPEND_BATTERY_MIN * 60 * 1000))" > "$COSMIC_IDLE/suspend_on_battery_time"
  if [ "$SUSPEND_AC_MIN" -eq 0 ]; then
    printf 'None' > "$COSMIC_IDLE/suspend_on_ac_time"
  else
    printf 'Some(%d)' "$((SUSPEND_AC_MIN * 60 * 1000))" > "$COSMIC_IDLE/suspend_on_ac_time"
  fi
  applied=1
fi

###############################################################################
# GNOME                                                                       #
###############################################################################

# Read the schema list once rather than piping into grep per check: under
# pipefail, `gsettings list-schemas | grep -q` can fail with SIGPIPE (141) when
# grep matches early, silently skipping this whole block.
GNOME_SCHEMAS=""
command -v gsettings >/dev/null 2>&1 && GNOME_SCHEMAS=$(gsettings list-schemas 2>/dev/null)

has_schema() { case "$GNOME_SCHEMAS" in *"$1"*) return 0 ;; *) return 1 ;; esac; }

# dconf keeps a separate database per profile and COSMIC sets
# DCONF_PROFILE=cosmic, so gsettings writes from there never reach GNOME.
# See DESKTOP.md.
if [ -n "${DCONF_PROFILE:-}" ]; then
  echo "==> WARNING: DCONF_PROFILE=${DCONF_PROFILE} — GNOME settings would be"
  echo "    written to ~/.config/dconf/${DCONF_PROFILE}, which GNOME does not read."
  echo "    Skipping the GNOME block; re-run this from inside a GNOME session."
  GNOME_SCHEMAS=""
fi

if has_schema "org.gnome.desktop.peripherals.keyboard"; then
  echo "==> GNOME: key repeat (${REPEAT_DELAY_MS}ms delay, ${REPEAT_INTERVAL_MS}ms interval)"
  gsettings set org.gnome.desktop.peripherals.keyboard delay "$REPEAT_DELAY_MS"
  gsettings set org.gnome.desktop.peripherals.keyboard repeat-interval "$REPEAT_INTERVAL_MS"

  echo "==> GNOME: energy (screen ${SCREEN_OFF_MIN}m, AC $(ac_label), battery ${SUSPEND_BATTERY_MIN}m)"
  gsettings set org.gnome.desktop.session idle-delay "$((SCREEN_OFF_MIN * 60))"
  gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-battery-timeout "$((SUSPEND_BATTERY_MIN * 60))"
  gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-battery-type suspend
  if [ "$SUSPEND_AC_MIN" -eq 0 ]; then
    # Belt and braces: 'nothing' is the explicit never, timeout 0 also disables.
    gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type nothing
    gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-timeout 0
  else
    gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type suspend
    gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-timeout "$((SUSPEND_AC_MIN * 60))"
  fi

  # Matches the NSGlobalDomain trackpad settings in mise.toml.
  echo "==> GNOME: tap to click, disable natural scrolling"
  gsettings set org.gnome.desktop.peripherals.touchpad tap-to-click true
  gsettings set org.gnome.desktop.peripherals.touchpad natural-scroll false

  #############################################################################
  # Omarchy-style extras                                                      #
  #############################################################################

  # Screenshot UI on the scissor key (Super+Shift+4); GNOME ships it on Print
  # only, which this keyboard lacks. Must be spelled `dollar`, not `4` —
  # Mutter matches by keysym and '<Super><Shift>4' silently never fires.
  # See DESKTOP.md.
  echo "==> GNOME: screenshot UI on Super+Shift+4 (scissor key)"
  gsettings set org.gnome.shell.keybindings show-screenshot-ui \
    "['Print', '<Super>dollar', '<Super><Shift>dollar']"

  # Search Light launcher; installed by scripts/install-search-light.sh, so
  # this only configures it when present. Super+Space is freed from
  # switch-input-source but kept on XF86Keyboard.
  SL_UUID="search-light@icedman.github.com"
  SL_SCHEMA="$HOME/.local/share/gnome-shell/extensions/$SL_UUID/schemas"
  if [ -f "$SL_SCHEMA/gschemas.compiled" ]; then
    echo "==> GNOME: Search Light launcher on Super+Space"
    gsettings set org.gnome.desktop.wm.keybindings switch-input-source "['XF86Keyboard']"
    gsettings set org.gnome.desktop.wm.keybindings switch-input-source-backward "['<Shift>XF86Keyboard']"
    gsettings --schemadir "$SL_SCHEMA" set org.gnome.shell.extensions.search-light \
      shortcut-search "['<Super>space']"
    gsettings --schemadir "$SL_SCHEMA" set org.gnome.shell.extensions.search-light \
      blur-background true
    command -v gnome-extensions >/dev/null &&
      gnome-extensions enable "$SL_UUID" 2>/dev/null || true
  fi

  # Tray icons. GNOME 45+ removed legacy tray support, so Seafile/Slack/Signal/
  # 1Password have no indicator without this. Package comes from mise.linux.toml.
  AI_UUID="appindicatorsupport@rgcjonas.gmail.com"
  if [ -d "/usr/share/gnome-shell/extensions/$AI_UUID" ]; then
    echo "==> GNOME: tray icon support (appindicator)"
    command -v gnome-extensions >/dev/null &&
      gnome-extensions enable "$AI_UUID" 2>/dev/null || true
  fi

  # Tiling Shell — Rectangle-style snapping, installed from extensions.gnome.org.
  # Only cycle-layouts is set here: it ships unbound, and it is what switches
  # between halves / thirds / quarters. Everything else keeps its defaults,
  # including enable-autotiling=false, which is what stops it behaving like a
  # tiling WM.
  TS_SCHEMA="$HOME/.local/share/gnome-shell/extensions/tilingshell@ferrarodomenico.com/schemas"
  if [ -f "$TS_SCHEMA/gschemas.compiled" ]; then
    echo "==> GNOME: Tiling Shell layout cycling on Super+Ctrl+Space"
    gsettings --schemadir "$TS_SCHEMA" set org.gnome.shell.extensions.tilingshell \
      cycle-layouts "['<Super><Control>space']"
  fi

  # Caffeine stay-awake toggle, on the same chord Omarchy uses. show-indicator
  # is 'always' so the cup can be clicked ON; GNOME has no hover-to-reveal.
  CAFFEINE_UUID="caffeine@patapon.info"
  if has_schema "org.gnome.shell.extensions.caffeine"; then
    echo "==> GNOME: caffeine (stay awake on Super+Ctrl+I)"
    command -v gnome-extensions >/dev/null &&
      gnome-extensions enable "$CAFFEINE_UUID" 2>/dev/null || true
    gsettings set org.gnome.shell.extensions.caffeine show-indicator 'always'
    gsettings set org.gnome.shell.extensions.caffeine restore-state true
    gsettings set org.gnome.shell.extensions.caffeine screen-blank 'always'
    gsettings set org.gnome.shell.extensions.caffeine cli-toggle true
    gsettings set org.gnome.shell.extensions.caffeine toggle-shortcut "['<Super><Control>i']"
  fi

  # OCR capture. GNOME custom shortcuts are a list of dconf paths plus a child
  # schema per entry, so the path must be registered before its keys exist.
  OCR_SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/capture-text.sh"
  if [ -x "$OCR_SCRIPT" ]; then
    echo "==> GNOME: bind capture-text.sh to Super+Ctrl+T"
    MK=org.gnome.settings-daemon.plugins.media-keys
    CK_PATH=/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/capture-text/

    # Append rather than overwrite; the user may have other custom shortcuts.
    existing=$(gsettings get "$MK" custom-keybindings)
    case "$existing" in
      *"$CK_PATH"*) ;;
      "@as []"|"[]") gsettings set "$MK" custom-keybindings "['$CK_PATH']" ;;
      *) gsettings set "$MK" custom-keybindings "${existing%]}, '$CK_PATH']" ;;
    esac

    gsettings set "$MK.custom-keybinding:$CK_PATH" name 'Capture text (OCR to clipboard)'
    gsettings set "$MK.custom-keybinding:$CK_PATH" command "$OCR_SCRIPT"
    gsettings set "$MK.custom-keybinding:$CK_PATH" binding '<Super><Control>t'
  fi

  # Dictation, on keyboards whose key voxtype's own evdev listener cannot see.
  # It only opens devices that look like full keyboards, so a key delivered by a
  # sparse ACPI node (the ThinkPad star key, on "ThinkPad Extra Buttons") is
  # never seen, with no error anywhere -- and voxtype has no device-selection
  # option. GNOME reads every device through libinput, so binding it here sees
  # the key regardless of which evdev node carries it. Pair with
  # `[hotkey] enabled = false` in ~/.config/voxtype/config.toml.
  #
  # Harmless on the NuPhy box: that keyboard has no XF86Favorites key, so the
  # binding simply never fires and voxtype's own hotkey stays in charge.
  VOXTYPE_BIN="$(command -v voxtype 2>/dev/null || true)"
  if [ -n "$VOXTYPE_BIN" ]; then
    echo "==> GNOME: bind dictation toggle to the star key (XF86Favorites)"
    MK=org.gnome.settings-daemon.plugins.media-keys
    DK_PATH=/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/dictate/

    existing=$(gsettings get "$MK" custom-keybindings)
    case "$existing" in
      *"$DK_PATH"*) ;;
      "@as []"|"[]") gsettings set "$MK" custom-keybindings "['$DK_PATH']" ;;
      *) gsettings set "$MK" custom-keybindings "${existing%]}, '$DK_PATH']" ;;
    esac

    gsettings set "$MK.custom-keybinding:$DK_PATH" name 'Dictate (voxtype toggle)'
    gsettings set "$MK.custom-keybinding:$DK_PATH" \
      command "$VOXTYPE_BIN record toggle"
    gsettings set "$MK.custom-keybinding:$DK_PATH" binding 'XF86Favorites'
  fi

  applied=1
fi

echo
if [ "$applied" -eq 1 ]; then
  echo "==> Done. Log out and back in for COSMIC changes to take effect."
else
  echo "==> No supported desktop found (looked for COSMIC and GNOME); nothing applied."
fi
