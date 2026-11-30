# Release & Deployment Runbook

Everything needed to ship a version. No tribal knowledge — it's all commands.

## URLs (live)

| What | URL |
|---|---|
| Public repo | https://github.com/AndrianBalanescu/clipboard-manager |
| Releases (installers) | https://github.com/AndrianBalanescu/clipboard-manager/releases |
| Latest release | https://github.com/AndrianBalanescu/clipboard-manager/releases/latest |
| Homepage | https://andrianbalanescu.github.io/clipboard-manager/ |
| GitHub Actions | https://github.com/AndrianBalanescu/clipboard-manager/actions |
| Assets of current release | https://github.com/AndrianBalanescu/clipboard-manager/releases/expanded_assets/v1.0.1 |

The legacy repo `AndrianBalanescu/clipboard-app` stays **private** (archives the
pre-open-source history). All work goes to `clipboard-manager`.

## One command: release

```bash
./release.sh            # auto-bumps the patch version, e.g. 1.0.1 → 1.0.2
./release.sh 1.1.0      # explicit version
```

**Local gate ≠ CI truth.** The script's analyze+test run happens on
macOS/Flutter 3.38.4 — it cannot catch the class of failures that bit us
(keybinder on 24.04, podspec excluded by .gitignore, Flutter 3.47 deprecations).
The script prints the `gh run watch` command; a release isn't "shipped" until
the Release workflow shows `success`. If it goes red: fix on main, then
`git tag -fa vX.Y.Z && git push -f origin vX.Y.Z` (delete + re-push the tag;
the Release workflow re-runs and overwrites assets).

## First-time repo setup (one-time manual steps)

The workflows assume these one-time settings. On a **fresh repo** you will hit
these again:

1. **GitHub Pages**: `gh api -X POST repos/AndrianBalanescu/clipboard-manager/pages -f "build_type=workflow"`
   (the `homepage.yml` workflow fails with a confusing permissions error until this is done — bit us once).
2. **Actions permissions**: Settings → Actions → General → Workflow permissions =
   "Read and write" (the Release job writes to `contents: write`).

## What release.sh does for you
1. Safety checks: clean git tree, on `main`
2. Full local gate: `flutter analyze` + `flutter test`
3. Bumps `pubspec.yaml` version, commits, creates the `vX.Y.Z` tag
4. Pushes `main` + tag → GitHub Actions does the rest

That push triggers three workflows (all in `.github/workflows/`):

| Workflow | Trigger | Produces |
|---|---|---|
| `release.yml` | tag `v*` | macOS `.zip`, Linux `.tar.gz` (+`.sha256`), Windows `.zip` → attached to a GitHub Release with notes |
| `ci.yml` | push to main | analyze + 369 tests + debug builds on 3 desktops |
| `homepage.yml` | push to main (touches `website/`) | homepage → GitHub Pages |

## Monitoring a release (~10 min)

```bash
gh run list --repo AndrianBalanescu/clipboard-manager --limit 5
gh run watch <run-id> --repo AndrianBalanescu/clipboard-manager --exit-status
gh release view vX.Y.Z --repo AndrianBalanescu/clipboard-manager --json assets
```

When `Release` shows `success`, the installers are live and the homepage is fresh.

## Platform build matrix (why it's pinned this way)

- **Flutter pinned at 3.38.4** everywhere. Newer "stable" (3.47+) deprecates
  `package:flutter/material.dart` wholesale and throws a 52-error analyze
  storm. Bump deliberately, together with code fixes.
- **Linux jobs on ubuntu-22.04.** Ubuntu 24.04 dropped `keybinder-3.0`,
  required by `hotkey_manager_linux` — see
  [hotkey_manager docs](https://github.com/leanflutter/hotkey_manager#linux-requirements).
  Required apt deps: `clang cmake ninja-build pkg-config libgtk-3-dev
  libkeybinder-3.0-dev libayatana-appindicator3-dev`, plus the Rust toolchain
  (cargokit builds `super_native_extensions` during `flutter build`).
- **macOS** needs Rust too (same reason) and CocoaPods.
- **Do not un-anchor `macos/` in `.gitignore`** — the pattern must stay
  `/macos/` (root only), otherwise the vendored
  `third_party/window_manager/macos/*.podspec` is excluded from git and
  `pod install` fails on CI while working locally. This bit us once.

## What works per platform (as shipped in release notes)

- macOS: capture + source-app detection + OCR + hotkeys
- Linux/Windows: text/image capture (hash-based change detection) + hotkeys
- Missing on Linux/Windows: source-app attribution, OCR

## Adding platforms later

- Mobile: `docs/MOBILE_COMPANION_ARCHITECTURE.md` (phases 0–3 with estimates)
- Linux AppImage/`.deb`: extend `release.yml` `build-linux` packaging step

## Local build (dev)

```bash
./run_dev.sh                  # PocketBase + flutter run with hot reload
flutter build macos --debug   # verify a real binary; then relaunch it
```

PocketBase lifecycle is automatic: the app spawns its own instance on
`127.0.0.1:8099` with migrations + hooks on every launch; superuser password is
per-install (`.pb_admin_pass` in the app-support dir), never in git.
