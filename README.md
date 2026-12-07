# Ignition 🔥

**Ignite a reproducible Mac.** A native macOS app that turns any Mac into *your* Mac – the same settings, apps, Dock and dotfiles every time – and keeps it that way.

You configure everything with a GUI that looks like System Settings (Liquid Glass, macOS 26+), save it
to a private GitHub repo, and on any other Mac you connect the repo, press **Apply** and you are done.

## What it manages

| Area | What you get |
| --- | --- |
| **Settings** | Per-category panes (Desktop & Dock, Finder, Keyboard, Trackpad, Date & Time, …) – only the options Ignition really sets. Every row can be reset to the macOS default of the running OS version. **Displays › More Space on every display** sets the largest scaled resolution on every screen, including ones you plug in later (a login agent keeps it there); off returns to the default resolution. |
| **Dock layout** | Visual editor: apps, spacers, folders, drag to reorder, import the current Dock, apply with `dockutil`. |
| **Login apps** | The list of apps that start after login. |
| **Finder sidebar** | Favorites list. |
| **Folders** | The directory structure you want (`~/workspace/work`, …). |
| **Dotfiles** | Files are moved into the repo and symlinked back (or copied, for apps that ignore symlinks). Suggestions for files found on the Mac, backups of anything replaced. |
| **Software** | One place for Homebrew, the Mac App Store and VS Code extensions: search and install, an Installed list with one-click updates and filters by profile, and an Extensions page. What a profile wants that this Mac still lacks shows up in Apply. |
| **From GitHub** | Tools and apps neither Homebrew nor the App Store has, from public GitHub repositories: add `owner/repo` or the link of one file, and Apply installs them on every Mac. |
| **GitHub sync** | Fine-grained token + `owner/repo`; optional config folder and branch. Green / orange / red status, one smart button (save, pull or sync), diff viewer and a conflict resolver. Commits are tagged with the device (`[Mac mini] Update base (settings)`). |

## Software from GitHub

On **Software › From GitHub** type `owner/repo` (for example `marosige/adbutil`) or paste the link of one file.
Ignition takes the newest release if it has a zip, tar or program for your Mac, else the script named like the
repository. Disk images and installer packages are not supported.

* Commands go to `~/bin`, with a link in Homebrew's `bin` so every shell finds them. Apps go to `~/Applications`
  and are marked as downloaded, so macOS checks them before they first open.
* Apply installs what is missing. The update button on the page gets the newest version; uninstall moves it to the Trash.
  A file that gets replaced is kept in `~/.ignition-backup`.
* Ignition only downloads and places files, it never runs a repository's install script. What you install can still
  run anything once you start it, so add only repositories you trust.
* Dependencies are not installed for you: add them with Homebrew (adbutil needs `android-platform-tools`, and `gum`
  is recommended).

## Profiles: base + personal / work

The configuration is layered. Pick the active profiles per Mac in the toolbar menu:

```
base ──► personal      (private MacBook)
base ──► work          (work MacBook)
```

Anything saved into **Base** reaches every Mac on the next pull. The toolbar shows which profile receives
your changes (“Saving to Work”).

## Config repo layout

Everything lives in an `ignition/` folder at the root of your private repo:

```
ignition/
  profiles/
    base/
      profile.json        settings, folders, packages, login apps, sidebar, dock
      dotfiles/           mirrors $HOME (.zshrc, .config/fish/…)
    personal/…
    work/…
```

Ignition starts empty: on the first launch choose **Start from scratch**, load a ZIP backup, or connect
your GitHub repository, and set everything up yourself.

`profile.json` carries a `schema` number. A file written by a newer Ignition is refused with a clear
message instead of being half-read and overwritten; a file that cannot be read is left untouched.

## Beta

Ignition is in beta. It runs on macOS 26 or later, is not notarized, and keeps all data in *your*
private GitHub repo, with full history. Things worth trying and
reporting: connecting a fresh repo, Apply on a second Mac, conflicts between two Macs, and
anything that looks different from System Settings.

## Install

On a fresh Mac:

```sh
bash -c "$(curl -fsSL https://ignition.marosi.me/install.sh)"
```

Then: **GitHub Sync** → repository + token + device name → **Connect** → pick profiles → **Apply to this Mac**.

On its first start Ignition installs what it needs itself: Apple's developer tools (click Install when macOS asks)
and then Homebrew (it asks for your Mac password once). The Overview shows while they install.

### Build from source

Requires macOS 26, Xcode 26 (Swift 6.2).

```sh
./scripts/build-app.sh && open build/Ignition.app
swift test
```

Tagging `v*` builds and publishes `Ignition.zip` through GitHub Actions.

## How “Reset to default” works

Reset deletes the key from the preference domain, so macOS falls back to its own default for the
installed OS version. Rows without a saved value always show what is currently active on the Mac.

## Notes

* Settings that need administrator rights are written through one password prompt.
* Don’t put secrets into tracked dotfiles.
