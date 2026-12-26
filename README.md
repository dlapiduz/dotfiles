# dotfiles

macOS and Linux setup managed with [mise](https://mise.jdx.dev) — dotfiles,
system packages, language runtimes, git repos and macOS defaults, all declared
in `mise.toml` and `home/mise-global.toml`.

> **[DESKTOP.md](DESKTOP.md)** — hotkeys and day-to-day usage for the GNOME
> desktop tools (dictation, OCR, stay-awake, clipboard history, shell tools).
> This file covers how they're *installed*; that one covers how to *use* them.

## Quick start

```sh
git clone https://github.com/dlapiduz/dotfiles ~/src/dotfiles
cd ~/src/dotfiles
mise trust

MISE_ENV=macos mise bootstrap     # macOS
MISE_ENV=linux mise bootstrap     # Linux

mise run macos                    # macOS only, needs sudo
```

`MISE_ENV` selects the platform package list (`mise.macos.toml` /
`mise.linux.toml`). You only pass it by hand on a fresh machine — once the
dotfiles are applied, `zshrc` exports it automatically from `uname`.

### Linux distros

`mise.linux.toml` carries Debian/Ubuntu (`apt`) and Fedora (`dnf`) entries in
the same file — mise skips any whose manager isn't installed, the same way it
skips `apk` everywhere else. `flatpak` covers GUI apps on both.

Verified on **Pop!_OS 24.04** (apt) and **Fedora 44** (dnf).

Fedora renames two things you'd otherwise get wrong: `wget` is now the
`wget2-wget` shim, and `zlib-devel` no longer exists — `zlib-ng-compat-devel`
provides `zlib.h` and declares `Provides: zlib-devel`. `git-secrets` has no
Fedora package at all and is install-by-hand there.

**1Password (app and CLI) is the native rpm, not a flatpak or a mise plugin.**
The Flatpak build is sandboxed out of system-authentication unlock *and* the
SSH agent, which breaks `op read` (the homelab `~/.ansible/vault_pass` shim)
and the github.com `IdentityAgent` in `home/sshconfig`; the mise-managed
`1password-cli` tool was also unreliable, so `op` now comes from the same rpm
repo as the desktop app instead. That repo needs adding once before
`mise bootstrap` — mise can't add repos, so the packages step fails without it.
The commands are in the `dnf:1password` comment in `mise.linux.toml`.

**VS Code is the native rpm too**, for a related reason: the Flathub build's
`code` entry point is `flatpak run com.visualstudio.code`, so there is no
`code` on `$PATH` to open a file from a shell, and the integrated terminal runs
inside the sandbox — where extensions resolve `ruby`/`node`/`go` from the
runtime instead of the mise shims in `home/mise-global.toml`, disagreeing with
every other terminal on the box. Microsoft's yum repo needs adding once before
`mise bootstrap`, same as 1Password's: `mise run vscode`. macOS needs none of
this — `brew-cask:visual-studio-code` links the `code` shim itself.

### Linux: two extra steps

**Run the first bootstrap from a desktop terminal, not over SSH.** Two steps
need a session that can prompt you:

- `chsh` (the login-shell step) authenticates through PAM, *not* sudo. With no
  TTY it fails — and since it runs before the tools step, the whole bootstrap
  aborts and nothing gets installed.
- `flatpak install --system` needs polkit authorization.

If you're stuck on a headless box, do those two out of band and re-run:

```sh
sudo chsh -s /bin/zsh "$USER"
sudo flatpak install --system --noninteractive flathub <app-ids>
```

**Add Flathub as a system remote first.** mise installs flatpaks with
`--system`, and a user-scoped remote isn't visible there — you'd get
`No remote refs found`:

```sh
sudo flatpak remote-add --system --if-not-exists flathub \
  https://dl.flathub.org/repo/flathub.flatpakrepo
```

`mise bootstrap` runs, in order: install packages → clone repos → apply
dotfiles → set login shell → write macOS defaults → install tools → run the
`bootstrap` task. Every step converges, so re-running is safe and idempotent.

## Everyday commands

| Command | What it does |
| --- | --- |
| `mise bootstrap` | Re-converge everything |
| `mise bootstrap status` | Show what's out of sync |
| `mise bootstrap --dry-run` | Show what would change |
| `mise dotfiles status` / `apply` | Dotfile drift / symlink them |
| `mise bootstrap packages status` | Show missing or outdated brew packages |
| `mise ls` | Show global tool versions |
| `mise use -g node@24` | Change a global tool version |
| `mise upgrade` | Update mise-managed tools |
| `mise run update` | Linux: pull dotfiles, then update dnf, flatpak and mise (`-- --install` makes it daily) |
| `mise run sync-src -- user@host` | Clone missing repos and fast-forward clean ones in `~/src` on both machines |
| `mise run macos` | macOS tweaks that need sudo |
| `mise run linux-desktop` | Key repeat + energy settings for COSMIC/GNOME |
| `mise run gnome-bootstrap` | Install + enable the GNOME extension set |
| `mise run ghostty` | Install Ghostty on Linux (not packaged; see below) |
| `mise run vscode` | Add Microsoft's rpm repo and install VS Code (needed before `dnf:code`) |
| `mise run fonts` | Install MesloLGS NF fonts for powerlevel10k |

Add a dotfile with `mise dotfiles add ~/.somerc --source home/somerc`.

## Layout

```
mise.toml                    # shared: dotfiles, repos, macOS defaults, hooks, tasks
mise.macos.toml              # Homebrew formulae + casks   (MISE_ENV=macos)
mise.linux.toml              # apt + dnf + flatpak         (MISE_ENV=linux)
home/                        # the dotfiles themselves (symlinked into ~)
  zshrc  p10k.zsh  vimrc  gitconfig  gitignore_global
  mise-global.toml           # -> ~/.config/mise/config.toml (global [tools])
scripts/
  macos-extras.sh            # macOS tweaks `defaults write` can't express (sudo)
  restart-affected-apps.sh   # post-defaults hook
  omz-sparse-checkout.sh     # post-repos hook
  install-fonts.sh           # MesloLGS NF
  gnome-bootstrap.sh         # GNOME extensions: install + enable, one list
```

Dotfiles are **symlinked**, so editing `~/.zshrc` edits `home/zshrc` here and
shows up in `git status`. That includes edits made by installers that append to
`~/.zshrc` (LM Studio, gcloud, …) — intentional, so you can review them.

If mise refuses with `exists but is not a symlink`, the target is a real file:
back it up, then `mise dotfiles apply --force`.

### Machine-local shell config

`zshrc` sources `~/.zshrc.local` if it exists. That file is deliberately not
tracked — put host-specific `PATH` entries, private tool integrations and
anything else that shouldn't be public there, and this repo stays portable.

## Cross-platform

One repo, both machines. Most of it is platform-agnostic — dotfiles, the
oh-my-zsh/powerlevel10k clones, and all 29 tools in `home/mise-global.toml`
work unchanged on either OS.

Ten of those 29 are the interactive shell tools taken from Omarchy's default
set (`fzf`, `zoxide`, `ripgrep`, `eza`, `fd`, `bat`, `tealdeer`, `lazygit`,
`lazydocker`, `btop`). They're single static binaries, so mise installs them
the same way on both machines and neither needs brew or dnf for them. Their
aliases and hooks — `eza` as `ls`, `zoxide` bound to `cd`, `fzf`'s `Ctrl-R`,
`bat` as the man pager — are at the bottom of `home/zshrc`, after mise
activation for the same reason direnv is.

mise skips whatever doesn't apply: `[bootstrap.macos.defaults]` reports
`57 entries skipped (only available on macos)` on Linux, and `brew-cask:`
entries skip the same way.

**`brew:` formulae are the exception — they do NOT self-skip on Linux.**
Homebrew can run there, so mise takes those entries seriously and will install
Linuxbrew into `/home/linuxbrew` to satisfy them. That's why packages are split
into `mise.macos.toml` / `mise.linux.toml` selected by `MISE_ENV`, rather than
living together in `mise.toml`. `[bootstrap.packages]` has no per-entry `os`
filter — nested tables, `platform =` and `platforms = []` are all rejected —
so the env-file split is the mechanism.

Platform-specific behaviour elsewhere:

| Thing | Handling |
| --- | --- |
| `install-fonts.sh` | `~/Library/Fonts` on macOS, `~/.local/share/fonts` + `fc-cache` on Linux |
| `macos-extras.sh`, `restart-affected-apps.sh` | exit early when `uname -s` isn't `Darwin` |
| `/opt/homebrew/opt/curl/bin` in `zshrc` | only added when the directory exists |
| key repeat + energy settings | `[bootstrap.macos.defaults]` on macOS, `mise run linux-desktop` on Linux |
| `login_shell = "/bin/zsh"` | works on both — Ubuntu merged `/usr`, so `/bin` is a symlink to `usr/bin`. zsh isn't preinstalled on Pop!_OS, but packages are installed before the login-shell step |

**Run the first Linux bootstrap from a real terminal, not over SSH-without-a-TTY.**
The login-shell step runs `chsh`, which authenticates through PAM and prompts
for your password — it does *not* go through sudo. With no TTY it fails with
`PAM: Authentication failure`, and because the login-shell step comes *before*
the tools step, the whole run aborts and no tools get installed. If you hit it,
set the shell out of band and re-run:

```sh
sudo chsh -s /bin/zsh "$USER"
MISE_ENV=linux mise bootstrap
```

## Homebrew vs mise

mise owns language runtimes and self-contained CLI binaries; Homebrew owns
system libraries and GUI apps. mise cannot install `.app` bundles, so casks
stay with brew permanently.

**Update mise-managed tools with `mise upgrade`, not `brew upgrade`.**

These stay on Homebrew for concrete reasons — re-checked, not assumed:

| Package | Why |
| --- | --- |
| `git`, `curl`, `wget`, `git-secrets` | no mise backend; `ubi:` fails too (source tarballs, no release binaries) |
| `coreutils` | brew ships **GNU**; mise only has `uutils`, a separate Rust reimplementation with different behaviour |
| `ansible` | `pipx:ansible` works but is a major version bump |
| `chromedriver` | the mise plugin tops out at Chrome **115**; must track the installed Chrome's major version |
| `claude` | mise's entry is the **CLI** (`claude-code`); the cask is the **desktop app** |
| `1password` | both halves are Homebrew now: `brew-cask:1password` (desktop app) and `brew:1password-cli` (`op`) — the mise `1password-cli` plugin was unreliable, so this mirrors the dnf-based fix on Linux |
| all other casks | GUI apps, no mise backend |

Five casks can't be resolved by mise at all, and **one unresolvable cask aborts
the entire packages step**, so they're deliberately undeclared and installed by
hand: `firefox` and `zoom` (unsupported artifact types `command_wrapper` /
`postflight_steps`), `microsoft-teams` (pkg installer choices), `authy` and
`wireshark` (no cask API metadata). Re-test after `mise self-update`.

## Gotchas

Things that will bite if forgotten. Verified against mise **2026.7.12** on
macOS 26.

**Rust is rustup's, not mise's.** `[tools] rust` is listed, but mise's
`core:rust` backend doesn't install Rust — it symlinks its install dir to
`~/.cargo/bin`, delegating to rustup. Keep rustup, `~/.cargo` and `~/.rustup`
installed; `rustup update` is what actually changes the version, and the pin
only records intent.

**Don't enable oh-my-zsh's `mise` plugin.** It works, but it activates mise at
plugin-load time — before the `PATH` prepends further down `zshrc`. Later
prepends then win, and a stray binary elsewhere on `PATH` silently shadows the
version you pinned. mise is activated at the *bottom* of `zshrc` instead, with
the plugin's completion setup copied alongside it.

**Don't `rm -rf` anything inside `~/.oh-my-zsh`.** Deleting tracked files
leaves the repo dirty, and mise then refuses to converge it (`has local
changes; commit, stash, or clean them`) — which breaks `mise bootstrap`
entirely. Exclude paths via `scripts/omz-sparse-checkout.sh` instead, which
keeps the working tree clean so `git pull --ff-only` still succeeds.

**`[bootstrap.macos.defaults]` only accepts bool / integer / float / string.**
Dict and array values are silently warned about and skipped — those live in
`scripts/macos-extras.sh`.

**mise expands neither `~` nor `{{env.HOME}}` in defaults values.** Anything
needing an absolute `$HOME` path (`com.apple.screencapture location`, Finder's
`NewWindowTargetPath`) lives in `scripts/macos-extras.sh`, so it stays portable
across usernames rather than hardcoding `/Users/diego`.

**Old Python builds fail attestation.** python-build-standalone releases from
before GitHub artifact attestations are rejected unless you set
`python.github_attestations = false`. Prefer a newer patch release over
disabling verification.

**`"latest"` means latest**, so a package reports `missing` when it's merely
outdated, and `mise bootstrap` will upgrade it. Pin a version if you don't want
that.

**`[bootstrap.repos]` reports `differs` when a clone is behind its branch.**
`mise bootstrap` fast-forwards oh-my-zsh and powerlevel10k. Pin `ref` to a tag
or SHA if you'd rather they stay put.

**`mise run macos` needs sudo** and changes power management, unhides
`/Volumes`, and enables Touch ID for sudo. Read it before running.

### Ghostty on Linux

Ghostty isn't in Fedora's or Debian's official repos and has **no Flathub
build**, so there's no `dnf:` / `apt:` / `flatpak:` entry that would work.
`mise run ghostty` handles it, preferring the least-third-party option
available:

1. **Snap** if snapd is present — the only Linux build Ghostty produces itself
2. **Fedora** — COPR `scottames/ghostty` (community-maintained)
3. **Debian/Ubuntu** — the `.deb` from `mkasberg/ghostty-ubuntu`
   (community-maintained), fetched from the GitHub release rather than piping
   upstream's install script into a shell, so you can see the artifact first

On macOS it's the `brew-cask:ghostty` entry and the script just says so.

## Desktop settings on Linux

`mise run linux-desktop` applies the COSMIC/GNOME equivalents of the macOS key
repeat and energy defaults. It writes whichever of the two is present, so a box
with both installed gets both.

The units differ three ways, which is the whole reason this needs a script:

| Setting | macOS | COSMIC | GNOME |
| --- | --- | --- | --- |
| repeat delay | `InitialKeyRepeat = 15` (x15 ms) | `repeat_delay: 225` (ms) | `delay 225` (ms) |
| repeat speed | `KeyRepeat = 2` (x15 ms) | `repeat_rate: 33` (**Hz**) | `repeat-interval 30` (ms) |
| screen off | `pmset displaysleep 30` (min) | `screen_off_time Some(1800000)` (**ms**) | `idle-delay 1800` (**s**) |
| suspend on AC | *never* | `suspend_on_ac_time None` | `sleep-inactive-ac-type 'nothing'` |
| suspend on battery | `pmset -b sleep 60` (min) | `suspend_on_battery_time Some(3600000)` | `sleep-inactive-battery-timeout 3600` |

macOS counts 15 ms ticks, COSMIC wants a *rate* in Hz, GNOME wants an
*interval* in ms — same intent, three encodings.

"Never suspend on AC" is spelled differently again: COSMIC uses `None` rather
than a number, and GNOME wants `sleep-inactive-ac-type 'nothing'` (the script
also zeroes the timeout, since either alone is enough but both is unambiguous).
Set `SUSPEND_AC_MIN` in the script to a non-zero number to re-enable it.

Note macOS is still on `pmset -c sleep 120`; the Linux boxes are the ones set
to never.

COSMIC config lives at `~/.config/cosmic/<component>/v1/<key>`, one RON value
per file. The script rewrites only `repeat_delay`/`repeat_rate` in `xkb_config`
so your keyboard layout is left alone. **Log out and back in** for COSMIC to
pick the changes up.

## Omarchy-derived desktop extras (GNOME)

A few things lifted from [Omarchy](https://omarchy.org) 4. Omarchy itself is
Hyprland + a Quickshell desktop and none of that ports, but the tools it wires
together mostly do. These are **GNOME-only by choice** — see the caveat below.

| What | Omarchy | Here | Hotkey |
| --- | --- | --- | --- |
| stay awake | `omarchy toggle idle` | `gnome-shell-extension-caffeine` | `Super+Ctrl+I` |
| OCR a region | slurp + grim + tesseract | `scripts/capture-text.sh` | `Super+Ctrl+T` |
| dictation | Voxtype | Voxtype (same project) | one key — [see DESKTOP.md](DESKTOP.md#hotkeys) |
| screenshot | grim + tensaku | GNOME built-in | `PrtScr` |
| screen record | gpu-screen-recorder | GNOME built-in | `Ctrl+Shift+Alt+R` |

Non-extension packages come from `mise.linux.toml`; the keybinding settings are
applied by `mise run linux-desktop` along with everything above.

**GNOME extensions are not in `mise.linux.toml`.** Only some of them are dnf
packages — Tiling Shell comes from extensions.gnome.org and Search Light is
built from source — and a `dnf:` entry installs an extension without enabling
it, which leaves the desktop subtly wrong with nothing reporting an error.
`scripts/gnome-bootstrap.sh` owns the whole set instead, install and enable
together, from one list at the top of the file:

```sh
mise run gnome-bootstrap
```

The bootstrap task depends on it, so `mise bootstrap` picks it up too. It
splits into two phases because only one of them is portable: installing works
anywhere, including over SSH, but **enabling needs a live GNOME session** —
`gnome-extensions enable` from outside one writes the UUID into
`enabled-extensions` and gnome-shell prunes it again at startup. Run over SSH
it installs everything and tells you to re-run inside GNOME, rather than
claiming success for something that silently reverts.

### Why the capture script exists

Omarchy's text extraction is `slurp | grim | tesseract | wl-copy`. Neither
slurp nor grim works under GNOME: slurp needs `wlr-layer-shell` and grim needs
a screencopy protocol, and Mutter implements neither, by design. Only the
capture step is replaced; the OCR half is Omarchy's, verbatim.

**Don't reach for `org.gnome.Shell.Screenshot`.** It introspects fine and looks
like the obvious answer — `SelectArea` and `ScreenshotArea` are right there in
`/usr/share/dbus-1/interfaces/org.gnome.Shell.Screenshot.xml` — but every
method answers untrusted callers with

```
GDBus.Error:org.freedesktop.DBus.Error.AccessDenied: ScreenshotArea is not allowed
```

That lockdown is deliberate as of GNOME 45. `org.freedesktop.portal.Screenshot`
with `interactive=true` is the supported route, so the script drives the
portal's async Request/Response pattern from a short embedded Python snippet
(system `/usr/bin/python3` — mise's python has no gobject bindings).

The portal answers with `~/Pictures/Screenshot.png`, a fixed path it overwrites
per request rather than a curated file, so the script deletes it after copying.
GNOME's own screenshot UI is unaffected: that writes timestamped files into
`~/Pictures/Screenshots/`.

The script keeps a grim/slurp branch for COSMIC, which *does* implement
layer-shell and `ext-image-copy-capture` (Fedora's grim 1.5.0 speaks the
latter). That branch is dormant until you `sudo dnf install grim slurp`.

### Gotcha: dconf is per-session

COSMIC sets `DCONF_PROFILE=cosmic`, and dconf keeps a **separate database per
profile**. gsettings writes from a COSMIC session go to
`~/.config/dconf/cosmic`; GNOME only ever reads `~/.config/dconf/user`. So
running `mise run linux-desktop` from COSMIC reports every GNOME setting as
applied, and none of them exist once you log into GNOME.

`linux-desktop.sh` now refuses the GNOME block when `DCONF_PROFILE` is set and
tells you to re-run from inside GNOME. The COSMIC block is unaffected — it
writes plain files under `~/.config/cosmic`, not dconf.

Enabling a shell extension has the same shape of problem for a different
reason: `gnome-extensions enable` from outside a GNOME session writes the UUID
into `enabled-extensions`, but gnome-shell prunes it at startup. Extensions
have to be enabled from within a running GNOME session.

### Dictation (Voxtype)

Not in `mise.linux.toml` — it ships as a signed RPM from GitHub rather than any
Fedora repo, so it stays a manual step:

```sh
curl -LO https://github.com/peteonrails/voxtype/releases/latest/download/voxtype-<ver>-1.x86_64.rpm
curl -LO https://github.com/peteonrails/voxtype/releases/latest/download/voxtype-<ver>-1.x86_64.rpm.asc
gpg --keyserver hkps://keys.openpgp.org --recv-keys 9CCF7915B750CAE8B095ED1AA3FC9F33FD209279
gpg --verify voxtype-<ver>-1.x86_64.rpm.asc voxtype-<ver>-1.x86_64.rpm
sudo dnf install ./voxtype-<ver>-1.x86_64.rpm
sudo usermod -aG input "$USER"        # evdev hotkey; needs a re-login
voxtype setup --download --model base.en
voxtype setup systemd
```

Models run locally. `base.en` (150 MB) is Omarchy's default and the safe choice
on a CPU-only box; `small.en` (487 MB) is the right pick anywhere whisper can
run on a GPU, where it costs no more latency than `base.en` does on a CPU.
Which one suits a given machine is a latency question, so **measure rather than
assume** — `DESKTOP.md` has the numbers for this one and the method. Config is
`~/.config/voxtype/config.toml`.

The hotkey is per-keyboard, and picking one has two independent traps: the key
needs a *keysym* GNOME does not already claim (not the same as a key that looks
unused), and it needs to actually report a **hold** — some laptop function keys
are firmware one-shots that can only drive `mode = "toggle"`. DESKTOP.md has
[the selection rule](DESKTOP.md#picking-a-key-check-the-keysym-not-the-name)
and [the hold
test](DESKTOP.md#the-third-keysym-adjacent-trap-a-key-that-cant-be-held).

Three GNOME-specific wrinkles, all already handled on this box:

- **Text injection.** Voxtype prefers `wtype`, which needs
  `zwp_virtual_keyboard_v1` — again not in Mutter. It falls through to
  `ydotool`, so `ydotool.service` must be enabled. Its socket is root-owned
  `0600` by default, so `/etc/systemd/system/ydotool.service.d/override.conf`
  moves it to `/run/ydotoold/socket` owned by the login user, and a
  `~/.config/systemd/user/voxtype.service.d/` drop-in points `YDOTOOL_SOCKET`
  at it. Without that pair, dictation silently degrades to clipboard-only.
- **The `input` group** is what lets the daemon see a hotkey via evdev. Until
  you log out and back in, the log reads
  `No keyboard device found in /dev/input/`. Not needed on the ThinkPad, whose
  key GNOME binds instead — voxtype's evdev listener cannot see that device at
  all, which DESKTOP.md covers.
- **GPU selection.** `voxtype setup gpu --status` reports no usable GPU on an
  Intel iGPU box and quietly stays on CPU. It is wrong — `/usr/bin/voxtype` is a
  dispatcher script whose Vulkan branch is gated on `VOXTYPE_GPU=1`, so a
  systemd user drop-in switches backends with no root and roughly triples
  throughput. Details and measurements in DESKTOP.md.

## macOS defaults

`[bootstrap.macos.defaults]` holds 57 keys. The following were deliberately
left out because they do nothing on current macOS — **don't add them back**:

| Keys | Why they're dead |
| --- | --- |
| `com.apple.Safari` (24 keys) | Safari's container is TCC-protected; every key reads back `unset` after being written |
| `com.apple.appstore` | App Store stopped being a WebKit app in Mojave |
| `com.apple.screensaver` `askForPassword*` | superseded by the Ventura+ lock-screen settings |
| `com.apple.commerce` `AutoUpdate*` | overlaps `com.apple.SoftwareUpdate`, which is set |
| `AppleFontSmoothing` | subpixel antialiasing was removed in Mojave; no-op on Retina |
| `NSWindowResizeTime` | legacy Cocoa knob, ignored by modern AppKit |
| `com.apple.terminal` / `.Terminal` | Terminal.app isn't used (Ghostty is). Note the two spellings are the same file only because APFS is case-insensitive — that would break on a case-sensitive volume |
| `com.google.Chrome.canary` | not installed |

`LSQuarantine = false` is set **deliberately**: it suppresses the "downloaded
from the internet, are you sure?" prompt. That's a security tradeoff, not an
oversight — remove it if you'd rather keep the prompt.

## Per-machine values

`home/gitconfig` is a plain symlink with the email baked in. For per-machine
values, mise can render templates instead:

```toml
"~/.gitconfig" = { source = "home/gitconfig.tmpl", mode = "template" }
```

Templates are Tera and get `env`, `vars` and `exec()`.
