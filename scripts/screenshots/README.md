# Landing page screenshots

Real screenshots of Ignition running on a made-up Mac (the user "Alex"), so nothing personal is in them.

```sh
scripts/screenshots/shoot-all.sh /tmp/ignition-demo      # writes site/screens/*-light.png and *-dark.png
```

Then convert them for the site: `cwebp -q 84 -resize 2200 0 in.png -o site/screens/name-light.webp`.

How it works: `build_demo.py` creates a fake home folder with a cloned config repo (a local bare repo stands in for
GitHub), dotfiles, and the data the stand-in tools (`demo-tool`, symlinked as brew, mas, code, ...) answer with.
`shoot.sh` starts `build/Ignition.app` as a test run (`IGNITION_SUPPORT_DIR`, `IGNITION_OPEN`) with `IGNITION_DEMO=1`
(see `Sources/Ignition/Demo.swift`): settings and Dock come from JSON files, nothing is written to the real
preferences, and the window sits at a fixed spot on a soft backdrop so one screen region can be captured.
Needs Screen Recording permission for the terminal or app that runs it.
