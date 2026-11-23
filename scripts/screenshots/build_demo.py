#!/usr/bin/env python3
"""Builds a made-up Mac for the landing page screenshots (see shoot.sh).

Creates, under the given folder: a fake HOME with a cloned config repo and dotfiles, the data the
stand-in tools (demo-tool) answer with, and the demo settings/dock that Ignition reads in screenshot mode.

  build_demo.py <folder> single|multi
    single  one profile (Base): used for every shot except Profiles
    multi   Base + Personal + Work: used for the Profiles shot
"""
import json, os, shutil, subprocess, sys, time
from pathlib import Path

root = Path(sys.argv[1]).resolve()
mode = sys.argv[2] if len(sys.argv) > 2 else "single"
if root.exists():
    shutil.rmtree(root)
home = root / "home"
support = home / "Library/Application Support/Ignition"
repo = support / "repo"
remote = root / "remote.git"
tools = root / "tools"
for d in (home, support, tools):
    d.mkdir(parents=True, exist_ok=True)

NOW = int(time.time())
# One profile is "simple mode" (stored as default, shown as Saved); several profiles start from a main one.
MAIN = "default" if mode == "single" else "base"

# ---------------------------------------------------------------- what the profiles ask for
F = {  # formula: (description, version)
    "git": ("Distributed revision control system", "2.52.0"),
    "gh": ("GitHub command-line tool", "2.83.0"),
    "node": ("Platform built on V8 to build network applications", "25.2.1"),
    "pnpm": ("Fast, disk space efficient package manager", "10.22.0"),
    "fzf": ("Command-line fuzzy finder written in Go", "0.66.0"),
    "ripgrep": ("Search tool like grep and The Silver Searcher", "15.1.0"),
    "bat": ("Clone of cat(1) with syntax highlighting and Git integration", "0.26.0"),
    "jq": ("Lightweight and flexible command-line JSON processor", "1.8.1"),
    "wget": ("Internet file retriever", "1.25.0"),
    "btop": ("Resource monitor. C++ version and continuation of bashtop and bpytop", "1.4.5"),
    "starship": ("Cross-shell prompt for astronauts", "1.24.0"),
    "ffmpeg": ("Play, record, convert, and stream audio and video", "8.0"),
    "dockutil": ("Command-line tool for managing macOS dock items", "3.1.3"),
    "mysides": ("Manage the Finder sidebar favorites from the command line", "1.0.1"),
    "tldr": ("Simplified and community-driven man pages", "1.6.1"),
    "mas": ("Mac App Store command-line interface", "5.1.0"),
}
C = {  # cask: (name, description, version)
    "visual-studio-code": ("Visual Studio Code", "Open-source code editor", "1.106.1"),
    "google-chrome": ("Google Chrome", "Web browser", "142.0.7444.176"),
    "figma": ("Figma", "Collaborative team software", "125.10.4"),
    "ghostty": ("Ghostty", "Terminal emulator that uses platform-native UI and GPU acceleration", "1.2.3"),
    "raycast": ("Raycast", "Control your tools with a few keystrokes", "1.103.2"),
    "rectangle": ("Rectangle", "Move and resize windows using keyboard shortcuts or snap areas", "0.91"),
    "1password": ("1Password", "Password manager that keeps all passwords secure behind one password", "8.11.16"),
    "slack": ("Slack", "Team communication and collaboration software", "4.46.99"),
    "spotify": ("Spotify", "Music streaming service", "1.2.74.477"),
    "vlc": ("VLC", "Multimedia player", "3.0.21"),
    "notion": ("Notion", "App to write, plan, collaborate, and get organised", "4.23.0"),
    "orbstack": ("OrbStack", "Replacement for Docker Desktop", "2.0.4"),
    "fork": ("Fork", "Git client", "2.50"),
    "font-jetbrains-mono": ("JetBrains Mono", "Typeface made for developers", "2.304"),
}
MAS = [(904280696, "Things 3", "3.21"), (441258766, "Magnet", "2.15.1"), (497799835, "Xcode", "26.1"),
       (1289583905, "Pixelmator Pro", "3.7"), (409183694, "Keynote", "15.0"), (937984704, "Amphetamine", "5.3.2")]
VSCODE = ["esbenp.prettier-vscode", "dbaeumer.vscode-eslint", "bradlc.vscode-tailwindcss", "eamodio.gitlens",
          "ms-python.python", "github.copilot"]
COMMENT = {k: v[0] for k, v in F.items()}
COMMENT.update({k: v[1] for k, v in C.items()})

if mode == "multi":
    layers = {
        MAIN: dict(brews=["git", "gh", "node", "pnpm", "fzf", "ripgrep", "bat", "jq", "wget", "btop", "starship", "dockutil", "mysides", "tldr", "mas"],
                     casks=["visual-studio-code", "google-chrome", "figma", "ghostty", "raycast", "rectangle", "1password", "font-jetbrains-mono"],
                     mas=[0, 1, 2], vscode=VSCODE),
        "personal": dict(brews=["ffmpeg"], casks=["spotify", "vlc"], mas=[3, 4, 5], vscode=[]),
        "work": dict(brews=[], casks=["slack", "notion", "orbstack", "fork"], mas=[], vscode=[]),
    }
else:
    layers = {MAIN: dict(brews=["git", "gh", "node", "pnpm", "fzf", "ripgrep", "bat", "jq", "wget", "btop", "starship", "ffmpeg", "dockutil", "mysides", "tldr", "mas"],
                           casks=["visual-studio-code", "google-chrome", "figma", "ghostty", "raycast", "rectangle", "1password", "slack", "spotify", "vlc", "fork", "font-jetbrains-mono"],
                           mas=[0, 1, 2, 3, 4, 5], vscode=VSCODE)}

PREFS = {
    "dock.tilesize": 44, "dock.magnification": True, "dock.largesize": 72, "dock.orientation": "bottom",
    "dock.mineffect": "scale", "dock.autohide": True, "dock.show-recents": False, "dock.scroll-to-open": True,
    "desktop.icons": False, "mc.mru-spaces": False, "mc.switch-on-activate": True, "mc.spans-displays": False,
    "finder.extensions": True, "finder.hidden": True, "finder.folders-first": True, "finder.pathbar": True,
    "finder.library": True, "finder.view": "clmv", "finder.new-window": "PfHm", "finder.ext-warning": False,
    "finder.no-dsstore-network": True, "finder.no-dsstore-usb": True, "finder.trash-warning": False,
    "clock.24h": True, "clock.weekday": True, "clock.date": 0, "menubar.battery-percent": True,
    "keyboard.press-and-hold": False, "keyboard.key-repeat": 2, "keyboard.initial-repeat": 15,
    "keyboard.autocorrect": False, "keyboard.smart-quotes": False, "keyboard.smart-dashes": False,
    "keyboard.autocapitalize": False, "keyboard.period-substitution": False, "keyboard.fn-state": True,
    "trackpad.speed": 2.5, "trackpad.swipe-navigate": True,
    "screenshot.format": "png", "screenshot.thumbnail": False,
    "notifications.banner-time": 3,
}
# What this Mac has right now: mostly the same, with a few differences for Apply to show.
LIVE_DIFF = {"finder.hidden": False, "finder.pathbar": False, "keyboard.key-repeat": 6, "keyboard.press-and-hold": True,
             "clock.24h": False, "keyboard.autocorrect": True, "finder.folders-first": False, "mc.mru-spaces": True}

DOCK = [
    ("spacer", None), ("app", "/Applications/Safari.app"), ("app", "/Applications/Google Chrome.app"), ("spacer", None),
    ("app", "/System/Applications/Mail.app"), ("app", "/System/Applications/Calendar.app"),
    ("app", "/System/Applications/Notes.app"), ("app", "/System/Applications/Reminders.app"), ("spacer", None),
    ("app", "/Applications/Visual Studio Code.app"), ("app", "/Applications/Figma.app"),
    ("app", "/Applications/Xcode.app"), ("app", "/System/Applications/Utilities/Terminal.app"), ("spacer", None),
    ("app", "/System/Applications/Music.app"), ("app", "/System/Applications/Messages.app"),
    ("folder", "~/Downloads"),
]
LIVE_DOCK = [d for d in DOCK if d[1] not in ("/Applications/Figma.app", "/System/Applications/Reminders.app")]
LIVE_DOCK.insert(3, ("app", "/System/Applications/Photos.app"))

def dock_json(items):
    out = []
    for kind, path in items:
        e = {"kind": kind}
        if path:
            e["path"] = path.replace("~", str(home)) if path.startswith("~") else path
        out.append(e)
    return out

SIDEBAR = [("Applications", "/Applications"), ("Home", "~"), ("workspace", "~/workspace"), ("Desktop", "~/Desktop"), ("Downloads", "~/Downloads")]
DIRS = [("~/workspace", "Everything I build"), ("~/workspace/work", "Client and team projects"),
        ("~/workspace/personal", "Side projects"), ("~/workspace/playground", "Throwaway experiments"),
        ("~/bin", "My own scripts"), ("~/Screenshots", "Where screenshots land"),
        ("~/workspace/third", "Other people's code, for reference"), ("~/tmp", "Temporary files"),
        ("~/Documents/Invoices", "Freelance paperwork"), ("~/Documents/Design", "Design files and exports")]
STARTUP = ["Raycast", "Rectangle", "Magnet", "1Password"]

DOTFILES = {
    ".zshrc": 'export EDITOR="code --wait"\nexport PATH="$HOME/bin:$PATH"\n\neval "$(starship init zsh)"\nsource <(fzf --zsh)\n\nalias gs="git status -sb"\nalias gl="git log --oneline --graph -20"\nalias ll="ls -lah"\n',
    ".config/git/ignore": ".DS_Store\n.env.local\nnode_modules/\n*.log\n",
    ".config/starship.toml": '[character]\nsuccess_symbol = "[›](bold green)"\nerror_symbol = "[›](bold red)"\n\n[directory]\ntruncation_length = 3\n',
    ".config/ghostty/config": "font-family = JetBrains Mono\nfont-size = 14\ntheme = light:Catppuccin Latte,dark:Catppuccin Mocha\nwindow-padding-x = 10\n",
    ".config/btop/btop.conf": 'color_theme = "Default"\nupdate_ms = 1500\n',
    "bin/newproject": '#!/bin/sh\nmkdir -p "$HOME/workspace/playground/$1" && cd "$HOME/workspace/playground/$1" && git init\n',
    "Library/Application Support/Code/User/settings.json": '{\n  "editor.fontFamily": "JetBrains Mono",\n  "editor.fontSize": 14,\n  "editor.formatOnSave": true\n}\n',
}
UNLINKED = {".config/btop/btop.conf", "bin/newproject"}   # not linked yet: Apply will do it

COLORS = {MAIN: ("slate", "square.stack.3d.up"), "default": ("slate", "square.stack.3d.up"), "personal": ("coral", "house"), "work": ("indigo", "briefcase")}

# ---------------------------------------------------------------- profile files
def entries(names, comments=True):
    return [{"name": n, **({"comment": COMMENT[n]} if comments and n in COMMENT else {})} for n in names]

# What Personal and Work add on top of the main profile (multi set only), so the Profiles page has something to show.
EXTRA_PREFS = {
    "personal": {"dock.show-recents": True, "finder.trash-warning": True, "keyboard.spellcheck": True},
    "work": {"dock.autohide": False, "clock.seconds": True, "finder.hidden": False, "notifications.banner-time": 6},
}
EXTRA_DOCK = {
    "personal": [("spacer", None), ("app", "/Applications/Safari.app"), ("app", "/System/Applications/Music.app"),
                 ("app", "/System/Applications/Photos.app"), ("app", "/System/Applications/Messages.app"),
                 ("spacer", None), ("app", "/System/Applications/Notes.app"), ("folder", "~/Downloads")],
    "work": [("spacer", None), ("app", "/Applications/Google Chrome.app"), ("app", "/System/Applications/Mail.app"),
             ("app", "/System/Applications/Calendar.app"), ("spacer", None), ("app", "/Applications/Visual Studio Code.app"),
             ("app", "/Applications/Figma.app"), ("app", "/System/Applications/Utilities/Terminal.app"), ("folder", "~/Downloads")],
}
EXTRA_DOTS = {
    "personal": {".config/yt-dlp/config": "-f bestvideo+bestaudio\n-o ~/Movies/%(title)s.%(ext)s\n",
                 "bin/ripmusic": "#!/bin/sh\nyt-dlp -x --audio-format mp3 \"$1\"\n"},
    "work": {".npmrc": "registry=https://registry.npmjs.org/\nsave-exact=true\n",
             ".config/gh/hosts.yml": "github.com:\n  git_protocol: ssh\n",
             ".ssh/config": "Host *.corp\n  ForwardAgent yes\n"},
}

work = root / "work"
(work / "ignition/profiles").mkdir(parents=True)
for name, spec in layers.items():
    prof = {"schema": 1, "preferences": PREFS if name == MAIN else {}, "directories": [{"path": p, "comment": c} for p, c in DIRS] if name == MAIN else [],
            "copyFiles": [], "menuBarApps": {}, "color": COLORS[name][0], "icon": COLORS[name][1],
            "packages": {"taps": [], "brews": entries(spec["brews"]), "casks": entries(spec["casks"]),
                         "mas": [{"id": MAS[i][0], "name": MAS[i][1]} for i in spec["mas"]],
                         "vscode": [{"name": v} for v in spec["vscode"]]},
            "startup": {"apps": STARTUP if name == MAIN else [], "closeFinderWindows": name == MAIN}}
    if mode == "multi" and name == MAIN:
        prof["main"] = True
    if name == MAIN:
        prof["dock"] = dock_json(DOCK)
        prof["finderSidebar"] = [{"name": n, "path": p} for n, p in SIDEBAR]
    elif mode == "multi":
        prof["extends"] = MAIN
        prof["preferences"] = EXTRA_PREFS[name]
        prof["dock"] = dock_json(EXTRA_DOCK[name])
    d = work / "ignition/profiles" / name
    d.mkdir(parents=True, exist_ok=True)
    (d / "profile.json").write_text(json.dumps(prof, indent=2, sort_keys=True))
    if mode == "multi" and name != MAIN:
        for rel, text in EXTRA_DOTS[name].items():
            f = d / "dotfiles" / rel
            f.parent.mkdir(parents=True, exist_ok=True)
            f.write_text(text)
    if name == MAIN:
        for rel, text in DOTFILES.items():
            f = d / "dotfiles" / rel
            f.parent.mkdir(parents=True, exist_ok=True)
            f.write_text(text)
            if rel.startswith("bin/"):
                f.chmod(0o755)

# ---------------------------------------------------------------- git: a bare "GitHub" and a clone with history
def git(*args, cwd=None, env=None, check=True):
    e = dict(os.environ, **(env or {}))
    return subprocess.run(["git", *args], cwd=cwd, env=e, check=check, capture_output=True, text=True)

git("init", "--bare", "-b", "main", str(remote))
git("init", "-b", "main", cwd=work)
history = [  # (days ago, device, message, which layers exist yet)
    (21, "MacBook Pro", "Initial setup"),
    (14, "MacBook Pro", "Update (settings)"),
    (9, "Mac mini", "Update (dock)"),
    (5, "MacBook Pro", "Update (packages)"),
    (2, "Mac mini", "Update (dotfiles)"),
    (0, "MacBook Pro", "Update (settings)"),
]
for i, (days, dev, msg) in enumerate(history):
    stamp = f"{NOW - int(days * 86400) - i * 3600 + 3000}"
    env = {"GIT_AUTHOR_NAME": f"Ignition ({dev})", "GIT_AUTHOR_EMAIL": "mac@ignition.local",
           "GIT_COMMITTER_NAME": f"Ignition ({dev})", "GIT_COMMITTER_EMAIL": "mac@ignition.local",
           "GIT_AUTHOR_DATE": f"{stamp} +0000", "GIT_COMMITTER_DATE": f"{stamp} +0000"}
    if i == 0:
        git("add", "-A", cwd=work)
    else:
        marker = work / "ignition/.history"
        marker.write_text(str(i))
        git("add", "-A", cwd=work)
    git("commit", "--allow-empty", "-m", f"[{dev}] {msg}", cwd=work, env=env)
(work / "ignition/.history").unlink(missing_ok=True)
git("rm", "--cached", "-q", "-r", "--ignore-unmatch", "ignition/.history", cwd=work, check=False)
git("add", "-A", cwd=work)
git("commit", "-q", "--allow-empty", "-m", "[MacBook Pro] Update (settings)", cwd=work,
    env={"GIT_AUTHOR_NAME": "Ignition (MacBook Pro)", "GIT_AUTHOR_EMAIL": "mac@ignition.local",
         "GIT_COMMITTER_NAME": "Ignition (MacBook Pro)", "GIT_COMMITTER_EMAIL": "mac@ignition.local"})
git("remote", "add", "origin", str(remote), cwd=work)
git("push", "-q", "origin", "main", cwd=work)
git("clone", "-q", str(remote), str(repo))
shutil.rmtree(work)
# The app talks to https://github.com/...; git is told that address lives in the local bare repo.
(root / "gitconfig").write_text(f'[url "{remote}"]\n\tinsteadOf = https://github.com/alex-rivera/mac-setup.git\n')
(home / ".gitconfig").write_text("[user]\n\tname = Alex Rivera\n\temail = alex@example.com\n[init]\n\tdefaultBranch = main\n[pull]\n\trebase = true\n")

# ---------------------------------------------------------------- sync story: both sides have news
def edit_profile(folder, fn):
    f = folder / f"ignition/profiles/{MAIN}/profile.json"
    prof = json.loads(f.read_text())
    fn(prof)
    f.write_text(json.dumps(prof, indent=2, sort_keys=True))

mini = root / "mini"
git("clone", "-q", str(remote), str(mini))
def from_mini(prof):
    prof["preferences"]["dock.tilesize"] = 40
    prof["packages"]["casks"].append({"name": "orbstack", "comment": COMMENT["orbstack"]})
    prof["packages"]["brews"].append({"name": "lazygit", "comment": "Simple terminal UI for git commands"})
edit_profile(mini, from_mini)
lazy = mini / f"ignition/profiles/{MAIN}/dotfiles/.config/lazygit/config.yml"
lazy.parent.mkdir(parents=True, exist_ok=True)
lazy.write_text("gui:\n  theme:\n    activeBorderColor: [blue, bold]\n")
git("add", "-A", cwd=mini)
git("commit", "-q", "-m", "[Mac mini] Update (packages)", cwd=mini,
    env={"GIT_AUTHOR_NAME": "Ignition (Mac mini)", "GIT_AUTHOR_EMAIL": "macmini@ignition.local",
         "GIT_COMMITTER_NAME": "Ignition (Mac mini)", "GIT_COMMITTER_EMAIL": "macmini@ignition.local",
         "GIT_AUTHOR_DATE": f"{NOW - 2400} +0000", "GIT_COMMITTER_DATE": f"{NOW - 2400} +0000"})
git("push", "-q", "origin", "main", cwd=mini)
shutil.rmtree(mini)
def from_here(prof):
    prof["packages"]["casks"] += [{"name": "obsidian", "comment": "Knowledge base that works on top of a local folder of Markdown files"},
                                  {"name": "linear-linear", "comment": "Issue tracking and project management tool"}]
    prof["preferences"]["finder.sidebar-icon-size"] = 2
if mode == "single":
    edit_profile(repo, from_here)

# ---------------------------------------------------------------- device, home folders, dotfile links
# In the multi-profile set Personal stays switched off on this Mac.
device = {"deviceName": "Alex’s MacBook Pro", "repository": "alex-rivera/mac-setup", "configFolder": "ignition", "branch": "",
          "activeProfiles": [MAIN, "work"] if mode == "multi" else [MAIN], "editingProfile": MAIN, "syncMode": "github",
          "profileOrder": ["personal", "work"] if mode == "multi" else [],
          "applySteps": ["preferences", "dock", "sidebar", "folders", "dotfiles", "startup", "packages"],
          "lastApplied": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(NOW - 86400 * 9))}
(support / "device.json").write_text(json.dumps(device, indent=2))

base_dots = repo / f"ignition/profiles/{MAIN}/dotfiles"
for rel in DOTFILES:
    if rel in UNLINKED:
        continue
    dest = home / rel
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.symlink_to(base_dots / rel)
for p, _ in DIRS:
    if p == "~/Screenshots":
        continue   # missing on purpose: Apply will create it
    (Path(str(home) + p[1:])).mkdir(parents=True, exist_ok=True)
for d in ("Downloads", "Desktop", "Library/Safari"):
    (home / d).mkdir(parents=True, exist_ok=True)

# Applications that neither Homebrew nor the App Store manage (symlinks to apps that exist on this Mac).
apps = root / "apps"
apps.mkdir()
for name in ("Google Chrome", "Figma", "VLC", "Fork", "Android Studio", "Safari"):
    src = Path(f"/Applications/{name}.app")
    if src.exists():
        (apps / f"{name}.app").symlink_to(src)

# ---------------------------------------------------------------- what the stand-in tools answer
wanted_brews = sorted({b for l in layers.values() for b in l["brews"]})
wanted_casks = sorted({c for l in layers.values() for c in l["casks"]})
wanted_mas = sorted({i for l in layers.values() for i in l["mas"]})
# Not on this Mac yet (Apply will install them) and installed here but not in any profile.
missing_brews, missing_casks, missing_mas = {"starship"}, {"raycast", "ghostty"}, set()
extra_brews = {"cmake": ("Cross-platform make", "4.1.2"), "yt-dlp": ("Feature-rich command-line audio/video downloader", "2025.11.12"),
               "imagemagick": ("Tools and libraries to manipulate images in many formats", "7.1.2-8")}
extra_casks = {"obsidian": ("Obsidian", "Knowledge base that works on top of a local folder of plain text Markdown files", "1.10.6"),
               "linear-linear": ("Linear", "Issue tracking and project management tool", "2.4.1")}
installed_f = [b for b in wanted_brews if b not in missing_brews]
installed_c = [c for c in wanted_casks if c not in missing_casks]
data = {
    "formulae": [{"name": n, "desc": (F.get(n) or extra_brews[n])[0], "homepage": f"https://formulae.brew.sh/formula/{n}",
                  "installed": [{"version": (F.get(n) or extra_brews[n])[1], "installed_on_request": True}]}
                 for n in installed_f + list(extra_brews)],
    "casks": [{"token": t, "name": [(C.get(t) or extra_casks[t])[0]], "desc": (C.get(t) or extra_casks[t])[1],
               "homepage": f"https://formulae.brew.sh/cask/{t}", "installed": (C.get(t) or extra_casks[t])[2]}
              for t in installed_c + list(extra_casks)],
    "outdated_f": [{"name": "node", "installed_versions": ["25.2.0"], "current_version": "25.2.1"},
                   {"name": "gh", "installed_versions": ["2.82.1"], "current_version": "2.83.0"}],
    "outdated_c": [{"name": "figma", "installed_versions": ["125.9.6"], "current_version": "125.10.4"}],
    "mas": [f"{MAS[i][0]}  {MAS[i][1]}  ({MAS[i][2]})" for i in wanted_mas if i not in missing_mas],
    "mas_outdated": [f"{MAS[2][0]}  Xcode  (26.0.1 -> 26.1)"],
    "taps": ["homebrew/core", "homebrew/cask"],
    "extensions": VSCODE[:-1],
    "login_items": ["Raycast", "Rectangle", "Magnet", "1Password"],
    "sidebar": [(n, "file://" + (str(home) + p[1:] if p.startswith("~") else p)) for n, p in SIDEBAR[:4]],
}
(root / "tools-data.json").write_text(json.dumps(data, indent=1))
live = dict(PREFS)
live.update(LIVE_DIFF)
(root / "live-prefs.json").write_text(json.dumps(live))
(root / "live-dock.json").write_text(json.dumps(dock_json(LIVE_DOCK)))

shutil.copy(Path(__file__).parent / "demo-tool", tools / "demo-tool")
for t in ("brew", "mas", "code", "osascript", "mysides"):
    (tools / t).symlink_to("demo-tool")
print(f"demo ready: {root} ({mode})")
