# ClipboardApp Audit — Fallacies & Defects (2026-09-20)

> **STATUS UPDATE (2026-09-21) — verified against `main` @ `b6a4969`.** Three findings below are now FIXED and must no longer be read as live:
> - **P0 #1** ("Project Context Detection" dead code) — FIXED: `lib/services/clipboard_service.dart` imports `project_context_service.dart`; README reworded to `ai._triage.project`.
> - **#13** (`/openapi.json` returns 400) — FIXED in `b6a4969`. Root `/openapi.json` now 404; the live spec is at `/api/openapi.json` (200). README corrected accordingly.
> - **#4** (hardcoded creds in `pocketbase_manager.dart`) — no longer matches. Creds remain only in `db/pb_migrations/1730500000_create_all_collections.js` and `simulate_pocketbase_fix.sh`.
>
> Also fixed since: README platform badge now reads "macOS (Linux/Windows: scaffolding pending)"; "Cmd+K" removed; `start_pocketbase.sh` now references the existing `1730500000_create_all_collections.js`.

Scope: README.md, TODO.md, AGENTS.md, db/pb_hooks/, db/pb_migrations/, lib/, scripts, pubspec.yaml.
Method: 4-auditor swarm (docs, backend, frontend, security) + coordinator spot-checks. Every finding below was re-verified in source before inclusion.

## P0 — Doc claims that are flatly false

### 1. "Auto-Project Context Detection" does not exist in the app
- **Claim**: `README.md:19` — "Detects Git repository root paths (`git_root`), active branch, and relative file paths on copy, tagging items with contextual project metadata." Repeated in `TODO.md:13` and the `README.md:44` architecture diagram ("ProjectContextService (Git Root & Branch Detection)").
- **Reality**:
  - `lib/services/project_context_service.dart` is imported by **zero** files in `lib/` — it is dead code, referenced only by `test/project_context_service_test.dart`.
  - The service itself does not do what the README says: `inferProject()` (:13–38) only regex-matches file paths and `git clone/checkout` strings inside pasted text. `git_root` / `activeBranch` / `currentBranch` do not exist anywhere in `lib/` (0 grep hits). No clipboard collection field stores project metadata (no `project` field in any migration).
  - The copy path (`clipboard_service.dart` `_triageAndTag()`) never calls it.
- **Live integration proof** (2026-09-20, against the running instance at 127.0.0.1:8099): `POST /api/clipboard` with `{"content":"copied from ~/Projects/flomaster/crates/core/src/main.rs while on branch feature/auth","source_app":"Terminal"}` → record created; fetched it back and the schema has **no** project/git/branch/context field (collection fields: `id, json, text, file, created_at, updated_at, copied_at, tags, ai_tags, custom_prompts, ai, tags_relation, group, user`). The advertised "tagging items with contextual project metadata" is observably absent end-to-end.
- **Fix**: either wire the service into the save path and persist a `project` field, or delete the claim + dead file.

### 2. `start_pocketbase.sh` points at a migration that does not exist
- **Claim**: `start_pocketbase.sh:26` — "Change these in db/pb_migrations/1730500001_create_superuser.js".
- **Reality**: `db/pb_migrations/` contains 7 migrations; **no** `1730500001_*` file exists (verified with `ls`). The superuser is actually created by the CLI call at `start_pocketbase.sh:40` (`pocketbase superuser create ...`).
- **Fix**: delete the false pointer or add the migration.

### 3. "macOS, Linux, Windows" badge on an app that only builds for macOS
- **Claim**: `README.md:3` — "296 tests · Flutter + PocketBase (:8099) · macOS, Linux, Windows"; `README.md:41` diagram — "Flutter Client (macOS / Linux / Windows)".
- **Reality**: only `macos/` exists. `linux/` and `windows/` are absent (`ls`: No such file). The README's own roadmap (§ "Platform Scaffolding") and `AGENTS.md:19` admit the folders must still be created. Shipping a three-platform badge one line above "run flutter create" is self-contradictory.
- Note: the 6 platform PocketBase binaries (incl. `pocketbase_linux_*` / `pocketbase_windows_*`) **do** exist on disk and are git-tracked, so `AGENTS.md:19` "binaries bundled" is accurate. The fallacy is the client-side platform claim.
- **Fix**: badge should read "macOS (Linux/Windows: code paths exist, scaffolding pending)".

### 3a. "Smart Command Bar (Cmd+K)" — no Cmd+K binding exists
- **Claim**: `README.md:21` and `TODO.md:15` — "Smart Command Bar (`Cmd+K`): Quick fuzzy launcher for filtering by app source, triage category, data type...".
- **Reality**:
  - `grep keyK|KeyK` across `lib/` and `macos/` = **0 hits**. The only in-window shortcuts are ⌘, (Preferences, `home_screen.dart:102-104`) and Esc (`home_screen.dart:105-109`); global shortcuts are ⌘V/⌘1–9 paste profiles (`shortcut_service.dart:188-214`). No Cmd+K anywhere.
  - It is not a fuzzy launcher: `smart_command_bar.dart:6-14` self-describes as "natural language batch operations" ("show code", "from terminal"). It is opened only from the quick-actions menu ("smart" case, `home_screen.dart:749-751`).
- **Fix**: add the actual hotkey binding and rename the feature honestly, or remove "Cmd+K" / "fuzzy launcher" from the docs.

## P1 — Real defects surfaced by the audit

### 4. Hardcoded superuser credentials in 4 committed places
- `lib/services/pocketbase_manager.dart:12–13` (`admin@clipboard.local` / `admin123456`)
- `start_pocketbase.sh:25,40` and `simulate_pocketbase_fix.sh:8` (same pair in JSON login)
- `db/pb_migrations/1730500000_create_all_collections.js:13–21` (second account `global@clipboard.local` / `global123456`) and `:287` (env fallback to the admin email)
- Mitigated by loopback-only binding (`pocketbase_manager.dart:554` `--http=127.0.0.1:8099`), but any local process can take full superuser control with shipped passwords. The `PB_SUPERUSER_EMAIL` env override exists but there is no password override path in the Dart launcher.
- **Fix**: random per-install password generated on first boot, stored in app data; remove from scripts.

### 5. Clipboard API requires no authentication
- **Verified live** (2026-09-20, 127.0.0.1:8099):
  - `GET /api/collections/clipboard/records?perPage=1` **without any token** → returns 500 real items (verified against the homelab instance).
  - `POST /api/collections/clipboard/records` **without any token** → record created (`dt3rdwhvmscmcdb`), deleted after probe.
  - `POST /api/clipboard` (custom hook, `main.pb.js:87`) **without any token** → `{"id":"haf5frvnw3ek3ko","status":"created"}`, deleted after probe.
- The PocketBase collection `clipboard` has **no** `authRule` restricting list/create/delete. The `routerAdd` handlers in `main.pb.js` check no auth. The app authenticates as superuser for its own calls, but the API itself is open to any local process.
- **Impact**: any process on the machine (including a compromised web view, a browser extension running a local helper, or another app) can read all clipboard history, inject fake items, or delete records. Loopback binding (`127.0.0.1:8099`) limits the blast radius to local processes but does not provide authentication.
- **Fix**: add `authRule` to the `clipboard` collection (e.g. `{"@request.auth.id != null"}`) or enforce auth in the `routerAdd` handlers.

### 6. Eight dead widget files ship in `lib/widgets/`
Zero imports in `lib/` and zero references in `test/` (verified per file):
`top_toolbar.dart`, `tag_chip.dart`, `clipboard_content_preview.dart`, `prompt_editor.dart`, `custom_prompt_display.dart`, `json_field_editor.dart`, `label_and_rate_section.dart`, `ai_tags_section.dart`.
(`search_bar.dart` is referenced only by a `ValueKey` string inside the already-dead `top_toolbar.dart` — effectively dead too.)
**Fix**: delete them; they bloat the package and confuse future readers.

### 7. "Retroactive Triage" only sweeps page 1 and still reports success
- `lib/services/retroactive_triage_service.dart:40` — `getClipboardItems(perPage: 1000)` with default `page: 1` (`pocketbase_service.dart:55`). Items 1001+ are silently never triaged, yet `SweepProgress(..., isComplete: true)` is yielded.
- Advertised as a bulk tool in `README.md:20` / `TODO.md:14`.
- **Fix**: loop pages until fewer than `perPage` returned.

### 8. Smart Command Bar keyword filters are substring-fragile
- `lib/screens/smart_command_bar.dart:66–75` — any query containing "key" (keyboard, monkey, keyword) flips the view to the CREDENTIAL filter and preempts later checks in the if/else-if chain.
- Two different "reset" paths: the header button (:121–123) clears triage+source-app only, while the text input "clear/reset" (:56–62) also clears tag + content type.
- Source-app mapping is ad-hoc: `'vs code'/'cursor'/'xcode' → 'code'` relies on substring luck against NSWorkspace names (`"Visual Studio Code"` contains "code"); `"iTerm2"`, `"Safari"`, etc. have no mapping and silently match nothing.
- **Fix**: word-boundary matching, canonical app-name table, one reset path.

### 9. Import silently drops image items
- `lib/services/export_import_service.dart:147–151` — image-only items are `skipped++` with no entry in `errors`, so the UI shows an unexplained skip while image binaries are lost on the export round-trip (export serializes the file path, not the bytes).

### 10. Two stale data artifacts in the repo tree
- `db/clipboard_app.db` — 0-byte file, ignored by `*.db` in `.gitignore`, leftover from an abandoned SQLite design.
- `assets/pocketbase/pb_data/` — a second PocketBase data dir (159 KB `data.db` + 24 KB `auxiliary.db`) that nothing reads; the live dirs are `db/pb_data` (dev script) and `~/Library/Application Support/com.example.clipboardManager/db/pb_data` (app). Three candidate data dirs is a trap for anyone debugging "which DB am I editing?"
- **Fix**: delete both.

## Info / minor

### 11. `db/pocketbase.log` (6 MB) sits in the repo tree
Untracked (`*.log` gitignored) but accumulates in the working copy from `run_dev.sh`. Fine, but consider redirecting to the app-support dir.

### 12. Test count claim is currently accurate
"297 tests" (`README.md:3,57`, `TODO.md:16`) matches `grep -rhoE '^\s*(test|testWidgets|testAsync)\s*\(' test/` = **297** across 48 files. Not a fallacy today — but it is a manually-synced number that will rot on the next commit. Add a CI check that recomputes it.

### 13. `/openapi.json` returns 400 despite being registered
`README.md:30` claims "Interactive OpenAPI 3.1 schema and Scalar docs served directly at `http://127.0.0.1:8099/docs` and `/openapi.json`." The `/docs` route works (200), but `GET /openapi.json` returns `{"status":400,"message":"Something went wrong while processing your request."}` on the live instance. The handler is registered at `docs.pb.js:275` (`routerAdd("GET", "/openapi.json", ...)`), so the spec object itself is likely throwing during serialization. This breaks the Scalar UI (which fetches `/openapi.json` client-side) and any external tooling that consumes the spec. **Fix**: add try/catch around `JSON.parse(JSON.stringify(openApiSpec))` and log the error; verify the spec object has no circular refs or undefined values.

## Verified clean (checked, no fallacy)

- **Port 8099 consistent everywhere** that matters: launcher script, Dart launcher (`pocketbase_manager.dart:11`), live process (`lsof`), hooks docs. Only stale mention: `docs/research/archive/2026-07-18-...md:30` ("port 8090") — archived research, acceptable.
- **AI queue is genuinely async** now: `main.pb.js` calls `utils.enqueueAiAnalysis(...)` (5 call sites); drain runs from the 1-minute cron (`utils.js:798`), never the request path. This matches memory and fixes the 2026-09-02 audit's P0 (sync AI blocking Goja).
- **No user data is git-tracked**: `git ls-files` for `db/`, `*.db`, `storage` returns only hooks + migrations + the 6 intentional PocketBase binaries (listed in `pubspec.yaml:54–60`). The screenshot under `db/pb_data/storage/` is untracked/ignored.
- **Loopback binding only**: `--http=127.0.0.1:8099` in both Dart and shell launchers; zero `0.0.0.0` matches in app code (the unrelated `pgrep` hit on port 8096 is a separate process outside this repo).
- **macOS-only APIs are guarded**: `OcrService.isSupported = Platform.isMacOS` (`ocr_service.dart:12`); every Carbon/MethodChannel shortcut call is behind platform checks (`shortcut_service.dart:91,188,285,326`); pasteboard channel catches `MissingPluginException` (`clipboard_service.dart:23–45`).
- **`/docs` endpoint is live** (HTTP 200 on the running instance), but `/openapi.json` returns **400 Bad Request** despite being registered at `docs.pb.js:275` — see Finding 13.
- **`app_settings` collection rules are deny-by-default** (all empty in `1733780000_add_app_settings.js:11–15`), so the plaintext AI key in local SQLite is hook/superuser-only readable.
