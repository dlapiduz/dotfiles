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
| **dictate** | speak; text appears at the cursor | voxtype |
| `Super+Ctrl+T` | OCR a region → text on clipboard | `scripts/capture-text.sh` |
| `Super+Ctrl+I` | stay awake (blocks screen blank + auto-suspend) | caffeine |
| `Super+Ctrl+V` | clipboard history | GPaste |
| `Super+Space` | launcher — floating search box | Search Light |
| `Super+←/→/↑/↓` | snap window into the active layout | Tiling Shell |
| `Super+Ctrl+Space` | cycle layout (halves / thirds / quarters) | Tiling Shell |
| `Super` | same search, fullscreen overview | GNOME built-in |
| `Ctrl+Shift+Alt+R` | start/stop screen recording directly | GNOME built-in |

The dictation key differs per keyboard, because it has to be a physical key
that GNOME does not already claim. **There are two ways to bind it, and the
built-in keyboard needs the second one:**

| Keyboard | Key | Bound by | Behaviour |
| --- | --- | --- | --- |
| NuPhy75 | **cat**, remapped to F19 in the keyboard's own software | voxtype, `[hotkey] key = "F19"` | hold to talk |
| built-in laptop | **star** (`KEY_BOOKMARKS`, in the F12 position) | GNOME, `XF86Favorites` → `voxtype record toggle` | press to start, press to stop |

voxtype's own evdev listener **cannot see the star key** — it only opens devices
that look like full keyboards, and that key is delivered by a sparse ACPI device
it skips. So on the built-in keyboard `[hotkey] enabled = false`, and GNOME
drives it through a custom keybinding instead (set by `linux-desktop.sh`, the
same mechanism as the OCR shortcut). See [the device
trap](#the-trap-that-actually-bit-voxtype-cannot-see-every-keyboard).

Check which path is live:

```sh
journalctl --user -u voxtype | grep -E "Listening for|hotkey disabled"
gsettings get org.gnome.settings-daemon.plugins.media-keys custom-keybindings
```

The NuPhy75 has no `PrtScr` or `ScrollLock`, which is why nothing lives there.
The scissor key emits `Super+Shift+4` (the macOS region-screenshot chord) — that
is firmware, not something configured here.

`Print`, `Shift+Print` and `Alt+Print` work on any keyboard that has those keys,
including the built-in one — the binding keeps `Print` alongside the scissor
chord for exactly that reason.

### Picking a key: check the keysym, not the name

Both keys above were chosen the same way, and the rule generalises: **GNOME
binds keysyms, not physical keys.** A key is only safe if its *keysym* is
claimed by nothing.

F13 is the cautionary case. It looks free — nothing in dconf mentions it — but
it fires GNOME Settings, because the binding is written in terms of a keysym:

```
cat key → KEY_F13 (183) → xkb <FK13> → XF86Tools → media-keys
          control-center-static ['XF86Tools'] → GNOME Settings opens
```

Grepping dconf for `F13` finds nothing, since the F13 → XF86Tools translation
happens in xkb (`/usr/share/X11/xkb/symbols/inet`), a layer below dconf.

**Checking dconf is not enough** — dconf only holds settings changed from their
defaults. The complete check is all three of these:

```sh
sym=XF86Favorites          # the keysym, from /usr/share/X11/xkb/symbols/
dconf dump / | grep -i "$sym"
grep -rl "$sym" /usr/share/glib-2.0/schemas/          # schema defaults
grep -rl "$sym" /usr/share/gnome-control-center/keybindings/   # static binds
```

Three empty results means the key is genuinely free. That is how the star key
was cleared: `KEY_BOOKMARKS` (156) → `XF86Favorites`, zero hits in all three.

The F13–F24 range in the `evdev` model, for the NuPhy:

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

**Use it:** on the built-in keyboard, **press the star key, speak, press it
again** — toggle mode, because that key cannot hold (see below). On the NuPhy it
is hold-to-talk instead. Either way the text is typed at the cursor when you
stop.

- Model: `small.en` (487 MB Whisper), on the **Vulkan** backend
- Config: `~/.config/voxtype/config.toml`
- Service: `systemctl --user status voxtype`
- Logs: `journalctl --user -u voxtype -f`

**Change the hotkey**, on the built-in keyboard, in GNOME — not in voxtype's
config, which is not driving it here:

```sh
gsettings set org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:\
/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/dictate/ \
  binding '<your-keysym-or-chord>'
```

On a keyboard where voxtype's own listener *does* see the key, edit `key =`
under `[hotkey]` (and set `enabled = true`), then restart and check the log says
`Listening for KEY_<yours>`. voxtype only has symbolic names for some keys —
anything else is a raw evdev keycode, `EVTEST_<code>`. It tells you so if you
guess wrong:

```
Error: Hotkey error: Unknown key name: 'BOOKMARKS'.
Try: SCROLLLOCK, PAUSE, MEDIA, F13-F24, or a prefixed keycode (e.g. EVTEST_226)
```

### The third keysym-adjacent trap: a key that can't be held

Not every key reports a *hold*. The ThinkPad star key is a firmware one-shot —
it emits press and release together, in a single event batch, however long you
physically hold it:

```
1787342822.161642  type 1 (EV_KEY), code 156 (KEY_BOOKMARKS), value 1
1787342822.161649  type 1 (EV_KEY), code 156 (KEY_BOOKMARKS), value 0
```

**7 microseconds apart**, and no `value 2` autorepeat. A real finger tap is
50–100 ms, so anything in the microseconds is firmware synthesising both edges
at once — the `MSC_SCAN` events alongside it are the tell that this arrives via
the ThinkPad ACPI hotkey path rather than as an ordinary make/break key.

This is invisible until you look for it. The key binds fine, voxtype logs
`Listening for KEY_BOOKMARKS`, and `push_to_talk` then records a 7 µs clip and
transcribes nothing. **Test with a long hold, not a tap** — a tap looks
identical either way:

```sh
sudo evtest /dev/input/event9      # the star key's device; hold ~3s
```

A gap matching how long you held it means `push_to_talk` works. A microsecond
gap means the key can only drive toggle — press to start, press again to stop,
which works fine with a one-shot.

### The trap that actually bit: voxtype cannot see every keyboard

The star key was still dead after all of the above, and the reason is neither
keysyms nor hold: **voxtype was not watching the device it arrives on.**

`KEY_BOOKMARKS` can be emitted by three devices here, but the daemon opens two:

```
Opened keyboard: /dev/input/event11  ("ydotoold virtual device")
Opened keyboard: /dev/input/event3   ("AT Translated Set 2 keyboard")
Listening for KEY_BOOKMARKS ... on 2 device(s)
```

Missing is `/dev/input/event9`, **"ThinkPad Extra Buttons"** — the
`thinkpad_acpi` device, which is where the star key actually lands. voxtype's
evdev listener only opens nodes that look like full keyboards, and that one has
a sparse key set. There is no device-selection option to override it.

This is a nasty failure because *every* diagnostic looks healthy: the config
parses, the daemon logs `Listening for KEY_BOOKMARKS`, `evtest` on the right
node shows the key firing. Nothing reports an error; the key is simply never
seen. It also defeats testing with `ydotool`, which injects through
`event11` — a node voxtype *does* open — so a synthetic keypress works while
the real key does not.

To find which node a key really uses, watch them all at once rather than
guessing (needs membership of the `input` group, not root):

```sh
# for each /dev/input/event*, read 24-byte input_event structs and print
# (device, keycode, value); the node that prints on your keypress is the one
python3 -c 'import struct,select,glob,sys
fs={open(p,"rb",0):p for p in glob.glob("/dev/input/event*")}
while True:
  for f,_ in [(f,0) for f in select.select(list(fs),[],[])[0]]:
    _,_,t,c,v=struct.unpack("llHHi",f.read(24))
    if t==1: print(fs[f],c,v,flush=True)'
```

**The fix is to bind the key one layer up.** GNOME reads every input device
through libinput, so which evdev node the key came from stops mattering:

```
[hotkey] enabled = false          # voxtype's own listener off
XF86Favorites → voxtype record toggle   # GNOME custom keybinding
```

`voxtype record toggle` talks to the running daemon over its IPC/state file and
costs about **5 ms**, so there is no perceptible penalty. It also drops the
`input`-group requirement for dictation, and works regardless of engine.

### Run whisper on the iGPU, not the CPU

**This is the single biggest win available, and voxtype does not pick it for
you.** `voxtype setup gpu --status` reports `Active backend: CPU (native)` and
`voxtype info variants` says `GPU: NVIDIA=false, AMD=false` — both of which read
as "no GPU here". Neither is true: the Vulkan build is installed, Mesa exposes
the Intel iGPU, and whisper runs about 3x faster on it.

Measured on a 5.5s utterance, warm, interleaved to cancel thermal drift:

| | `base.en` | `small.en` | `large-v3-turbo` |
| --- | --- | --- | --- |
| CPU (AVX-512) | 2.0s | 7.3s | — |
| **Vulkan (Intel iGPU)** | **0.65s** | **1.8s** | 7.5s |

So `small.en` on the iGPU is *faster than `base.en` was on the CPU*, which is
why the model moved up rather than the latency moving down. `large-v3-turbo` is
4x slower again and pins 1.6 GB of shared memory, which rules it out here on
latency alone — its accuracy was never measured.

**On the accuracy half, the evidence is thin.** The comparison was one
espeak-ng clip, not real dictation: `base.en` produced "Post-Arresquale" for
PostgreSQL and "a synchronous" for asynchronous, and `small.en` got both right.
Synthetic speech is a harder and *different* problem than a real voice, so this
shows `small.en` is not worse and is plausibly better on technical vocabulary —
it does not establish how much. Given the latency table makes `small.en` free,
it wins by default rather than on proven accuracy. If dictation ever feels
slow, `base.en` on Vulkan at 0.65s is the fallback.

Reproduce the table with any 16 kHz mono WAV — take the `Transcription
completed in` line, discard the first run per model (shader-pipeline and
page-cache warmup), and interleave models, since this chassis throttles enough
to make sequential runs drift:

```sh
/usr/lib/voxtype/voxtype-vulkan -c <cfg> transcribe clip.wav 2>&1 |
  grep -o 'Transcription completed in [0-9.]*s'
```

Enabling it needs **no root**, despite what the tool says. `/usr/bin/voxtype` is
a plain `sh` dispatcher, and its GPU branch is an environment variable:

```sh
if [ "$VOXTYPE_GPU" = "1" ] && [ -x "$VOXTYPE_LIB/voxtype-vulkan" ]; then
    exec "$VOXTYPE_LIB/voxtype-vulkan" "$@"
fi
```

So it is one systemd drop-in, alongside the ydotool one:
`~/.config/systemd/user/voxtype.service.d/gpu.conf` sets
`Environment=VOXTYPE_GPU=1`. Confirm it took with

```sh
ps -o args= -p "$(systemctl --user show -p MainPID --value voxtype)"
# → /usr/lib/voxtype/voxtype-vulkan daemon
```

and the log will name the device (`ggml_vulkan: 0 = Intel(R) Iris(R) Xe ...`).
Back it out by deleting the drop-in — don't use `sudo voxtype setup gpu
--enable`, which manages a `/usr/lib/voxtype/voxtype-native` symlink that this
package does not even ship.

**Do not set `flash_attention = true`.** The config comment recommends it for
"CUDA/Vulkan", but it is a large regression on Intel integrated graphics —
1.8s → 11s for `small.en`. The device reports `matrix cores: none`, and the
flash-attention kernel has no fast path without them.

### Incremental typing: possible, not worth it here

voxtype can type text **while you are still speaking** instead of in one block
when you stop. It was evaluated and rejected on cost; the findings are recorded
because none of this is documented upstream.

It is **Parakeet-only** — not a Whisper feature. `eager_processing` is the
lookalike and is *not* it: that transcribes chunks during recording but, in its
own words, "the final transcript stitches the chunks together", so output still
arrives all at once.

Turning it on needs three things, none in the shipped
`/etc/voxtype/config.toml`, which predates the feature:

```toml
engine = "parakeet"                  # needs the ONNX binary, not Whisper
[parakeet]
model = "parakeet-unified-en-0.6b"   # the only streaming-capable model
streaming = true
streaming_chunk_secs = 0.8
streaming_left_context_secs = 1.6
streaming_right_context_secs = 0.32
```

**The geometry values are a trap.** The mel hop is 10 ms, so a value in seconds
becomes `secs × 100` mel frames, and the encoder requires that count to be
divisible by 8 — every value must be a multiple of **0.08**. The obvious `1.0`
is exactly the one that fails (100 frames ÷ 8 = 12.5), and it is a hard startup
failure, not a fallback:

```
Invalid Parakeet streaming config: left_context_secs must map to a
mel-frame count divisible by 8
```

Two more sharp edges. The parakeet models need the **ONNX binary**, so
`voxtype setup --download --model parakeet-…` fails with "requires the
'parakeet' feature" when run through the Whisper build — call
`/usr/lib/voxtype/voxtype-onnx-avx512` directly. And batch
`voxtype transcribe file.wav` returns an **empty string** with the unified
model, because it is cache-aware streaming-only; there is no way to smoke-test
it from a file.

Why it was rejected — measured, not assumed:

| | Whisper + Vulkan | Parakeet streaming |
| --- | --- | --- |
| Resident memory | **90 MB** (weights on the GPU) | **2.5 GB** |
| Model on disk | 466 MB | 2.4 GB |
| Daemon start | 0.7s | ~12s |
| GPU | Iris Xe | unused — there is no ONNX+Vulkan build |

Speed was never the problem: Parakeet ran at RTF ≈ 0.1 on CPU and would have
kept up easily. The cost is ~2.4 GB of resident memory, permanently, on a
laptop — to replace a 1.8s wait with progressive text. There is no cheaper
option: `parakeet-unified-en-0.6b` is the only streaming-capable model and has
no int8 variant (the `-int8` models are the non-streaming TDT ones), and
`on_demand_loading` only moves the 12s load onto the first keypress.

### Keep VAD on

`[vad] enabled = true`, with the Silero model from `voxtype setup vad`.

Stray presses of the hotkey are inevitable, and whisper hallucinates
confidently on a fraction of a second of room noise — an empty-room test came
back `♪ The old time ♪`, which `mode = "type"` would have typed straight into
whatever was focused. VAD discards silence-only takes before they reach whisper
(`Final speech segments after filtering: 0`) and costs about 6 ms.

Toggle mode makes this matter more, not less: nothing is being held, so a stray
press starts a recording that runs until you press again or `[audio]
max_duration_secs` (60s) cuts it off. That is why `on_recording_start = true` is
set — it is the only cue that the mic went live. If a notification is too
subtle, `[audio.feedback] enabled = true` adds a start/stop beep.

### There is no tray indicator

Unlike caffeine and GPaste, voxtype puts nothing in the top bar. Feedback while
dictating is:

- **A notification with the transcribed text** when it finishes
  (`[output.notification] on_transcription = true`). Start/stop notifications
  are off — they fire on every keypress and get noisy fast.
- **A state file** at `$XDG_RUNTIME_DIR/voxtype/state`, holding `idle`,
  `recording` or `transcribing`. Also readable as `voxtype status`. This is the
  Waybar/polybar hook, and the thing to wire up if a GNOME indicator is ever
  wanted.

voxtype does ship an on-screen display, but the frontend is
`voxtype-osd-quickshell` — Quickshell is Hyprland-side and has no GNOME
equivalent, so `[osd] enabled = false` here. Left on, it fails to spawn and
WARNs on every daemon start.

### Gotcha: `--download` rewrites your config

`voxtype setup --download --model <name>` does not just fetch the model, it
also **rewrites `model =` in `config.toml`**. Downloading a model to benchmark
it silently switches to it. Re-check afterwards with
`grep '^model' ~/.config/voxtype/config.toml`.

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

If the log says `Listening for KEY_<something> on N device(s)` and the key still
does nothing, check first that voxtype is even watching the right device —
compare its `Opened keyboard:` lines against the node the key actually uses —
see [the device
trap](#the-trap-that-actually-bit-voxtype-cannot-see-every-keyboard).
If the device is right, the key is not sending what you think. **On a ThinkPad
this is usually Fn-lock**: the top row is dual-function. With Fn-lock **off**
— the normal state here, and what the config assumes — the star key sends
`KEY_BOOKMARKS` (156) natively. Engaging Fn-lock flips the row to plain function
keys, so it sends `KEY_F12` (88) instead and dictation stops firing. Fn-lock is
firmware state: it toggles with `Fn+Esc` and is not readable from sysfs, so it
has to be tested rather than looked up.

Find out what a key actually emits, with no guessing:

```sh
sudo evtest /dev/input/event3      # the built-in keyboard; press the key
```

That prints the real `KEY_*` name and code, which is what `key =` wants — as a
symbolic name if voxtype knows one, otherwise `EVTEST_<code>`. The daemon
watches every keyboard it can open, so an external keyboard can carry a
different key without reconfiguring anything, as long as both codes are covered.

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
Fedora repo), point `[hotkey] key` at a key this machine's keyboard actually
has, and add the `VOXTYPE_GPU=1` drop-in if the box has a usable GPU.
