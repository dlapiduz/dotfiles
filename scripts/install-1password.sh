#!/usr/bin/env bash
#
# Install the 1Password desktop app on Linux from 1Password's own rpm repo.
#
# Run with: mise run 1password
#
# Why not `flatpak:com.onepassword.OnePassword` in mise.linux.toml, like every
# other GUI app here: the sandboxed builds cannot expose the SSH agent socket
# to the host, and cannot do CLI integration. Upstream states this plainly —
# with Flatpak or Snap you lose "the ability to unlock 1Password CLI with
# system authentication" and cannot use the SSH agent at all.
#
# That breaks two things this repo depends on:
#
#   home/sshconfig      its github.com IdentityAgent blocks are gated on a
#                       1Password agent socket existing. Under Flatpak none
#                       ever appears, so git falls back to on-disk keys and
#                       pushes fail with "Permission denied (publickey)".
#   op (mise-global)    needs "Integrate with 1Password CLI" in the desktop
#                       app, which the sandbox does not offer, so `op` cannot
#                       use the app session at all.
#
# The repo is third-party (1Password's own), like the ghostty COPR. Key
# fingerprint is pinned below and checked before the repo is trusted.
#
set -uo pipefail

KEY_URL="https://downloads.1password.com/linux/keys/1password.asc"
KEY_FPR="3FEF9748469ADBE15DA7CA80AC2D62742012EA22"
REPO_FILE="/etc/yum.repos.d/1password.repo"

case "$(uname -s)" in
  Darwin)
    echo "==> macOS: 1Password comes from the brew cask in mise.macos.toml."
    exit 0
    ;;
esac

command -v dnf >/dev/null 2>&1 || {
  echo "==> Not a dnf system. Debian/Ubuntu use the equivalent apt repo:" >&2
  echo "    https://support.1password.com/install-linux/#debian-or-ubuntu" >&2
  exit 1
}

if rpm -q 1password >/dev/null 2>&1; then
  echo "==> Already installed: $(rpm -q 1password)"
else
  # Verify the key's fingerprint BEFORE trusting the repo, rather than after.
  echo "==> Verifying signing key"
  # --with-colons, not the human-readable form: gpg prints the fingerprint as
  # space-separated quads with a DOUBLE space in the middle, which is easy to
  # write a regex for and get subtly wrong. Field 10 of the fpr line is the
  # bare hex.
  got=$(curl -fsSL "$KEY_URL" | gpg --show-keys --with-colons 2>/dev/null |
    awk -F: '/^fpr:/{print $10; exit}')
  if [ "$got" != "$KEY_FPR" ]; then
    echo "==> Key fingerprint mismatch — refusing to add the repo." >&2
    echo "    expected $KEY_FPR" >&2
    echo "    got      ${got:-<none>}" >&2
    exit 1
  fi
  echo "    $KEY_FPR OK"

  sudo rpm --import "$KEY_URL" || exit 1

  echo "==> Adding $REPO_FILE"
  sudo tee "$REPO_FILE" >/dev/null <<EOF
[1password]
name=1Password Stable Channel
baseurl=https://downloads.1password.com/linux/rpm/stable/\$basearch
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey="$KEY_URL"
EOF

  # repo_gpgcheck needs the key in dnf's own keyring too; -y accepts the
  # import prompt, which would otherwise hang a non-interactive run.
  sudo dnf -y makecache --repo=1password >/dev/null 2>&1

  echo "==> Installing"
  sudo dnf install -y 1password || exit 1
fi

# A pre-existing flatpak install would keep shadowing the native one in the
# launcher and is the thing this script exists to replace.
if flatpak list --app 2>/dev/null | grep -q com.onepassword.OnePassword; then
  echo
  echo "==> WARNING: the flatpak build is still installed and will conflict."
  echo "    sudo flatpak uninstall com.onepassword.OnePassword"
  echo "    (its data stays in ~/.var/app/com.onepassword.OnePassword)"
fi

cat <<'EOF'

==> Installed. Two toggles must still be set BY HAND in the app, since
    neither has a CLI or config-file equivalent:

      Settings > Developer > Use the SSH agent
        creates ~/.1password/agent.sock, which the github.com blocks in
        home/sshconfig are gated on. Without it git push over SSH fails
        with "Permission denied (publickey)".

      Settings > Developer > Integrate with 1Password CLI
        without it `op` prompts for a full sign-in on every invocation.

    Verify with:
      ls -l ~/.1password/agent.sock
      ssh -T git@github.com
EOF
