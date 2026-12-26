#!/usr/bin/env bash
#
# Keep the git repos in ~/src the same on two machines.
#
#   mise run sync-src -- user@host             sync both ways
#   mise run sync-src -- user@host --dry-run   only say what would happen
#
# On each machine: clones GitHub repos the other one has, then fast-forwards
# the clean ones. Never touches a repo with uncommitted changes, and never
# merges, rebases, switches branch or deletes. What it can't sync (no remote,
# not a git repo, diverged) it lists. Set SRC_PEER in mise.local.toml to leave
# the host out.
#
set -uo pipefail

PEER="${SRC_PEER:-}"
DRY=0
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    -*) echo "unknown argument: $a" >&2; exit 1 ;;
    *) PEER="$a" ;;
  esac
done
[ -n "$PEER" ] || { echo "usage: $0 user@host [--dry-run]" >&2; exit 1; }

# Both halves run on either machine through `bash -s`, so they must not rely
# on anything else in this file.
list_repos() {
  cd ~/src || exit 1
  for d in */; do
    d=${d%/}
    [ -d "$d/.git" ] || continue
    url=$(git -C "$d" config --get remote.origin.url) || url=
    # https and ssh spellings of one repo must compare equal, and a token
    # embedded in a URL must not travel to the other machine.
    url=$(printf '%s' "$url" | sed -E 's#^https://[^/@]*@#https://#; s#^(ssh://)?git@github\.com[:/]#https://github.com/#; s#\.git$##')
    printf '%s\t%s\n' "$d" "${url:--}"
  done
}

apply_repos() {
  DRY=$1
  cd ~/src || exit 1
  export GIT_TERMINAL_PROMPT=0
  export GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=10"

  while IFS=$'\t' read -r d url; do
    [ -n "$d" ] || continue
    if [ -e "$d" ]; then
      # `|| true`: no origin is an answer here, not an error.
      mine=$(git -C "$d" config --get remote.origin.url 2>/dev/null || true)
      mine=$(printf '%s' "$mine" | sed -E 's#^https://[^/@]*@#https://#; s#^(ssh://)?git@github\.com[:/]#https://github.com/#; s#\.git$##')
      [ "${mine:--}" = "$url" ] || echo "  differs   $d: ${mine:--} here, $url there"
      continue
    fi
    case "$url" in
      https://github.com/*)
        if [ "$DRY" = 1 ]; then echo "  would clone $d"; continue; fi
        if git clone -q "$url" "$d" </dev/null; then echo "  cloned    $d"
        else echo "  FAILED    clone $d"; fi ;;
      *) echo "  no remote $d (only on the other machine)" ;;
    esac
  done

  update_one() {
    d=$1
    git -C "$d" config --get remote.origin.url >/dev/null || return 0
    if [ -n "$(git -C "$d" status --porcelain 2>/dev/null)" ]; then
      echo "  dirty     $d, left alone"; return 0
    fi
    [ "$DRY" = 1 ] && return 0
    timeout 120 git -C "$d" fetch -q origin </dev/null 2>/dev/null ||
      { echo "  FAILED    fetch $d"; return 0; }
    git -C "$d" rev-parse -q --verify '@{u}' >/dev/null 2>&1 ||
      { echo "  no upstream $d ($(git -C "$d" branch --show-current))"; return 0; }
    read -r ahead behind < <(git -C "$d" rev-list --left-right --count 'HEAD...@{u}')
    if [ "$ahead" -gt 0 ] && [ "$behind" -gt 0 ]; then echo "  diverged  $d (+$ahead -$behind)"
    elif [ "$ahead" -gt 0 ]; then echo "  unpushed  $d (+$ahead)"
    elif [ "$behind" -gt 0 ]; then
      if git -C "$d" merge -q --ff-only '@{u}' >/dev/null 2>&1; then echo "  updated   $d (-$behind)"
      else echo "  FAILED    fast-forward $d"; fi
    fi
  }
  # A few at a time: enough to be quick without hammering GitHub or the disk.
  for d in */; do
    d=${d%/}
    [ -d "$d/.git" ] || continue
    update_one "$d" &
    while [ "$(jobs -rp | wc -l)" -ge 6 ]; do wait -n; done
  done
  wait
}

peer() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$PEER" 'bash -s'; }

here=$(list_repos) || exit 1
there=$({ declare -f list_repos; echo list_repos; } | peer) ||
  { echo "cannot reach $PEER" >&2; exit 1; }

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

# The two machines are independent, so do them at the same time.
{ apply_repos "$DRY" <<<"$there"; } >"$tmp/here" 2>&1 &
{
  declare -f apply_repos
  printf 'apply_repos %q <<<%q\n' "$DRY" "$here"
} | peer >"$tmp/there" 2>&1 &
wait

echo "==> $(uname -n)"; sort "$tmp/here"
echo "==> $PEER"; sort "$tmp/there"
! grep -q '^  FAILED' "$tmp/here" "$tmp/there"
