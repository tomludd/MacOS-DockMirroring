# Dock Everywhere (MacOS-DockMirroring)

A small macOS menu-bar app that mirrors the Dock onto every display that is not currently showing it.
The copy behaves like the real Dock: same items in the same order, notification badges, running
indicators, minimized windows, folder stacks (fan/grid/list), drag and drop, and identical
right-click menus. When the real Dock moves to another display, the copies follow automatically.

![The Dock copied onto a second display](docs/dock.png)

## Install

This repository is also a Homebrew tap:

```bash
brew tap tomludd/dock https://github.com/tomludd/MacOS-DockMirroring
brew install tomludd/dock/dock-everywhere
brew services start dock-everywhere   # start now and at every login
```

Homebrew builds the app on your Mac (Xcode or the Command Line Tools are needed), so there is no
download for Gatekeeper to block. Then allow Accessibility (see [Permissions](#permissions)); since
every build is signed on your own Mac, macOS asks again after each `brew upgrade dock-everywhere`.
To build the latest `main` instead of the latest release, install with `--HEAD` and update with
`brew upgrade --fetch-HEAD dock-everywhere`.

## How it works

- The real Dock's items are read through the Accessibility API, so order, badges, progress bars and
  minimized windows match exactly.
- Clicking an icon in a copy presses the same item in the real Dock, so the behaviour is the same
  (launch, activate, reopen, restore minimized windows, Option/Command-click).
- Right-click menus are read from the real Dock (including app-specific items such as "New Window"
  and the Options submenu) and the chosen item is performed in the real Dock.
- Size, magnification, auto-hide, position (bottom/left/right) and the other Dock settings are read
  from `com.apple.dock`, and the geometry and Liquid Glass styling were measured against the real Dock
  on macOS 26/27.

## Battery

- With only one display connected, while the displays are asleep, or while the screen is locked,
  the app does nothing at all: no windows, no timers, no polling. It wakes up again when a display
  is connected or the session becomes active.
- With several displays, app launches/quits, Space changes and full-screen apps are handled from
  system notifications. Two light checks remain (which display has the Dock every 0.5 s, the Dock's
  contents every 2 s); both run at half the rate on battery or in Low Power Mode.
- Animations only run at full frame rate while something actually moves.

## Build and run

```bash
./scripts/build.sh
open build/MacDockEverywhere.app
```

Requires Xcode / the Swift toolchain. The app lives in the menu bar and has no Dock icon of its own.
The Liquid Glass look needs macOS 26 or later; older systems get a plain blur.

## Releasing

```bash
./scripts/release.sh 1.0.1
```

Checks that the app builds, pushes `main`, tags `v1.0.1`, and creates a GitHub release listing the
commits since the previous tag. It then points the Homebrew formula in
[Formula/dock-everywhere.rb](Formula/dock-everywhere.rb) at the new tag and pushes that as a separate
commit; such formula-only commits are left out of the next release's notes.
`DRY_RUN=1 ./scripts/release.sh 1.0.1` shows what it would do without changing anything.

## Permissions

System Settings → Privacy & Security:

- **Accessibility** (needed for an exact copy): reads the real Dock and presses items in it.
  Without it, the copy is built from the Dock preferences and running apps (no badges or minimized windows).
- **Screen & System Audio Recording** (optional, off by default): enable it from the menu-bar icon
  ("Bruk skjermopptak"). It lets the glass turn dark/light with the background like the real Dock,
  and shows real thumbnails of minimized windows. Without it the glass follows the system appearance,
  or you can pick light/dark manually under "Glass".

macOS ties these permissions to the app's code signature. The build script supports three modes:

```bash
./scripts/build.sh                                   # ad hoc (default): safest, but macOS asks again after every rebuild
SIGN_IDENTITY="Apple Development: …" ./scripts/build.sh   # your own certificate: permissions survive rebuilds
KEEP_PERMISSIONS=1 ./scripts/build.sh                # ad hoc with a fixed identifier: permissions survive rebuilds,
                                                     # but any program signed with the same identifier inherits them
```

## Limitations

- Only the real Dock can reserve screen space, so on the other displays apps and macOS first size
  windows (zoom, fill, tiling, double-clicking an edge, new windows) as if there were no Dock. With
  Accessibility enabled, the app then shrinks such a window so it stops at the edge of the copy, like
  the real Dock does; the window briefly reaches the screen edge first. Moving a window does not change
  it, so a window can still be dragged under the copy, as under the real Dock. With "Automatically hide
  and show the Dock" turned on, windows are left alone. While a full-screen app is shown on a display,
  its copy is hidden and slides in from the screen edge, like the real Dock.
- Because the right-click menu is read from the real Dock, the real menu flashes briefly on the
  display that shows the Dock.
- Rearranging icons by dragging is done in the real Dock; the copies update automatically.
- While a folder stack is open, the app listens for the Escape key system-wide (only to close the
  stack); the listener is removed as soon as the stack closes.

## Debugging

- `open -n build/MacDockEverywhere.app --args --dump-state /tmp/state.txt` writes the permission status and minimized-window lookup.
- `open -n build/MacDockEverywhere.app --args --dump-ax /tmp/dock.txt` writes the Dock's accessibility tree.
- `open build/MacDockEverywhere.app --args -minimumDisplays 3` simulates the single-display idle mode.
- `open -n build/MacDockEverywhere.app --args --show-menu Safari /tmp/menu.txt` opens a copy's right-click menu, writes where it appeared and closes it.
- Errors are logged to `~/Library/Logs/DockEverywhere.log`.
