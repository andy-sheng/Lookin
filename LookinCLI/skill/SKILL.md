---
name: lookin-cli
description: Inspect and manipulate the live UI of a running iOS app from the command line — read the view hierarchy, frames, and properties; modify attributes (alpha, color, text, frame) in place; call methods; print objects; take screenshots; export .lookin snapshots. Use whenever you need to see what's actually on an iOS screen (simulator or USB device), debug layout (overlaps, wrong frames, off-screen views, hidden elements), check a UILabel's text or a view's properties, verify a UI change worked, find which ViewController owns a view, or live-tweak properties without rebuilding. Requires the iOS app to link LookinServer (https://github.com/QMUI/LookinServer) and be in the foreground. Triggers: "what's on the screen", "inspect the UI / view hierarchy", "why is this view positioned wrong", "check the layout", "is this label showing the right text", "what color/font is this", "change the alpha/background live", "which VC owns this view".
---

# lookin-cli

`lookin-cli` talks to the LookinServer framework embedded in a running iOS app over PeerTalk — the same protocol the Lookin macOS GUI uses — so you can read and modify the live UI from a terminal. It is the agent-facing counterpart of the Lookin app.

## Prerequisites (check these first if a command finds no app)

1. The target iOS app **links LookinServer** (CocoaPods / SPM). Apps that don't are invisible to the CLI.
2. The app is **running and in the foreground** (background apps refuse requests). Simulator or USB-connected device.
3. The `lookin-cli` binary is installed (see Setup). Connection: simulators on loopback ports 47164–47169, USB devices on 47175–47179.

## Setup — the `lookin-cli` binary

The skill installer (`npx @andy-sheng/lookin-cli-skill`) puts `lookin-cli` on your PATH. Verify:

```bash
command -v lookin-cli || echo "not installed"
```

If it's missing, re-run the installer, or build it from the Lookin repo (plain `clang`, no CocoaPods/Xcode; needs the `LookinServer` repo checked out next to `Lookin`, or `LOOKIN_SERVER_ROOT` set) and add `bin/` to your PATH:

```bash
<lookin-repo>/Lookin/LookinCLI/build.sh    # → Lookin/LookinCLI/bin/lookin-cli
```

## The one rule that matters: oids are ephemeral

Every command that targets an element takes an **oid** (e.g. `#123` in dump output). **oids change every time the app restarts** and reflect a single hierarchy snapshot. So the workflow is always:

1. `dump` to get a fresh hierarchy with current oids
2. operate on those oids immediately (`attrs` / `set` / `object` / `invoke` / `image`)

If a command says "No element with oid N", re-run `dump` — the app likely relaunched.

## Core workflow

```bash
lookin-cli list                    # 1. confirm an app is connected (and pick --app if several)
lookin-cli dump --visible-only     # 2. see the structure; note the #oid of the element you care about
lookin-cli attrs 123               # 3. inspect one element's full properties
lookin-cli set 123 backgroundColor red   # 4. tweak it live
```

`dump` text-tree line format: `Class #oid (x, y, w, h in window coords) [flags]`.
Flags: `key-window`, `hidden`, `alpha=0.5`, `vc=SomeViewController` (owning VC), `via=Host.ivarName` (the ivar that points to this view — great for finding a specific view), `gesture=UITap...#oid`.
With `--attrs`, key visual properties appear inline: `bg=#FF0000`, `text="..."`, `font=Helvetica:17`, `textColor=#000000`, `placeholder=`, `image=`, `corner=`, `border=`. Plain `dump` is structure-only (faster); add `--attrs` whenever you care about colors, text, or fonts. Full property list per element: `attrs <oid>`.

## Commands

| Goal | Command |
|---|---|
| List connectable apps | `lookin-cli list [--json]` |
| Dump hierarchy (compact tree — token-efficient default) | `lookin-cli dump [--visible-only] [--depth N] [--json]` |
| Dump with text/font/color attributes inline | `lookin-cli dump --attrs` |
| All properties of one element | `lookin-cli attrs <oid> [--json]` |
| **Modify a property** | `lookin-cli set <oid> <attr> <value>` |
| Print an object (class chain, owning ivar, `description`) | `lookin-cli object <oid> [--json]` |
| Call a no-arg method / read via getter | `lookin-cli invoke <oid> <selector>` |
| List a class's methods (autocomplete source) | `lookin-cli selectors <className\|oid> [--with-args]` |
| Save a UIImageView's image | `lookin-cli image <oid> -o img.png` |
| Toggle a gesture recognizer | `lookin-cli gesture <recognizerOid> on\|off` |
| Save a full-res screenshot while dumping | `lookin-cli dump --screenshot screen.png` |
| Export a .lookin snapshot (opens in Lookin GUI) | `lookin-cli export [-o snap.lookin]` |
| Read an exported .lookin file | `lookin-cli read file.lookin [--json]` |

When multiple apps are connected, every command takes `--app <substring>` (matches bundle id / app name / transport). `--no-usb` skips the USB wait for a faster simulator-only scan.

### `set` — value syntax

`<attr>` matches the names shown by `attrs` (case-insensitive; for `Opacity / Alpha` either word works). Common attrs: `alpha`, `hidden`, `text`, `frame`, `bounds`, `backgroundColor`, `textColor`, `fontSize`, `cornerRadius`, `numberOfLines`, `contentMode`, `tag`, `userInteractionEnabled`.

```bash
lookin-cli set 123 alpha 0.5
lookin-cli set 123 hidden true
lookin-cli set 123 text "new title"
lookin-cli set 123 backgroundColor "#FF0000"     # or  r,g,b,a (0~1)  |  red  |  nil
lookin-cli set 123 frame "20,100,200,40"         # rect: x,y,w,h   insets: top,left,bottom,right
lookin-cli set 123 textAlignment center          # enums: case name or raw value
lookin-cli set 123 setTag: 9 --type long         # raw setter escape hatch (any single-arg setter)
```

`set` echoes the server-confirmed new value on success. It changes the **live** app — useful for probing layout fixes before editing code, but remember it's mutating a running process.

## Recipes

- **"Why is X in the wrong place / off-screen?"** → `dump --visible-only`, read the window-coordinate frames; a view with a frame outside the screen bounds or with `hidden`/`alpha=0` is your culprit. Use `via=` to find the specific view by its ivar name.
- **"Is the label showing the right text?"** → `dump --attrs` (shows `text="..."` inline) or `attrs <oid>` for one element.
- **"What ViewController is on screen?"** → `dump --visible-only` and read the `vc=` flag on the root view.
- **"Confirm my layout fix"** → `set` the property live and `dump --screenshot out.png`, then view the PNG to confirm visually.
- **"Capture the whole UI for the record"** → `export -o snapshot.lookin` (re-openable in the Lookin GUI with screenshots + all attributes).

## Output conventions (for scripting / piping)

- stdout carries only the data; progress and warnings go to stderr — safe to pipe.
- JSON output (`--json`) has sorted keys for stable diffs. In JSON, `frame` is parent-relative and `frameInWindow` is window-relative, both `[x,y,w,h]`.
- Exit codes: `0` ok, `1` error, `2` usage error, `3` no app found / ambiguous `--app`.
- System controls carry dozens of internal gesture recognizers; the text tree shows the first 2 plus a count — use `--json` for the full list.

`lookin-cli help` prints the full, authoritative option list.
