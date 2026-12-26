#!/usr/bin/env bash
#
# Enroll this workstation into Fleet, using osquery's native TLS remote API —
# no fleetd/orbit. Same flags and secret shape as the homelab `osquery`
# Ansible role, which enrolls the LXC fleet over apt; this is the dnf half,
# for a Fedora workstation.
#
# Run with: mise run osquery
#
# Why this lives here rather than in the homelab repo, next to the role it
# mirrors: Semaphore applies that repo by pushing SSH from inside the lab, and
# it has no route back to a laptop that reaches the lab *through* Tailscale.
# The subnet router advertises the lab to the tailnet, not the tailnet to the
# lab. A workstation has to enroll itself, so the workstation repo owns it.
#
# NOTHING BELOW NAMES THE FLEET SERVER, DELIBERATELY. This repo is public and
# the homelab one is not, and that repo's Caddy config serves every service
# off a single wildcard certificate precisely so the internal service
# inventory stays out of the public Certificate Transparency logs. A hostname
# committed here would undo that for one host, in a repo anyone can read. It
# comes from $FLEET_HOST instead, which mise.local.toml sets and .gitignore
# keeps out of the repo. Falls back to asking.
#
set -uo pipefail

# osquery's rpm signing key, verified BEFORE the repo is trusted — same shape
# as scripts/install-1password.sh.
KEY_URL="https://pkg.osquery.io/rpm/GPG"
KEY_FPR="1484120AC4E9F8A1A577AEEE97A80C63C9D8B80B"
KEY_DEST="/etc/pki/rpm-gpg/RPM-GPG-KEY-osquery"
REPO_FILE="/etc/yum.repos.d/osquery.repo"

# The rpm remote is laid out per-architecture, unlike the deb one the Ansible
# role uses: that is a single flat `deb main`, but repomd.xml exists only
# under /rpm/$basearch/. pkg.osquery.io redirects to pkg.osquerypackages.com,
# so point at the destination and skip a redirect on every metadata refresh.
BASEURL='https://pkg.osquerypackages.com/rpm/$basearch/'

HOMELAB="${HOMELAB_REPO:-$HOME/src/homelab}"
FLAGS_FILE="/etc/osquery/osquery.flags"
SECRET_FILE="/etc/osquery/secret"

say()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
warn() { printf '\033[1;33m    ! %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m==> %s\033[0m\n' "$*" >&2; exit 1; }

# --- platform guards -------------------------------------------------------
case "$(uname -s)" in
  Darwin)
    echo "==> macOS: osquery would come from a brew cask, and Fleet's macOS"
    echo "    enrollment wants a signed .pkg rather than these flags. Not"
    echo "    wired up here."
    exit 0
    ;;
esac

command -v dnf >/dev/null 2>&1 || die "Not a dnf system — the homelab osquery role covers apt hosts."

# --- where is Fleet? -------------------------------------------------------
# $FLEET_HOST, set in mise.local.toml (gitignored) so `mise run osquery` picks
# it up without it being committed. Prompts if unset, which is what a fresh
# box that has not written its mise.local.toml yet will do.

# --- the enroll secret -----------------------------------------------------
# Single source of truth is fleet_enroll_secret in the homelab vault, which is
# what the Ansible role hands the LXC hosts. Reading it needs the vault
# password, which ~/.ansible/vault_pass pulls from 1Password — so `op` has to
# be unlocked. Falls back to asking, so a box without the homelab checkout can
# still enroll.
resolve_enroll_secret() {
  [ -n "${FLEET_ENROLL_SECRET:-}" ] && { printf '%s' "$FLEET_ENROLL_SECRET"; return 0; }

  local vault="$HOMELAB/ansible/group_vars/all/vault.yml" secret
  if [ -r "$vault" ] && command -v ansible-vault >/dev/null 2>&1; then
    secret=$(cd "$HOMELAB/ansible" && ansible-vault view group_vars/all/vault.yml 2>/dev/null |
      sed -n 's/^fleet_enroll_secret:[[:space:]]*//p' | head -1 | sed 's/^"//; s/"$//')
    [ -n "$secret" ] && { printf '%s' "$secret"; return 0; }
  fi
  return 1
}

FLEET_HOST_RESOLVED="${FLEET_HOST:-}"
if [ -z "$FLEET_HOST_RESOLVED" ]; then
  warn "\$FLEET_HOST is not set. Set it in mise.local.toml:"
  warn "  [env]"
  warn '  FLEET_HOST = "fleet.example.com"'
  printf '    Fleet hostname (no scheme): '
  read -r FLEET_HOST_RESOLVED
  [ -n "$FLEET_HOST_RESOLVED" ] || die "No Fleet hostname given."
fi

ENROLL_SECRET=$(resolve_enroll_secret) || true
if [ -z "$ENROLL_SECRET" ]; then
  warn "Could not read fleet_enroll_secret from the homelab vault."
  warn "Is 'op' unlocked? ~/.ansible/vault_pass shells out to it."
  printf '    Fleet enroll secret (input hidden): '
  read -rs ENROLL_SECRET; echo
  [ -n "$ENROLL_SECRET" ] || die "No enroll secret given."
fi

say "Enrolling $(hostname) into Fleet at $FLEET_HOST_RESOLVED"

# Fail early and loudly rather than letting osqueryd retry a bad host forever
# in the background, where the only symptom is a host that never appears.
if ! curl -fsS -o /dev/null --max-time 10 "https://$FLEET_HOST_RESOLVED/healthz"; then
  die "https://$FLEET_HOST_RESOLVED/healthz is not answering — is Tailscale up?"
fi
info "server healthy"

# --- install ---------------------------------------------------------------
if rpm -q osquery >/dev/null 2>&1; then
  info "already installed: $(rpm -q osquery)"
else
  say "Verifying signing key"
  # --with-colons for the same reason as install-1password.sh: the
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
  info "$KEY_FPR OK"

  sudo curl -fsSL -o "$KEY_DEST" "$KEY_URL" || die "could not write $KEY_DEST"
  sudo rpm --import "$KEY_DEST" || die "rpm --import failed"

  say "Adding $REPO_FILE"
  sudo tee "$REPO_FILE" >/dev/null <<EOF
[osquery]
name=osquery RPM repository
baseurl=$BASEURL
enabled=1
gpgcheck=1
gpgkey=file://$KEY_DEST
EOF

  sudo dnf -y makecache --repo=osquery >/dev/null 2>&1

  say "Installing osquery"
  sudo dnf install -y osquery || die "dnf install osquery failed"
fi

# --- configure -------------------------------------------------------------
say "Writing enrollment config"

sudo install -d -m 0755 /etc/osquery

# 0600 root: the enroll secret is a bearer credential — anything holding it can
# register a new host against the Fleet server.
umask 077
printf '%s' "$ENROLL_SECRET" | sudo tee "$SECRET_FILE" >/dev/null
sudo chown root:root "$SECRET_FILE"
sudo chmod 0600 "$SECRET_FILE"
info "$SECRET_FILE (0600 root)"

# Mirrors roles/osquery/templates/osquery.flags.j2 in the homelab repo. Keep
# the two in step: a flag that changes there and not here means this host
# starts reporting differently from every LXC.
sudo tee "$FLAGS_FILE" >/dev/null <<EOF
--enroll_secret_path=$SECRET_FILE
--tls_hostname=$FLEET_HOST_RESOLVED
--enroll_tls_endpoint=/api/v1/osquery/enroll
--config_plugin=tls
--config_tls_endpoint=/api/v1/osquery/config
--config_refresh=60
--logger_plugin=tls
--logger_tls_endpoint=/api/v1/osquery/log
--disable_distributed=false
--distributed_plugin=tls
--distributed_interval=10
--distributed_tls_max_attempts=3
--distributed_tls_read_endpoint=/api/v1/osquery/distributed/read
--distributed_tls_write_endpoint=/api/v1/osquery/distributed/write
--host_identifier=hostname
EOF
sudo chmod 0644 "$FLAGS_FILE"
info "$FLAGS_FILE (host_identifier=hostname, so Fleet lists this box as $(hostname))"

# --- run -------------------------------------------------------------------
say "Starting osqueryd"
sudo systemctl enable --now osqueryd || die "could not enable osqueryd"
sudo systemctl restart osqueryd

sleep 5
if systemctl is-active --quiet osqueryd; then
  info "osqueryd active"
else
  warn "osqueryd is not active:"
  systemctl status osqueryd --no-pager -l | sed 's/^/      /' | head -20
fi

# Fedora runs SELinux enforcing and the upstream rpm ships no policy of its
# own, so osqueryd lands in unconfined_service_t. It has worked here, but a
# denial would show up as tables silently returning nothing rather than as a
# crash — worth checking once.
if [ "$(getenforce 2>/dev/null)" = "Enforcing" ]; then
  denials=$(sudo ausearch -m avc -ts recent 2>/dev/null | grep -c osquery || true)
  if [ "${denials:-0}" -gt 0 ]; then
    warn "$denials recent SELinux denials mention osquery:"
    warn "  sudo ausearch -m avc -ts recent -c osqueryd"
  else
    info "SELinux enforcing, no osquery denials so far"
  fi
fi

cat <<EOF

$(say "Done")
    This host enrolls on osqueryd's first check-in; it should appear in
    Fleet within a minute or so.

    Verify:
      sudo systemctl status osqueryd
      sudo journalctl -u osqueryd -n 30 --no-pager
      sudo osqueryi --flagfile $FLAGS_FILE "select * from osquery_info;"

    To re-enroll against a different server, or after rotating the secret:
      FLEET_HOST=... mise run osquery

EOF
