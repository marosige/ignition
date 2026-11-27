#!/usr/bin/env python3
"""Builds a made-up Mac with a lot of software, to measure how Apps & Tools responds (see run.sh).

  build_bench.py <folder> [scale]

Uses the Homebrew catalog Ignition keeps on this Mac (real names and descriptions) and the stand-in tools of the
screenshot mode (scripts/screenshots/demo-tool). Nothing of this Mac is touched: everything lives in <folder>.
scale 1 (default): ~300 Homebrew apps, ~250 command line tools, 40 App Store apps, 60 apps from other sources
installed; three profiles (Base and Work on this Mac, Personal off) listing several hundred items, some ignored.
"""
import json, os, random, shutil, subprocess, sys
from pathlib import Path

root = Path(sys.argv[1]).resolve()
scale = float(sys.argv[2]) if len(sys.argv) > 2 else 1.0
here = Path(__file__).resolve().parent
catalog_dir = Path.home() / "Library/Application Support/Ignition/cache"
casks_all = json.loads((catalog_dir / "cask.json").read_text())
formulae_all = json.loads((catalog_dir / "formula.json").read_text())

if root.exists():
    shutil.rmtree(root)
home = root / "home"
support = home / "Library/Application Support/Ignition"
repo = support / "repo"
remote = root / "remote.git"
tools = root / "tools"
for d in (home, support, tools, support / "cache"):
    d.mkdir(parents=True, exist_ok=True)
# The catalog: a copy, so a download in the benchmark never touches the real one.
for f in ("cask.json", "formula.json"):
    shutil.copy(catalog_dir / f, support / "cache" / f)

rnd = random.Random(7)
n = lambda x: max(1, int(x * scale))
casks = rnd.sample([c for c in casks_all if c.get("name")], n(520))
formulae = rnd.sample(formulae_all, n(420))
mas = [(400000000 + i * 7919, f"Store App {i:02d}", f"1.{i}") for i in range(n(45))]

installed_casks = casks[: n(300)]
installed_formulae = formulae[: n(250)]
deps = formulae[n(250): n(330)]                    # pulled in by others: hidden from the list
installed_mas = mas[: n(40)]
# Profiles: Base (main), Work (on this Mac), Personal (off here). Overlapping, some not installed here.
def tokens(items, a, b): return [c["token"] for c in items[n(a): n(b)]]
def names(items, a, b): return [f["name"] for f in items[n(a): n(b)]]
layers = {
    "base": dict(casks=tokens(casks, 0, 200) + tokens(casks, 300, 330), brews=names(formulae, 0, 180) + names(formulae, 330, 350),
                 mas=mas[0:25], manual=[f"Web App {i:02d}" for i in range(0, 30)],
                 ignored=[f"cask:{t}" for t in tokens(casks, 200, 230)] + [f"formula:{t}" for t in names(formulae, 180, 200)]),
    "work": dict(casks=tokens(casks, 150, 260) + tokens(casks, 330, 380), brews=names(formulae, 150, 230), mas=mas[20:32],
                 manual=[f"Web App {i:02d}" for i in range(25, 45)],
                 ignored=[f"cask:{t}" for t in tokens(casks, 0, 15)] + [f"cask:{t}" for t in tokens(casks, 260, 280)]),
    "personal": dict(casks=tokens(casks, 240, 300) + tokens(casks, 380, 460), brews=names(formulae, 200, 260), mas=mas[30:45],
                     manual=[f"Web App {i:02d}" for i in range(40, 60)], ignored=[]),
}
COLORS = {"base": ("slate", "square.stack.3d.up"), "personal": ("coral", "house"), "work": ("indigo", "briefcase")}
cask_by = {c["token"]: c for c in casks}
form_by = {f["name"]: f for f in formulae}

work = root / "work"
(work / "ignition/profiles").mkdir(parents=True)
for name, spec in layers.items():
    def title(key):
        kind, rest = key.split(":", 1)
        return (cask_by[rest].get("name") or [rest])[0] if kind == "cask" else rest
    prof = {"schema": 1, "preferences": {}, "directories": [], "copyFiles": [], "menuBarApps": {},
            "color": COLORS[name][0], "icon": COLORS[name][1],
            "packages": {"taps": [],
                         "brews": [{"name": b, "comment": form_by[b].get("desc") or ""} for b in spec["brews"]],
                         "casks": [{"name": c, "comment": cask_by[c].get("desc") or ""} for c in spec["casks"]],
                         "mas": [{"id": i, "name": t} for i, t, _ in spec["mas"]],
                         "manual": [{"name": m} for m in spec["manual"]],
                         "vscode": [],
                         "ignored": [{"key": k, "title": title(k)} for k in spec["ignored"]]},
            "startup": {"apps": [], "closeFinderWindows": False}}
    if name == "base":
        prof["main"] = True
    else:
        prof["extends"] = "base"
    d = work / "ignition/profiles" / name
    d.mkdir(parents=True, exist_ok=True)
    (d / "profile.json").write_text(json.dumps(prof, indent=2, sort_keys=True))

def git(*args, cwd=None):
    env = dict(os.environ, GIT_AUTHOR_NAME="Bench", GIT_AUTHOR_EMAIL="bench@ignition.local",
               GIT_COMMITTER_NAME="Bench", GIT_COMMITTER_EMAIL="bench@ignition.local")
    subprocess.run(["git", *args], cwd=cwd, env=env, check=True, capture_output=True, text=True)

git("init", "--bare", "-q", "-b", "main", str(remote))
git("init", "-q", "-b", "main", cwd=work)
git("add", "-A", cwd=work)
git("commit", "-q", "-m", "[Bench Mac] Initial setup", cwd=work)
git("remote", "add", "origin", str(remote), cwd=work)
git("push", "-q", "origin", "main", cwd=work)
git("clone", "-q", str(remote), str(repo))
shutil.rmtree(work)
(root / "gitconfig").write_text(f'[url "{remote}"]\n\tinsteadOf = https://github.com/bench/mac-setup.git\n')

device = {"deviceName": "Bench Mac", "repository": "bench/mac-setup", "configFolder": "ignition", "branch": "",
          "activeProfiles": ["base", "work"], "editingProfile": "base", "syncMode": "github",
          "profileOrder": ["personal", "work"],
          "applySteps": ["preferences", "dock", "sidebar", "folders", "dotfiles", "startup", "packages"]}
(support / "device.json").write_text(json.dumps(device, indent=2))
# Apply would ask which profiles this Mac follows until it was chosen: it was.
(root / "live-prefs.json").write_text("{}")
(root / "live-dock.json").write_text("[]")

# Apps from other sources: empty bundles, some with a name Homebrew has (so "Use Homebrew" shows).
apps = root / "apps"
apps.mkdir()
other = [f"Web App {i:02d}" for i in range(0, 35)] + [(c.get("name") or [c["token"]])[0] for c in casks[n(460): n(485)]]
for name in other:
    (apps / f"{name}.app" / "Contents").mkdir(parents=True, exist_ok=True)

def cask_entry(c):
    return {"token": c["token"], "name": c.get("name") or [c["token"]], "desc": c.get("desc") or "",
            "homepage": c.get("homepage") or "", "installed": c.get("version") or "1.0"}
def formula_entry(f, on_request=True):
    return {"name": f["name"], "desc": f.get("desc") or "", "homepage": f.get("homepage") or "",
            "installed": [{"version": (f.get("versions") or {}).get("stable") or "1.0", "installed_on_request": on_request}]}

data = {
    "formulae": [formula_entry(f) for f in installed_formulae] + [formula_entry(f, False) for f in deps],
    "casks": [cask_entry(c) for c in installed_casks],
    "outdated_f": [{"name": f["name"], "installed_versions": ["0.9"], "current_version": "1.0"} for f in installed_formulae[:12]],
    "outdated_c": [{"name": c["token"], "installed_versions": ["0.9"], "current_version": "1.0"} for c in installed_casks[:15]],
    "mas": [f"{i}  {t}  ({v})" for i, t, v in installed_mas],
    "mas_outdated": [],
    "taps": ["homebrew/core", "homebrew/cask"],
    "extensions": [],
    "login_items": [],
    "sidebar": [],
}
(root / "tools-data.json").write_text(json.dumps(data))
shutil.copy(here.parent / "screenshots" / "demo-tool", tools / "demo-tool")
for t in ("brew", "mas", "code", "osascript", "mysides"):
    (tools / t).symlink_to("demo-tool")
print(f"bench ready: {root} (installed: {len(installed_casks)} apps, {len(installed_formulae)} tools, "
      f"{len(installed_mas)} App Store, {len(other)} other; profiles: " +
      ", ".join(f"{k} {len(v['casks']) + len(v['brews']) + len(v['mas']) + len(v['manual'])}" for k, v in layers.items()) + ")")
