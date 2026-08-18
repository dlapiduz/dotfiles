#!/usr/bin/env bash
#
# Pick a random wallpaper from ~/Pictures/Wallpapers and set it.
#
#   mise run wallpaper              set one now
#   mise run wallpaper -- --install install the timer (default every 30 min)
#   mise run wallpaper -- --install --interval 15m
#   mise run wallpaper -- --stop    stop and disable the timer
#
# GNOME has no built-in wallpaper slideshow in its UI. It does still honour the
# old XML slideshow format, but that bakes the file list into the XML and has
# to be regenerated whenever the directory changes. A timer plus this script
# re-reads the directory every run, so dropping a new image in is enough.
#
# The systemd units are written here rather than symlinked from the repo
# because [dotfiles] in mise.toml is shared with macOS, where a
# ~/.config/systemd/user symlink would be dead weight.
#
set -uo pipefail

WALLPAPER_DIR="${WALLPAPER_DIR:-$HOME/Pictures/Wallpapers}"
UNIT_DIR="$HOME/.config/systemd/user"

# Skip images narrower than this. A 1920x1080 image upscaled onto a 3840x2160
# display looks soft no matter how good the source is, and that reads as "bad
# wallpaper" rather than "wrong resolution". Set to 0 to use everything.
MIN_WIDTH="${WALLPAPER_MIN_WIDTH:-2560}"
INTERVAL="30m"
ACTION="set"

while [ $# -gt 0 ]; do
  case "$1" in
    --install) ACTION="install" ;;
    --stop)    ACTION="stop" ;;
    --interval) INTERVAL="${2:?--interval needs a value}"; shift ;;
    *) echo "unknown argument: $1" >&2; exit 1 ;;
  esac
  shift
done

# gsettings talks over the session bus. A systemd --user service normally
# inherits DBUS_SESSION_BUS_ADDRESS, but not on every setup, and without it
# gsettings writes to a throwaway backend and appears to succeed.
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/bus}"

set_wallpaper() {
  [ -d "$WALLPAPER_DIR" ] || { echo "no such directory: $WALLPAPER_DIR" >&2; exit 1; }

  # Only formats GdkPixbuf can actually load. AVIF is deliberately excluded:
  # Fedora ships no avif pixbuf loader, so GNOME renders a grey screen and
  # gives no error. Convert those to jpg first (ffmpeg reads them).
  mapfile -t candidates < <(find "$WALLPAPER_DIR" -type f \
    \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) | sort)

  # Drop anything too small for the display. `identify` comes from ImageMagick;
  # without it the filter is skipped rather than blocking the whole run.
  images=()
  if [ "$MIN_WIDTH" -gt 0 ] && command -v identify >/dev/null 2>&1; then
    for f in "${candidates[@]}"; do
      w=$(identify -format '%w' "$f[0]" 2>/dev/null) || continue
      [ -n "$w" ] && [ "$w" -ge "$MIN_WIDTH" ] && images+=("$f")
    done
    # Never leave the user with nothing: if the bar is too high for every
    # image, ignore it rather than failing.
    [ "${#images[@]}" -eq 0 ] && images=("${candidates[@]}")
  else
    images=("${candidates[@]}")
  fi

  [ "${#images[@]}" -gt 0 ] || { echo "no usable images in $WALLPAPER_DIR" >&2; exit 1; }

  current=$(gsettings get org.gnome.desktop.background picture-uri 2>/dev/null | tr -d "'")
  current=${current#file://}

  # With more than one image, don't pick the one already showing.
  pick=""
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pick="${images[RANDOM % ${#images[@]}]}"
    [ "${#images[@]}" -eq 1 ] && break
    [ "$pick" != "$current" ] && break
  done

  uri="file://$pick"
  gsettings set org.gnome.desktop.background picture-uri "$uri"
  gsettings set org.gnome.desktop.background picture-uri-dark "$uri"
  gsettings set org.gnome.desktop.background picture-options 'zoom'
  echo "==> $(basename "$pick")"
}

install_timer() {
  mkdir -p "$UNIT_DIR"
  self="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

  cat > "$UNIT_DIR/wallpaper-cycle.service" <<EOF
[Unit]
Description=Set a random desktop wallpaper
# Without a graphical session there is no session bus to talk to.
After=graphical-session.target
PartOf=graphical-session.target

[Service]
Type=oneshot
ExecStart=$self
EOF

  cat > "$UNIT_DIR/wallpaper-cycle.timer" <<EOF
[Unit]
Description=Cycle the desktop wallpaper every $INTERVAL

[Timer]
OnActiveSec=$INTERVAL
OnUnitActiveSec=$INTERVAL
# Catch up after suspend rather than waiting a full interval.
Persistent=true

[Install]
WantedBy=timers.target
EOF

  systemctl --user daemon-reload
  systemctl --user enable --now wallpaper-cycle.timer >/dev/null 2>&1
  echo "==> timer installed, every $INTERVAL"
  systemctl --user list-timers wallpaper-cycle.timer --no-pager 2>/dev/null | sed -n '1,2p'
}

stop_timer() {
  systemctl --user disable --now wallpaper-cycle.timer >/dev/null 2>&1
  echo "==> timer stopped and disabled"
}

case "$ACTION" in
  set)     set_wallpaper ;;
  install) set_wallpaper; install_timer ;;
  stop)    stop_timer ;;
esac
