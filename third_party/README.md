# Vendored: window_manager 0.5.1 (nil-safe patch)

**Source:** https://pub.dev/packages/window_manager — version 0.5.1, vendored
with a small defensive patch. Applied via `dependency_overrides` in
`pubspec.yaml` (path deps to this directory).

## Why we carry this (the patch)

Upstream `WindowManager.macos` force-unwraps `_mainWindow!` inside `handle()`.
In this app the plugin is poked very early in launch (post-frame retry ladder
in `lib/main.dart::_applyWindowConfig`); if any method call lands before
`_mainWindow` is seeded, the force-unwrap kills the process with
EXC_BREAKPOINT. The vendored patch:

1. Returns `NSApp.mainWindow` (or a no-op `NSWindow()`) instead of trapping.
2. Registers a `NSWindow.didBecomeNotification` observer to reconcile the
   plugin's `_mainWindow` reference when the real window appears.

Also nil-safe fixes in `WindowManagerPlugin.swift` for the same early-launch
races.

## Upstream re-check

Before removing the override, verify upstream fixed the early-launch
force-unwrap. Check:
https://github.com leanflutter/window_manager → issues about
`EXC_BREAKPOINT` / `_mainWindow` crash in `handle()`.

Re-check cadence: whenever bumping `window_manager` in `pubspec.yaml`.

## If you remove this directory

`pod install` on CI will fail with "No podspec found for window_manager" —
the override path in `pubspec.yaml` must be removed at the same time, and
`.gitignore`'s `/macos/` pattern must stay root-anchored (an unanchored
`macos/` excludes this plugin's podspec from git; that bug shipped once
already, see docs/RELEASE.md).
