#!/usr/bin/env bash
#
# Bring a Fedora workstation up to date: dotfiles, dnf, flatpak, mise.
#
#   mise run update                 update now
#   mise run update -- --install    run daily from a systemd user timer
#   mise run update -- --stop       stop and disable the timer
#
# Each step runs even if an earlier one failed; the exit status is non-zero if
# any did. Never reboots, only says when one is needed. Pinned mise tools stay
# at their pin: only "latest" entries move. Bump a pin in one place, push, and
# the other machine picks it up on its next run.
#
# Needs passwordless sudo, since nobody is there to answer a prompt.
#
# Logs: journalctl --user -u update-all
#
set -uo pipefail

case "$(uname -s)" in
  Linux) ;;
  *) echo "==> Linux only; on macOS use 'brew upgrade' and 'mise upgrade'."; exit 0 ;;
esac

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
REPO="$(dirname "$(dirname "$SELF")")"
UNIT_DIR="$HOME/.config/systemd/user"
export PATH="$HOME/.local/bin:$PATH"

install_timer() {
  mkdir -p "$UNIT_DIR"
  cat > "$UNIT_DIR/update-all.service" <<EOF
[Unit]
Description=Update dotfiles, dnf, flatpak and mise

[Service]
Type=oneshot
ExecStart=$SELF
Nice=10
IOSchedulingClass=idle
TimeoutStartSec=2h
EOF

  # Persistent: a laptop asleep at the scheduled time catches up on wake.
  cat > "$UNIT_DIR/update-all.timer" <<EOF
[Unit]
Description=Daily dotfiles, dnf, flatpak and mise update

[Timer]
OnCalendar=*-*-* 04:30:00
RandomizedDelaySec=30m
Persistent=true

[Install]
WantedBy=timers.target
EOF
  systemctl --user daemon-reload &&
    systemctl --user enable --now update-all.timer || exit 1
  # Without linger the user manager, and so the timer, stops at logout.
  [ "$(loginctl show-user "$USER" -p Linger --value)" = yes ] ||
    sudo -n loginctl enable-linger "$USER"
  systemctl --user list-timers update-all.timer --no-pager
}

case "${1:-}" in
  --install) install_timer; exit ;;
  --stop) systemctl --user disable --now update-all.timer; exit ;;
  "") ;;
  *) echo "unknown argument: $1" >&2; exit 1 ;;
esac

# One run at a time, so a manual run can't collide with the timer. -o keeps
# children from inheriting the lock and holding it after this script is gone.
if [ -z "${UPDATE_ALL_LOCKED:-}" ]; then
  UPDATE_ALL_LOCKED=1 exec flock -n -o -E 75 "${XDG_RUNTIME_DIR:-/tmp}/update-all.lock" "$SELF"
fi

# Steps can run in the background, so failures are recorded in a file rather
# than a variable, and output is held back to keep each step's log together.
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
step() {
  local name=$1 out start=$SECONDS; shift
  out=$(mktemp -p "$tmp")
  "$@" >"$out" 2>&1 || { echo "    ! $name failed" >>"$out"; echo "$name" >>"$tmp/failed"; }
  printf '\n==> %s (%ss)\n%s\n' "$name" "$((SECONDS - start))" "$(cat "$out")"
}

notify() {
  command -v notify-send >/dev/null && notify-send -a "System update" "$1" "$2" 2>/dev/null
  return 0
}

wait_for_network() {
  # User units can't order after network-online.target, and a Persistent timer
  # fires right after wake, before Wi-Fi is back.
  for _ in $(seq 24); do
    curl -fsS -o /dev/null --max-time 5 https://github.com && return 0
    sleep 5
  done
  return 1
}

update_dotfiles() {
  # Dotfiles are symlinks into this repo, so local edits are live config.
  # Never touch them: say so and leave it for a human to commit.
  if [ -n "$(git -C "$REPO" status --porcelain)" ]; then
    echo "    uncommitted changes in $REPO, not pulling:"
    git -C "$REPO" status --short
    return 1
  fi
  git -C "$REPO" pull --ff-only || return 1
  (cd "$REPO" && MISE_ENV=linux mise dotfiles apply --yes)
}

# The inhibitor keeps a laptop from suspending in the middle of an rpm transaction.
update_dnf() {
  sudo -n systemd-inhibit --what=sleep:shutdown --why="dnf upgrade" \
    dnf -y upgrade --refresh
}

# flatpak wants a session bus even for --system. sudo drops the user's, and with
# no display (timer, ssh) it can't start one: "Cannot autolaunch D-Bus".
update_flatpak_system() {
  sudo -n dbus-run-session -- flatpak update --system --noninteractive -y
}

# Skips apps installed from a file:// remote. Those are local builds (Postio),
# where "update" can mean going back to an older one, which flatpak refuses,
# failing the whole run.
update_flatpak_user() {
  local built refs
  built=$(flatpak remotes --user --columns=name,url | awk -F'\t' '$2 ~ /^file:/ {print $1}')
  mapfile -t refs < <(flatpak list --user --columns=ref,origin |
    awk -F'\t' -v built="$built" '
      BEGIN { n = split(built, b, "\n"); for (i = 1; i <= n; i++) skip[b[i]] }
      $1 != "" && !($2 in skip) { print $1 }')
  [ "${#refs[@]}" -gt 0 ] || return 0
  flatpak update --user --noninteractive -y "${refs[@]}"
}

# From $HOME, so that only the global config applies and not a project's.
update_mise() {
  cd "$HOME" || return 1
  mise self-update --yes --no-plugins || return 1
  mise install --yes && mise upgrade --yes
}

if ! wait_for_network; then
  echo "==> No network, giving up" >&2
  exit 1
fi

step "dotfiles" update_dotfiles
# mise waits for dnf: it may compile ruby or erlang against libraries that dnf
# is replacing. The flatpak installations are separate from everything else.
{ step "dnf" update_dnf; step "mise" update_mise; } &
step "flatpak (system)" update_flatpak_system &
step "flatpak (user)" update_flatpak_user &
wait

printf '\n==> Declared packages that are not installed (mise bootstrap packages apply)\n'
sed -n 's/^"dnf:\([^"]*\)".*/\1/p' "$REPO/mise.linux.toml" | while read -r p; do
  rpm -q --whatprovides "$p" >/dev/null 2>&1 || echo "    $p"
done

printf '\n==> Summary\n'
if ! dnf needs-restarting -r >/dev/null 2>&1; then
  echo "    reboot needed to finish applying updates"
  notify "Reboot needed" "Updates are installed; restart when convenient."
fi
mapfile -t failed < <(cat "$tmp/failed" 2>/dev/null)
if [ "${#failed[@]}" -gt 0 ]; then
  printf '    failed: %s\n' "${failed[@]}"
  notify "Update failed" "${failed[*]}. See: journalctl --user -u update-all"
  exit 1
fi
echo "    all steps ok"
exit 0
