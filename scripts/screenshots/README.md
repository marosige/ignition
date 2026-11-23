# Landing page screenshots

Real screenshots of Ignition running on a made-up Mac (the user "Alex"), so nothing personal is in them.

```sh
scripts/screenshots/shoot-all.sh /tmp/ignition-demo /tmp/ignition-raw   # raw captures: window on a soft backdrop
scripts/screenshots/export.sh /tmp/ignition-raw                         # cuts out the window -> site/screens/*.webp
```

`export.sh` keeps only the window (transparent rounded corners); the floating look on the site is a CSS drop shadow.

How it works: `build_demo.py` creates a fake home folder with a cloned config repo (a local bare repo stands in for
GitHub), dotfiles, and the data the stand-in tools (`demo-tool`, symlinked as brew, mas, code, ...) answer with.
`shoot.sh` starts `build/Ignition.app` as a test run (`IGNITION_SUPPORT_DIR`, `IGNITION_OPEN`) with `IGNITION_DEMO=1`
(see `Sources/Ignition/Demo.swift`): settings and Dock come from JSON files, nothing is written to the real
preferences, and the window sits at a fixed spot on a soft backdrop so one screen region can be captured.
Needs Screen Recording permission for the terminal or app that runs it.
