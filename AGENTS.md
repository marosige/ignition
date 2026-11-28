# Ignition – agent rules

Native macOS app (SwiftUI, macOS 26+, Swift 6.2) that applies a reproducible Mac setup from a private GitHub
config repo: settings, Dock, login apps, dotfiles, software. See `README.md` for the product.
These rules apply to every AI coding agent working in this repository (`CLAUDE.md` points here).

## Working agreement

- **Autonomy:** make technical decisions yourself. Ask only when a requirement is ambiguous or an action is
  destructive or hard to undo.
- **Communication:** short and result-first: what changed, what was verified, what is still open.
  Answer in the language the owner writes in.
- **Branches:** one branch per version, named `claude/<version>` (e.g. `claude/1.5.0`). After each release,
  start the next version's branch. Commit and push there.
- **No pull requests.** This is a one-person project: the owner reviews the result on the branch and merges
  it into `main` only when they say so. Changes under `site/` that reach `main` are deployed to
  ignition.marosi.me by the Site workflow.
- **Commits:** Conventional Commits, `type(scope): imperative summary`, at most 72 characters. Types:
  `feat`, `fix`, `docs`, `style`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`; `!` marks a breaking change.
  Keep commits small and focused; explain the *why* in the body when it is not obvious.
- **Scope:** change only what the request needs. Do not refactor code outside the request. If something
  else is worth improving, suggest it and ask; touch it only with the owner's permission.
- **Bugs:** first write a test that reproduces the bug, then fix it. For UI-only fixes say how you verified it.
- **UI work:** read `docs/ui-patterns.md` first and keep it up to date with the change.
- **Never:** force-push `main` or rewrite published history, release without the owner's request, commit secrets
  or build output (no tokens, keys or personal data in the repo, logs, commit messages or screenshots),
  or add a dependency without the owner's approval.

## Layout

- `Sources/IgnitionCore` – logic without UI: config store, profiles, Homebrew/App Store/defaults services,
  dotfiles, GitHub sync, Keychain. Everything testable goes here.
- `Sources/Ignition` – the SwiftUI app (views, `AppState`, updater). Keep views thin; put logic in `IgnitionCore`.
- `Tests/IgnitionCoreTests` – unit tests for `IgnitionCore` (`swift test`).
- `scripts/` – `build-app.sh` (app bundle), `install.sh` (installer served by the site), `deploy-site.sh`,
  `make-icon.py`, `screenshots/` (landing page screenshots), `bench/`.
- `site/` – the landing page; `docs/` – notes on the author's own setup (shell, keyboard layout, mc) and
  `ui-patterns.md`, the shared UI building blocks.

## Checks (definition of done)

```sh
swift test                                  # logic tests, before every handover
./scripts/build-app.sh && open build/Ignition.app
```

Swift builds only on macOS 26 with Xcode 26 (`UNIVERSAL=1` for a universal binary). There is no CI on
pushes: the Release workflow runs `swift test` only for tags and manual runs. In a session without a Mac,
say clearly that the Swift code has not been compiled or tested.

A change is done when it has tests where practical, `README.md` and `docs/ui-patterns.md` match
any user-visible or UI change, and `swift test` passes.

## Releasing

Release only when the owner asks. There is no version file: the version comes from the tag `v<version>`
(or the version typed into the Release workflow's manual run) and `build-app.sh` writes it into `Info.plist`
through `IGNITION_VERSION`.

1. **Version:** SemVer. The owner names the version to start; do not pick one yourself.
2. **Check:** `swift test` passes and the app builds (`./scripts/build-app.sh`).
3. **Screenshots:** before the release, ask the owner whether the landing page screenshots need refreshing and
   name the ones you would update (the screens whose UI changed). Refresh only the ones the owner approves, on a
   Mac (`scripts/screenshots/README.md`: `shoot-all.sh`, then `export.sh`, which writes `site/screens/*.webp`), and
   commit them as `docs(site): …`.
4. **Release commit:** the commit that carries the release has the trailer `Release: <version>`.
5. **Publish:** in a session on the owner's computer, tag `v<version>` on that commit and push the tag. A cloud
   session cannot push tags (the push is refused): there, ask the owner to run the **Release** workflow by hand
   with the version. Either way the workflow tests, builds
   `Ignition.zip` and `Ignition.dmg`, publishes a pre-release and redeploys the site.
6. **Verify:** the release has both files, and `https://ignition.marosi.me/version.txt` shows the new version.

Releases are not notarized. The installer script and in-app updates use `Ignition.zip`.

## Principles already in the code

- The user's config lives in their own private GitHub repo. `profile.json` carries a `schema` number: a file
  from a newer Ignition is refused, an unreadable file is left untouched.
- Replacing a user's file (dotfiles, symlinks) always keeps a backup. Destructive choices use a
  confirmation dialog.
- "Reset to default" deletes the preference key so macOS falls back to its own default.
- Settings that need administrator rights go through a single password prompt.
- Tokens live in the Keychain; secrets never go into tracked dotfiles.
- Test and demo runs (`IGNITION_SUPPORT_DIR`, `IGNITION_DEMO`) must never write to the real preferences or
  the real home folder. Screenshots use the made-up user "Alex", never real data.
