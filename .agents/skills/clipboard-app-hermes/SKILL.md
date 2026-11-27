---
name: clipboard-app-hermes
version: 2.0.1
description: "Complete Hermes-controlled development loop for ClipboardApp Flutter project. Launch, test as real user, gather UX feedback, modify code, commit, iterate. Maintains 2 competing branches (variant-A and variant-B) that Hermes evolves independently."
author: Hermes Agent
license: MIT
tags: [clipboard, flutter, desktop, macos, hermes-loop, variant-a, variant-b]
related_skills: [flutter-desktop-macos]
---

# ClipboardApp Hermes Development Loop

## Overview

Hermes owns the full lifecycle of the ClipboardApp Flutter project at `<project-root>`. It runs the app, evaluates UX as a real user, proposes changes, implements them, and iterates.

## Project Location

```
<project-root>
```

Key paths:
- **Flutter source:** `lib/`
- **PocketBase hooks:** `db/pb_hooks/` (JS — AI analysis, custom REST API)
- **PocketBase migrations:** `db/pb_migrations/` (JS — DB schema)
- **PocketBase binaries:** `assets/pocketbase/` (darwin_arm64, darwin_amd64, linux, windows)
- **Config:** `.env` (secret), `.env.example` (template)
- **Build output:** `build/macos/Build/Products/Release/clipboard_manager.app`

Branches:
- `variant-a` — Speed mode (minimal, keyboard-first)
- `variant-b` — Smart mode (filters, richer cards, search always visible)
- `main` — Stable reference

### Git Sync & VM Auto-Sync Pitfalls
- **VM Auto-sync:** The remote `origin/main` frequently receives commits directly from VM background tasks (`chore: auto-sync from VM - ...`).
- **Divergence:** Local feature branches (`variant-a`, `variant-b`) can easily fall behind `origin/main`.
- **Status Audit:** Always run `git fetch --all` and compare both sides (`git log origin/main..<branch>` and `git log <branch>..origin/main`).
- **Resolving Divergence:** When starting work, checkout `main` locally, `git pull origin main`, verify static checks (`flutter analyze`), and bring over required local modifications from feature branches cleanly.
- **Lost Changes Inventory:** See `variant-b-pierdut.md` for undocumented changes that were lost in the local rm -rf accident of June 2026.

## Verification & Testing Workflows

### 1. Verification Scripts
When editing code, run a temporary verification script with prefix `hermes-verify-` under `/var/folders/qp/65lsvb_17vj9xdgd_r6spcxc0000gn/T` or the local system tmp directory. The script must execute:
```bash
flutter analyze lib/main.dart
flutter test --no-pub
```
Ensure all linter warnings and tests pass (0 issues, 100% test green).

### 2. Desktop Control & UI Verification
To run and inspect the app on macOS remotely:
1. Start/verify PocketBase in the background first (if not bundled) since the app queries `app_settings` and `clipboard` live:
   `pocketbase serve --migrationsDir=./pb_migrations --dir=./pb_data`
2. Launch Flutter desktop in background: `flutter run -d macos`
3. Identify process state via Orca CLI: `orca computer list-apps --json`
4. Inspect the application window/accessibility tree:
   `orca computer get-app-state --app clipboard_manager --json`

### 3. Syntax & Style Pitfalls (Dart/Flutter)
- **No Class Nesting:** Dart does not support nesting classes. If implementing `Shortcuts` or `Actions` (like Escape-to-hide), declare Intent and Action classes at the **top level** of the file, not inside state classes like `_MyAppState`.
- **unnecessary_const on WindowOptions:** When using a constant WindowOptions, avoid redundant `const` prefixes for inner parameters. Use:
  ```dart
  const windowOptions = WindowOptions(
    size: Size(480, 320), // Not size: const Size(...)
    minimumSize: Size(360, 200),
  );
  ```-pierdut.md` for tracked inventory of lost changes from legacy branches.

### Code & UX Implementation Pitfalls
- **Dart Top-Level Class Rule:** In Flutter/Dart, `Intent` and `Action` classes (e.g. `_HideWindowIntent`, `_HideWindowAction`) MUST be declared as top-level classes outside `_MyAppState` class body. Declaring them inside a class produces a `class_in_class` syntax error.
- **Escape-to-Hide Drawer Pattern:** Wrap `MaterialApp` with `Shortcuts` (`LogicalKeySet(LogicalKeyboardKey.escape): const _HideWindowIntent()`) and `Actions` (`_HideWindowIntent: _HideWindowAction()`), which invokes `windowManager.hide()`.
- **Verification Script:** Always verify code changes via a focused verification script using an OS-safe `tempfile` with `hermes-verify-` prefix running `flutter analyze lib/main.dart` and `flutter test --no-pub`.

## Core UX Philosophy (this project, this user)

A clipboard manager is a **tool, not an application to admire**. The user journey is:
1. Press shortcut → window appears
2. Find item → click to copy
3. Window disappears → paste into target app

Every design decision answers: "does this make step 2 faster?"

**What the user explicitly likes:**
- Original card design — compact, text preview + time + star + delete. Cards were "almost perfect." Change the frame, not the cards.
- Horizontal scroll with 1.5-2 rows visible
- Click card = copy + auto-hide (instant exit)
- Frameless window (no titlebar chrome)

**What the user rejected:**
- Full UI rewrite when only frame adjustments were requested
- Losing image previews or existing features during redesign
- Stub/empty pages (Settings, Tags must have real content)
- Overly verbose toolbar
- Changing card dimensions/styling when the frame was the problem

**Gold rule for ClipboardApp changes:**
When the user asks for layout/container changes, change ONLY the frame. Do not rewrite child components (cards, previews, toolbar elements). If existing cards work, keep them. Adjust padding, scroll direction, window chrome, visibility — not the cards themselves.

## Available Shortcuts (macOS)

| Shortcut | Action |
|----------|--------|
| Shift+Option+V | Toggle window (show/hide) |
| Shift+Option+1-9 | Quick paste item N, then hide |
| Click card | Copy item to clipboard + hide |
| Click outside app | Auto-hide (onWindowBlur) |
| Close button (X) | Hide, not close (onWindowClose) |

## How to Launch & Test

### 1. Build release
```bash
cd <project-root>
flutter build macos --release
```

### 2. Launch
```bash
open build/macos/Build/Products/Release/clipboard_manager.app
```

### 3. Test cycle as real user
- Wait 2 seconds for PocketBase startup
- Copy text: `echo "test content $(date)" | pbcopy`
- Press Shift+Option+V → does window appear?
- Click a card → does it copy and window hide?
- Verify: `pbpaste`
- Click outside the app → does it hide?
- Try Shift+Option+1 (quick paste first item)

### 4. Score feedback table
```
| Iteration | Speed | Friction | Visual | Reliability | Change made |
|-----------|-------|----------|--------|-------------|-------------|
```

### 5. Iterate
- Pick the SINGLE biggest improvement
- Change only the frame unless asked otherwise
- Build → test → commit to active variant branch

## Current Architecture

```
lib/
├── main.dart                    # App entry + window_manager + shortcuts
├── models/
│   ├── clipboard_item.dart
│   ├── tag.dart
│   └── custom_prompt.dart
├── providers/
│   ├── clipboard_provider.dart  # State + filters
│   ├── view_provider.dart
│   ├── settings_provider.dart
│   └── custom_prompt_provider.dart
├── screens/
│   ├── home_screen.dart         # Per-branch UI
│   └── item_detail_screen.dart
├── services/
│   ├── clipboard_service.dart   # System clipboard (1s polling)
│   ├── pocketbase_service.dart  # DB API
│   ├── pocketbase_manager.dart  # Server lifecycle
│   ├── shortcut_service.dart    # Global hotkeys
│   └── export_import_service.dart
├── utils/
│   ├── theme.dart
│   ├── ai_constants.dart
│   └── content_type_detector.dart
└── widgets/
    ├── clipboard_item_card.dart
    ├── clipboard_grid_view.dart
    ├── top_toolbar.dart
    └── ...
```

## macOS Desktop Patterns (window_manager)

```dart
await windowManager.ensureInitialized();
WindowOptions(
  size: const Size(480, 320),
  titleBarStyle: TitleBarStyle.hidden,
  alwaysOnTop: true,
);

class _MyAppState extends State<MyApp> with WindowListener {
  @override void onWindowBlur() => windowManager.hide();
  @override void onWindowClose() => windowManager.hide();
  @override void onWindowFocus() => refreshData();
}
```

## Variant Current State

**Cron `clipboard-hermes-loop`:** PAUSED. User prefers manual iteration for now. Free profile had it running on OpenRouter free tier — when tokens burned out, AI analysis stopped silently. Reuse free profile tomorrow by rotating the OpenRouter key or migrating AI to Featherless.

**Current branch state (variant-b):** 21 modified files uncommitted — security hardening (PB creds to env vars), escape-to-hide, context menu, quality score badges, responsive card sizing, retention policy (30d default), PB hooks cleanup (dead code removal, DEBUG gate). Last commit: `d8ca934 variant-b: code cleanup pass`.

### Variant A — "Speed"
- Toolbar: only item count + settings icon
- No search (keyboard-first: open and grab)
- Cards: 180px × ~120px, 60-char preview, 6px padding
- No edit/open detail — just copy+hide and delete
- Height: 260px (2 compact rows)

### Variant B — "Smart"
- Search always visible with prefix icon
- AI filter + favorites filter toggles
- Content type filter pills (All/Text/Images/JSON/Code/URLs)
- Sort toggle (newest/oldest)
- Cards: 260px, 4-line preview, AI tags, type badge
- Detail button → ItemDetailScreen

## Pitfalls

1. **Full rewrite when frame change was requested.** When user says "adjust layout/frame" do NOT rewrite child components.

2. **Bare catch blocks silently fail.** Multiple files in services/, providers/, and utils/ have `catch(e)` without logging context or stack traces. This is a critical error handling anti-pattern:
   - `catch (e) { print('Error: $e'); }` = user sees nothing, debugging requires reproducing the exact scenario
   - Fix: `catch (e, st) { print('[ERROR in $method] $e\n$st'); }`
   - Worst offender: services/clipboard_service.dart — silently fails on duplicate checks
   - **Rule:** Never use bare catch in I/O layers. Always log context + stack trace.

3. **Stub pages are worse than no pages.** Settings/Tags showing placeholder text annoys user more than not having the page. Cards were tested and approved. Change only the container: window chrome, scroll direction, padding, toolbar chrome. Keep card internals untouched.

2. **Stub pages are worse than no pages.** Settings/Tags showing placeholder text annoys user more than not having the page. Ship real content or remove the nav entry.

3. **Shortcut collisions on macOS.** `Cmd+Shift+V` conflicts with system shortcuts. Prefer `Shift+Option+letter`.

4. **Build before showing.** `dart analyze` passes but native plugins can fail at build time. Always do `flutter build macos --release`.

5. **Don't lose existing features during UI redesign.** Image preview, AI tags, smart content detection are already working. A layout change must not regress them. Checklist when touching home_screen.dart:
   - [ ] Image preview in cards
   - [ ] AI tags visible
   - [ ] Copy + hide works
   - [ ] Quick paste shortcuts work
   - [ ] Auto-hide on blur
   - [ ] Tag text search still works

6. **OpenRouter free tier burns out silently.** AI analysis (`utils.js` → `OPENROUTER_API_KEY`) stops with no user-visible error. Plan fallback: Featherless endpoint + key, or local model via LM Studio. The hooks support both `openrouter` and `ollama` providers — add Featherless by extending `models.js`.

7. **PocketBase v0.34+ auth change.** PB v0.23+ moved from `/api/admins/auth-with-password` to `/api/superusers/auth-with-password`. Old migration files may use `_superusers` refs that break on newer PB. The `sort` field names in migration queries can also differ between versions — `invalid sort field "created"` on `ai_models` collection is a known issue.

8. **Free profile is now clean.** All clipboard-hermes-loop crons have been cleaned from the free profile. No stale jobs remain. When restarting, either create a new cron or run manually via `flutter run -d macos`.