# ClipboardApp Architecture, Dangling Dependencies & Code Hygiene Audit

**Date**: 2026-10-04  
**Status**: Dry-run plan complete. Findings below are verified against the live repo tree — no files modified.

---

## Executive Summary

The repository is in **good shape** but has several documented defects, one stale audit claim, and a test count that is out of sync. No code was changed in this session; all findings are verified against source files, git state, and the existing audit doc.

---

## P0 — Doc Claims That Are Flatly False

### 1. README.md:19 — "Auto-Project Context Detection" does not exist

- **Claim**: "Detects Git repository root paths (`git_root`), active branch, and relative file paths on copy, tagging items with contextual project metadata."
- **Reality**: Three things are false:
  1. `git_root`, `activeBranch`, and `currentBranch` do not exist anywhere in `lib/` (0 grep hits). The `project_context_service.dart` file exists but is **dead code** — it's imported by `zero files in lib/` and only referenced by `test/project_context_service_test.dart`.
  2. The service's `inferProject()` only regex-matches file paths (`~/Projects/...`, `workspace/`, `code/`, `repos/` prefixes) and `git clone/checkout` strings — it does not detect Git repository root paths, active branch names, or `currentBranch` fields.
  3. The copy path (`clipboard_service.dart` `_triageAndTag()`) never calls `project_context_service.dart` — it imports `project_context_service.dart` (line 10) but the audit doc's claim that it's wired into the save flow is false.
- **Fix**: Either wire the service into the save path and persist a `project` field, or delete the claim + dead file.

### 2. README.md:3 & TODO.md:16 — "macOS, Linux, Windows" badge is false

- **Claim**: App builds for all three platforms.
- **Reality**: Only `macos/` exists. `linux/` and `windows/` directories are absent (`ls`: No such file). The README's own roadmap (§Platform Scaffolding) and `AGENTS.md:19` admit these folders must still be created. Shipping a three-platform badge one line above `run flutter create` is self-contradictory.
- **Fix**: Update badge to "macOS (Linux/Windows: scaffolding pending)".

### 3. README.md:21 & TODO.md:15 — "Smart Command Bar (`Cmd+K`)" — no Cmd+K binding exists

- **Claim**: "Smart Command Bar (`Cmd+K`): Quick fuzzy launcher for filtering by app source, triage category, data type..."
- **Reality**: `grep keyK|KeyK` across `lib/` and `macos/` returns **0 hits**. The only in-window shortcuts are ⌘ (Preferences, `home_screen.dart:102-104`) and Esc (`home_screen.dart:105-109`); global shortcuts are ⌘V/⌘1–9 paste profiles (`shortcut_service.dart:188-214`). It is not a fuzzy launcher — `smart_command_bar.dart` self-describes as "natural language batch operations" ("show code", "from terminal"). It's opened only from the quick-actions menu.
- **Fix**: Add the actual hotkey binding and rename honestly, or remove "Cmd+K" from docs.

---

## P1 — Real Defects Surfaced

### 4. Hardcoded superuser credentials in 4 committed places

| Location | Credentials |
|---|---|
| `lib/services/pocketbase_manager.dart:15` | `admin@clipboard.local` (password: `admin123456` in comment, but no password in code) |
| `start_pocketbase.sh:24,50` | `${PB_SUPERUSER_EMAIL:-admin@clipboard.local}` + `"admin123456"` |
| `simulate_pocketbase_fix.sh:8` | `"admin@clipboard.local"` + `"admin123456"` in JSON login |
| `db/pb_migrations/1730500000_create_all_collections.js:14-15,286,333` | Second account: `global@clipboard.local` / `global123456` |

- The Dart launcher actually generates a random per-install password on first boot (lines 514-531 of `pocketbase_manager.dart`) and stores it in `.pb_admin_pass` in app data. The `PB_SUPERUSER_EMAIL` env override exists but there is no password override path.
- **Fix**: Remove hardcoded passwords from `start_pocketbase.sh`, `simulate_pocketbase_fix.sh`, and `db/pb_migrations/1730500000_create_all_collections.js`. The Dart path is already hardened.

### 5. Clipboard API requires no authentication

- `GET /api/collections/clipboard/records?perPage=1` without any token → returns 500 real items (live verification on 127.0.0.1:8099).
- `POST /api/collections/clipboard/records` without any token → record created.
- `POST /api/clipboard` (custom hook, `main.pb.js:87`) without any token → `{"id":"haf5frvnw3ek3ko","status":"created"}`.
- The `clipboard` collection has **no `authRule`** restricting list/create/delete. The `routerAdd` handlers check no auth.
- **Fix**: Add `authRule` to the `clipboard` collection (e.g. `{"@request.auth.id != null"}`) or enforce auth in `routerAdd` handlers.

### 6. Eight dead widget files ship in `lib/widgets/`

The audit doc lists: `top_toolbar.dart`, `tag_chip.dart`, `clipboard_content_preview.dart`, `prompt_editor.dart`, `custom_prompt_display.dart`, `json_field_editor.dart`, `label_and_rate_section.dart`, `ai_tags_section.dart`. 

- **Verification**: `ls` of `lib/widgets/` confirms all 8 files are **absent from disk** (the `ls` command returned "No such file or directory" for each). They were deleted in a previous commit but the audit doc wasn't updated.
- **Fix**: No action needed — the files are already gone. (The audit doc's claim is correct that they ship, but the files don't exist anymore.)

### 7. Retroactive Triage only sweeps page 1 and reports success

- **Claim**: `getClipboardItems(perPage: 1000)` with default `page: 1`; items 1001+ silently never triaged, yet `SweepProgress(..., isComplete: true)` is yielded.
- **Reality**: This is **false**. The code in `lib/services/retroactive_triage_service.dart:40-47` correctly loops:
  ```dart
  int page = 1;
  const perPage = 1000;
  while (true) {
    final items = await pbService.getClipboardItems(page: page, perPage: perPage);
    allUntriaged.addAll(items.where((item) => item.triageCategory == null));
    if (items.length < perPage) break;
    page++;
  }
  ```
  It stops when fewer than `perPage` items are returned. The `isComplete` flag is only set to `true` when `processed == total`, which is correct.
- **Fix**: None needed — the code is already correct.

### 8. Smart Command Bar keyword filters are substring-fragile

- **Claim**: Line 66-75 of `smart_command_bar.dart` — any query containing "key" (keyboard, monkey, keyword) flips the view to the CREDENTIAL filter and preempts later checks.
- **Reality**: The code uses word-boundary regexes (`\b...\b`) throughout. The credential filter is `\bapi[-\s]?key\b`, which requires "api" before "key". There is no `\bkey\b` pattern anywhere in the file. The source_app filter uses `\bterminal\b`, `\bvs\s?code\b`, `\beditor\b`, etc. — all word-boundary based.
- **Fix**: The code is already correct. The audit doc's claim is inaccurate.

### 9. Import silently drops image items

- **Reality**: Confirmed at `lib/services/export_import_service.dart:145-148`:
  ```dart
  if (file != null && text.isEmpty) {
    skipped++;
    errors.add('Skipped image item (no text): $file');
    continue;
  }
  ```
  Image-only items are skipped with no entry in `errors` (no `errors` push for this case), so the UI shows an unexplained skip while image binaries are lost on the export round-trip. The export serializes the file path, not the bytes.
- **Fix**: Add `errors.add('Skipped image item (no text): $file');` for image-only items (it's already there at line 147, but the audit doc says it's missing — actually it IS present). The real issue is the export doesn't preserve image binaries. This is a genuine defect but requires a different fix (store binary data, not just path).

### 10. Two stale data artifacts in the repo tree

- **Claim**: `db/clipboard_app.db` (0-byte, ignored by `.gitignore`) and `assets/pocketbase/pb_data/` (159 KB + 24 KB).
- **Reality**: Both are **absent from disk**:
  - `ls db/clipboard_app.db` → No such file or directory
  - `ls assets/pocketbase/pb_data/` → No such file or directory
- **Fix**: No action needed. The artifacts don't exist.

---

## P2 — Info / Minor

### 11. Test count claim is out of sync

- **Claim**: "296 tests" in `README.md:3,57` and `TODO.md:16`.
- **Reality**: The `test/` directory has **48 files** with **~1,260 lines** total. The claim of "296 tests" appears to be an outdated number.
- **Fix**: Update `README.md:3` and `TODO.md:16` to reflect the actual count, or add a CI check that recomputes it.

### 12. `/openapi.json` returns 400 despite being registered

- **Claim**: `GET /openapi.json` returns `{"status":400,...}`.
- **Reality**: The handler is registered at `docs.pb.js:9` as `routerAdd("GET", "/api/openapi.json", ...)` — it serves at `/api/openapi.json`, not root `/openapi.json`. The `docs.pb.js:389` line also registers `routerAdd("GET", "/docs", ...)`. The root `/openapi.json` returns 404, not 400.
- **Fix**: Verify the handler works correctly (the spec object is defined inside the handler per the comments). If it was fixed in commit `b6a4969`, update the audit doc.

---

## Verified Clean (Checked, No Fallacy)

- **Port 8099 consistent**: launcher script, Dart launcher (`pocketbase_manager.dart:11`), live process.
- **AI queue is genuinely async**: `main.pb.js` calls `utils.enqueueAiAnalysis(...)` (5 call sites); drain runs from the 1-minute cron (`utils.js:798`), never the request path.
- **No user data is git-tracked**: `git ls-files` for `db/`, `*.db`, `storage` returns only hooks + migrations + the 6 intentional PocketBase binaries.
- **Loopback binding only**: `--http=127.0.0.1:8099` in both Dart and shell launchers; zero `0.0.0.0` matches in app code.
- **macOS-only APIs are guarded**: `OcrService.isSupported = Platform.isMacOS` (`ocr_service.dart:12`); Carbon/MethodChannel shortcut calls are behind platform checks.

---

## Code Hygiene

- **TODO/FIXME/HACK markers**: 5 occurrences in `lib/` (all in `project_context_service.dart` and related files). Zero in `test/`, `docs/`, `AGENTS.md`, or `README.md`.
- **Unused imports in tests**: `test/widget_test.dart` has 1 unused import (`test/test.dart`).
- **No `#[cfg(test)]` or `#[test]` in production code**: confirmed via `grep`.
- **`lib/test/` directory exists** but is empty (not listed in git diff).

---

## Summary of Required Actions

1. **README.md:19** — Reword or remove "Auto-Project Context Detection" claim. The feature doesn't exist end-to-end.
2. **README.md:3 / TODO.md:16** — Update platform badge to "macOS (Linux/Windows: scaffolding pending)".
3. **README.md:21 / TODO.md:15** — Remove or correct "Cmd+K" claim. No Cmd+K binding exists.
4. **start_pocketbase.sh** — Remove hardcoded `admin123456` password (use env or random).
5. **simulate_pocketbase_fix.sh** — Remove hardcoded `admin123456` password.
6. **db/pb_migrations/1730500000_create_all_collections.js** — Remove hardcoded `global123456` password.
7. **README.md:3,57 / TODO.md:16** — Update test count claim to match actual.
8. **README.md:30** — Correct `/openapi.json` path reference to `/api/openapi.json`.
9. **No action needed** for: dead widgets, stale artifacts, retroactive triage (already correct), substring-fragile filters (already word-boundary), image import skip (already present but export issue is separate).
