#!/usr/bin/env bash
#
# Install Visual Studio Code on Linux from Microsoft's own rpm repo, so that
# `code` is a real /usr/bin/code on $PATH.
#
# Run with: mise run vscode
#
# Not a flatpak, for the same class of reason as 1Password and Thunderbird.
# The Flathub build is a wrapper that runs the editor inside the sandbox: its
# `code` entry point is `flatpak run com.visualstudio.code`, which is not on
# $PATH, and a terminal outside the sandbox is not the terminal the editor's
# tasks and integrated shell run in. Extensions see the runtime's toolchain
# rather than the mise shims in home/mise-global.toml, so ruby/node/go
# versions disagree with every other terminal on the box.
#
# The repo is third-party (Microsoft's own), like 1Password's and osquery's;
# the key fingerprint is pinned below and verified before the repo is trusted.
#
# The repo file is named vscode.repo with id `code` on purpose — that is
# exactly what the rpm's own post-install writes if it doesn't already exist,
# so matching it keeps the package from adding a second copy of the same repo.
#
set -uo pipefail

KEY_URL="https://packages.microsoft.com/keys/microsoft.asc"
KEY_FPR="BC528686B50D79E339D3721CEB3E94ADBE1229CF"   # Microsoft (Release signing)
REPO_FILE="/etc/yum.repos.d/vscode.repo"

case "$(uname -s)" in
  Darwin)
    echo "==> macOS: VS Code comes from the brew cask in mise.macos.toml."
    echo "    That cask also links the 'code' shim into the Homebrew prefix,"
    echo "    so the CLI works there without any of this."
    exit 0
    ;;
esac

command -v dnf >/dev/null 2>&1 || {
  echo "==> Not a dnf system. Debian/Ubuntu use the equivalent apt repo:" >&2
  echo "    https://code.visualstudio.com/docs/setup/linux#_debian-and-ubuntu-based-distributions" >&2
  exit 1
}

if rpm -q code >/dev/null 2>&1; then
  echo "==> Already installed: $(rpm -q code)"
else
  # Verify the key's fingerprint BEFORE trusting the repo, rather than after.
  echo "==> Verifying signing key"
  # --with-colons for the same reason as scripts/install-1password.sh: the
  # human-readable fingerprint is space-separated quads with a double space in
  # the middle, and field 10 of the fpr line is the bare hex instead.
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
  # Not per-architecture, unlike osquery's: this one repo carries x86_64 and
  # aarch64 side by side, so there is no $basearch in the baseurl.
  sudo tee "$REPO_FILE" >/dev/null <<EOF
[code]
name=Visual Studio Code
baseurl=https://packages.microsoft.com/yumrepos/vscode
enabled=1
autorefresh=1
gpgcheck=1
gpgkey=$KEY_URL
EOF

  sudo dnf -y makecache --repo=code >/dev/null 2>&1

  echo "==> Installing"
  sudo dnf install -y code || exit 1
fi

# A pre-existing flatpak install keeps its own launcher entry and its own
# config under ~/.var/app, and is the thing this script exists to replace.
if flatpak list --app 2>/dev/null | grep -q com.visualstudio.code; then
  echo
  echo "==> WARNING: the flatpak build is still installed and will shadow this"
  echo "    one in the launcher."
  echo "    flatpak uninstall com.visualstudio.code"
  echo
  echo "    Its settings and extensions live under a different root and do NOT"
  echo "    carry over; the native install reads ~/.config/Code/User and"
  echo "    ~/.vscode/extensions instead of:"
  echo "      ~/.var/app/com.visualstudio.code/config/Code/User"
  echo "      ~/.var/app/com.visualstudio.code/data/vscode/extensions"
  echo "    Copy anything you want to keep before adding --delete-data."
fi

cat <<'EOF'

==> Installed. `code` is /usr/bin/code — no wrapper, no sandbox.

    Verify:
      command -v code && code --version
      code --list-extensions

    Settings Sync (the account icon, bottom left) is the supported way to pull
    an existing profile down rather than copying files across by hand.
EOF
