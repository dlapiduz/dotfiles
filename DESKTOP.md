# Desktop toolkit (Fedora + GNOME)

What's installed on this box beyond stock Fedora, what each thing does, and how
to fix it when it misbehaves. Most of it is ported from
[Omarchy](https://omarchy.org) 4 — see [README](README.md#omarchy-derived-desktop-extras-gnome)
for the repo-side details.

Everything here is **GNOME-only by choice**. COSMIC is still installed and
selectable at the GDM login screen, but these tools are not wired up for it.

---

## Hotkeys

| Key | Does | Provided by |
| --- | --- | --- |
| **scissor** (`Super+Shift+4`) | screenshot UI — region, window, or screen; also screen recording | GNOME built-in |
| **cat** (`F19`) — *hold* | dictate: speak, release, text appears at the cursor | voxtype |
| `Super+Ctrl+T` | OCR a region → text on clipboard | `scripts/capture-text.sh` |
| `Super+Ctrl+I` | stay awake (blocks screen blank + auto-suspend) | caffeine |
| `Super+Ctrl+V` | clipboard history | GPaste |
| `Super+Space` | launcher — floating search box | Search Light |
| `Super+←/→/↑/↓` | snap window into the active layout | Tiling Shell |
| `Super+Ctrl+Space` | cycle layout (halves / thirds / quarters) | Tiling Shell |
| `Super` | same search, fullscreen overview | GNOME built-in |
| `Ctrl+Shift+Alt+R` | start/stop screen recording directly | GNOME built-in |

The NuPhy75 has no `PrtScr` or `ScrollLock`, which is why nothing lives there.
The scissor key emits `Super+Shift+4` (the macOS region-screenshot chord) — that
is firmware, not something configured here. The cat key must be **remapped to
F19** in the keyboard's own software for dictation to work.

`Print`, `Shift+Print` and `Alt+Print` still work if you ever plug in a keyboard
that has those keys.

### Why F19 and not F13

F13 is a trap. It looks free — nothing in dconf mentions it — but it fires
GNOME Settings, because the binding is written in terms of a *keysym*, not the
key:

```
cat key → KEY_F13 (183) → xkb <FK13> → XF86Tools → media-keys
          control-center-static ['XF86Tools'] → GNOME Settings opens
```

Grepping dconf for `F13` finds nothing, since the F13 → XF86Tools translation
happens in xkb (`/usr/share/X11/xkb/symbols/inet`), a layer below dconf.
**When checking whether a function key is free, check its keysym, not its
name.** The whole F13–F24 range in the `evdev` model:

| Key | keysym | safe? |
| --- | --- | --- |
| F13 | `XF86Tools` | **no** — opens GNOME Settings |
| F14–F18 | `XF86Launch5`–`9` | yes, nothing binds these |
| **F19** | `F19` | **yes — inert keysym, the pick** |
| F20 | `XF86AudioMicMute` | **no** — mutes the mic |
| F21–F22 | `XF86TouchpadToggle` / `On` | **no** — touchpad |

None of this affects voxtype's ability to *see* the key — it reads evdev
directly, below xkb, so it catches any keycode. The problem is only that GNOME
sees it too and acts first.

### The same trap, spelling edition: `dollar`, not `4`

The scissor key binding hits the keysym rule from the other direction. The key
emits `LEFTMETA + LEFTSHIFT + KEY_4`, so `<Super><Shift>4` looks obviously
right. It is not — holding Shift over `KEY_4` on a US layout produces the
keysym **`dollar`**, and Mutter matches accelerators by keysym.

`<Super><Shift>4` parses without error, stores fine, reads back correctly from
`gsettings`, and **silently never fires**. There is no warning anywhere. The
working spelling is:

```
['Print', '<Super>dollar', '<Super><Shift>dollar']
```

Both dollar forms are listed because GTK's parser is inconsistent about a shift
modifier on an already-shifted keysym.

**The general rule for both traps: GNOME binds keysyms, not physical keys.**
When a binding won't fire, work out what keysym actually arrives rather than
re-spelling the chord. `xev` (X11) or the raw-evdev approach used to debug
these — reading `/dev/input/event*` while in the `input` group — will tell you
the keycode; `/usr/share/X11/xkb/symbols/` maps it to the keysym.

---

## Dictation — voxtype

Local speech-to-text. No cloud, no account, no telemetry; the model runs on
this machine.

**Use it:** hold the cat key (F19), speak, release. Text is typed at the cursor.

- Model: `base.en` (141 MB Whisper), loads in ~0.08s
- Config: `~/.config/voxtype/config.toml`
- Service: `systemctl --user status voxtype`
- Logs: `journalctl --user -u voxtype -f`

**Change the hotkey:** edit `key = "F19"` under `[hotkey]`, then
`systemctl --user restart voxtype`. Check the log says
`Listening for KEY_<yours>`.

**Switch to hold-free toggling:** set `mode = "toggle"` under `[hotkey]` —
press once to start, again to stop.

**Better accuracy:** `voxtype setup --download --model small.en` then set
`model = "small.en"`. This CPU (i7-8559U, AVX2, no AVX-512, Intel iGPU) does
everything on CPU, so bigger models cost real latency. `base.en` is the
sensible default.

### If dictation types nothing

Text is injected by `ydotool`. voxtype's *default* first choice is `wtype`,
which cannot work on GNOME:

```
$ wtype "test"
Compositor does not support the virtual keyboard protocol
```

Mutter doesn't implement `zwp_virtual_keyboard_v1`. voxtype does fall through
correctly, but the doomed attempt cost ~195 ms and logged a WARN on every
dictation, so the config pins the chain instead:

```toml
driver_order = ["ydotool", "clipboard"]
```

Restore the commented-out default line above it if this box ever runs COSMIC,
where wtype works and is the better driver.

ydotool needs two things, both already set up here:

- `/etc/systemd/system/ydotool.service.d/override.conf` — moves ydotool's
  control socket to `/run/ydotoold/socket` and gives it to your user. By
  default it's root-owned `0600` and unusable from the session.
- `~/.config/systemd/user/voxtype.service.d/ydotool-socket.conf` — points
  `YDOTOOL_SOCKET` at that path.

Without both, dictation silently degrades to clipboard-only. Check with
`systemctl is-active ydotool` and `ls -l /run/ydotoold/socket`.

Note `voxtype setup check` reports *"ydotool: daemon not running"* even when it
is — it looks at the default `/tmp/.ydotool_socket`, not our path. It also
claims *"Text will be typed via wtype"*, which is its prediction, not what
actually happens at runtime.

### If the hotkey does nothing

The log line `No keyboard device found in /dev/input/` means you're not in the
`input` group. `sudo usermod -aG input $USER`, then **log out and back in** —
group changes don't apply to a running session.

---

## OCR — `scripts/capture-text.sh`

Select a region of the screen, get its text on the clipboard. Good for grabbing
text out of screenshots, error dialogs, and video.

**Use it:** `Super+Ctrl+T`, drag a region, then paste.

Other languages: `sudo dnf install tesseract-langpack-<lang>`, then
`OCR_LANGS=eng+spa` in the environment.

Accuracy is much better on a tight region than a full screen — the script uses
tesseract's `--psm 6`, which assumes the selection is one uniform block of text.

### How it works, and one trap

It's Omarchy's `slurp | grim | tesseract | wl-copy` with only the capture step
replaced. slurp needs `wlr-layer-shell` and grim needs a screencopy protocol;
Mutter implements neither.

**Do not reach for `org.gnome.Shell.Screenshot`.** It introspects perfectly,
`SelectArea` and `ScreenshotArea` are right there in the interface XML, and
every method refuses:

```
GDBus.Error:org.freedesktop.DBus.Error.AccessDenied: ScreenshotArea is not allowed
```

Deliberate since GNOME 45. The script uses `org.freedesktop.portal.Screenshot`
instead, driving the portal's async Request/Response pattern from an embedded
Python snippet. It uses `/usr/bin/python3` explicitly — mise's python has no
gobject bindings.

The portal hands back `~/Pictures/Screenshot.png`, a fixed path it overwrites
each request; the script deletes it after copying so grabs don't pile up.
GNOME's own screenshot UI is unaffected — that writes timestamped files into
`~/Pictures/Screenshots/`.

---

## Stay awake — caffeine

Blocks the screensaver, screen blank, and auto-suspend. For presentations, long
builds, and watching things.

**Use it:** `Super+Ctrl+I`, or click the coffee cup in the top bar.

- Cup is always visible (`show-indicator='always'`) so you can click it *on*;
  GNOME has no hover-to-reveal like Omarchy's bar does
- State survives reboot (`restore-state=true`)
- Auto-enables for fullscreen apps (`enable-fullscreen=true`)

Omarchy's own version is just a flag file its Quickshell reads, so there was
nothing to port — this is the Fedora-packaged GNOME extension instead.

---

## Wallpapers

Images live in `~/Pictures/Wallpapers`. Drop new ones in and they're picked up
on the next cycle — nothing to regenerate.

```sh
mise run wallpaper                        # change it now
mise run wallpaper -- --install           # cycle every 30 min (already done)
mise run wallpaper -- --install --interval 15m
mise run wallpaper -- --stop              # stop cycling
```

A systemd user timer drives it: `systemctl --user list-timers wallpaper-cycle.timer`.

GNOME still honours the old XML slideshow format, but that bakes the file list
into the XML and has to be regenerated whenever the folder changes, which is
why this re-reads the directory on each run instead.

**Images narrower than 2560px are skipped.** This display is 3840x2160, and a
1080p image upscaled 2x looks soft however good the source is — which reads as
a bad wallpaper rather than a resolution problem. Files are kept, just not
picked. Change the bar with `WALLPAPER_MIN_WIDTH`, or set it to `0` to use
everything:

```sh
WALLPAPER_MIN_WIDTH=0 mise run wallpaper
```

If the threshold excludes *every* image the script ignores it rather than
failing, so a too-high value can't leave you with no wallpaper.

**AVIF files will not work.** Fedora ships no avif GdkPixbuf loader, so GNOME
renders a grey screen with no error — the script filters them out rather than
letting that happen silently. ImageMagick can't read them either (no decode
delegate); convert with ffmpeg:

```sh
ffmpeg -i input.avif -q:v 2 ~/Pictures/Wallpapers/output.jpg
```

## Tray icons — AppIndicator

GNOME 45+ removed legacy tray icon support outright. Seafile, Slack, Signal
and 1Password all publish a tray indicator and simply have nowhere to put it
without `gnome-shell-extension-appindicator`.

This only bites on GNOME — COSMIC's panel has a native tray, so an app whose
icon "disappeared" after switching desktops is almost always this rather than
the app failing to start. Check both:

```sh
flatpak ps | grep -i seafile                      # is it even running?
gnome-extensions info appindicatorsupport@rgcjonas.gmail.com | grep State
```

### Seafile autostart

`~/.config/autostart/com.seafile.Client.desktop` starts it at login. Do not
replace this with the app's own setting.

Seafile *does* have an "Auto start Seafile after login" checkbox in its
Settings dialog, but it cannot work in the Flatpak build. The sandbox has no
write access to `xdg-config/autostart` and no `org.freedesktop.portal.Background`
in its session bus policy — the two ways an app can register autostart — so
the checkbox silently does nothing:

```sh
flatpak info --show-permissions com.seafile.Client
```

The same output shows `org.kde.StatusNotifierWatcher=talk`, which is what lets
the tray icon work once AppIndicator is loaded.

## Window snapping — Tiling Shell

The Rectangle equivalent. **Not** a tiling window manager — `enable-autotiling`
is `false`, so windows only move when you ask.

**Use it:** `Super+←/→/↑/↓` snaps the focused window into the active layout.
`Super+Ctrl+Space` cycles layouts, so the same arrows give halves, thirds or
quarters depending on which is active. Dragging a window to a screen edge
brings up the snap assistant. The panel indicator picks a layout directly and
opens the layout editor for custom zones.

Installed by `mise run gnome-bootstrap` from extensions.gnome.org, so it
auto-updates. Only `cycle-layouts` is set by `linux-desktop.sh` — it ships
unbound. Everything else keeps
upstream defaults.

It takes over `Super+↑`/`Super+↓` from GNOME's own maximize/unmaximize. That's
deliberate on its part: it saves the originals into its `overridden-settings`
key and restores them if you disable the extension.

Fedora packages `forge` and `pop-shell`, but both are real tiling WMs and
impose a layout on every window — not what this is for.

## Launcher — Search Light

**Use it:** `Super+Space`, type, Enter.

It floats GNOME's *own* search widget as a centred box rather than taking the
screen with the overview — the nearest thing to Omarchy's `Super+Space` menu.
Because it's the same widget, results are identical to pressing `Super` alone:
apps, files, settings panels, arithmetic, unit conversion. Nothing separate to
index or configure.

`Super+Space` normally runs `switch-input-source`. With one input source
configured that does nothing, so it's freed here — but left bound to
`XF86Keyboard`, so layout switching still has a key if you ever add a second
source.

**Installed from source, not extensions.gnome.org.** The published build stops
at GNOME 49; upstream merged GNOME 50 support in March 2026 but it hasn't
cleared review. That means **no automatic updates** — re-run
`mise run search-light` to update. Check whether the website has caught up:

```sh
curl -s "https://extensions.gnome.org/extension-info/?uuid=search-light@icedman.github.com&shell_version=50" \
  | python3 -c 'import json,sys; print(sorted(json.load(sys.stdin)["shell_version_map"]))'
```

If `50` appears, install from the website instead and get auto-updates.

Two launchers deliberately **not** used: `fuzzel` and `wofi` are both in
Fedora's repos and are the obvious choice on Hyprland, but both draw via
`wlr-layer-shell`, which Mutter doesn't implement — the same wall `slurp` hit.

## Clipboard history — GPaste

**Use it:** `Super+Ctrl+V` for the history, pick an entry, then paste normally.

- Installed and enabled by `mise run gnome-bootstrap` (dnf package
  `gnome-shell-extension-gpaste`, which pulls `gpaste-ui` and the daemon)
- 100 entries, saved across reboots
- CLI: `gpaste-client history`, `gpaste-client add <text>`
- Daemon: `systemctl --user status org.gnome.GPaste.service`

Matches Omarchy's `Super+Ctrl+V` chord. Omarchy's unified `Super+C/X/V`
copy-paste is a Hyprland remap and is **not** ported — copy and paste are still
`Ctrl+C`/`Ctrl+V`, and `Ctrl+Shift+C`/`V` in the terminal.

---

## Screenshots & recording — GNOME built-in

The scissor key (`Super+Shift+4`) opens GNOME's screenshot UI, which handles
region, window, and full screen, and has a toggle for **screen recording** in
the same overlay. `Ctrl+Shift+Alt+R` starts/stops recording directly.

Files land in `~/Pictures/Screenshots/` and `~/Videos/Screencasts/`.

`swappy` is installed for annotating a saved screenshot (`swappy -f <file>`) —
Fedora's stand-in for Omarchy's Tensaku. `zbar` is there for QR decoding
(`zbarimg <file>`).

Omarchy's `gpu-screen-recorder` is not packaged for Fedora and was skipped;
GNOME's recorder covers it.

---

## Shell tools

Ten single-binary tools from Omarchy's default set, installed via mise so they
work identically here and on the Mac. Pinned in `home/mise-global.toml`.

| Tool | Replaces | Notes |
| --- | --- | --- |
| `eza` | `ls` | aliased to `ls`; also `lsa`, `lt`, `lta` |
| `zoxide` | `cd` | **bound to `cd`** — learns your directories; still works normally for real paths |
| `fzf` | — | `Ctrl+R` history, `Ctrl+T` files, `Alt+C` dirs; `ff` opens a fuzzy-picked file in `$EDITOR` |
| `ripgrep` | `grep -r` | `rg <pattern>` |
| `fd` | `find` | `fd <name>` |
| `bat` | `cat` | syntax highlighting; also colours man pages |
| `tldr` | `man` | `tldr tar` for examples instead of a wall of prose (package is `tealdeer`) |
| `lazygit` | — | git TUI |
| `lazydocker` | — | container TUI |
| `btop` | `top` | resource monitor |

Aliases and shell hooks are at the bottom of `home/zshrc`, after mise
activation — they must come after it, same as direnv.

---

## Two traps worth remembering

**dconf is per-session.** COSMIC sets `DCONF_PROFILE=cosmic`, and dconf keeps a
separate database per profile. gsettings writes from a COSMIC session go to
`~/.config/dconf/cosmic`; GNOME only reads `~/.config/dconf/user`. Settings
appear to apply, read back correctly, and then don't exist in GNOME.
`scripts/linux-desktop.sh` now refuses the GNOME block when `DCONF_PROFILE` is
set.

**Extensions must be enabled from inside GNOME.** `gnome-extensions enable`
from another session writes the UUID, but gnome-shell won't have it. Likewise,
a newly installed extension isn't visible until gnome-shell restarts — on
Wayland that means logging out and back in.

---

## Rebuilding on a new machine

```sh
mise run bootstrap        # packages, incl. all of the dnf ones above
mise run gnome-bootstrap  # extensions: install + enable  (INSIDE GNOME)
mise run linux-desktop    # settings + keybindings        (INSIDE GNOME)
```

Both of the last two must run **from inside a GNOME session**, for two
different reasons: `linux-desktop` because of the dconf-per-session trap, and
`gnome-bootstrap` because gnome-shell prunes UUIDs it doesn't know out of
`enabled-extensions` at startup. Run `gnome-bootstrap` over SSH and it will
install everything, then decline the enable half and say so.

Order matters: `gnome-bootstrap` installs the extensions, `linux-desktop`
configures them, and it skips any that aren't there yet.

The extension set — caffeine, appindicator, GPaste, Tiling Shell, Search Light
— lives in one list at the top of `scripts/gnome-bootstrap.sh`, regardless of
whether a given one is a dnf package, an extensions.gnome.org download, or a
source build. Add a row there and both machines converge.

Still manual afterwards: install voxtype (signed RPM from GitHub, not in any
Fedora repo) and remap the cat key to F19.
