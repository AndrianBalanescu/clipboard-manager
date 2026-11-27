# Diagnostics & Observability

App-wide observability for ClipboardApp: outbound network traffic, application
logs, runtime statistics — and the events that happen **inside PocketBase
hooks**, all visible from inside the app instead of only in a terminal.

Open it from the **bottom-left bar** (`Stats · Net · Logs`) in the dock window
and in the Settings window sidebar.

## Where the code lives

| Piece | File |
| --- | --- |
| Buffer, stats, global error hooks, server-log ingestion | `lib/services/diagnostics_service.dart` |
| Bottom-left bar + panel UI (3 tabs) | `lib/widgets/diagnostics_panel.dart` |
| Hook-log mirror (backfill + realtime) | `lib/services/server_log_sync.dart` |
| PocketBase `app_logs` read/subscribe | `lib/services/pocketbase_service.dart` (`getAppLogs`, `subscribeAppLogs`) |
| Hook-side event writer | `db/pb_hooks/utils.js` (`logServerEvent`) |
| `app_logs` schema | `db/pb_migrations/1735100000_create_app_logs_collection.js` |
| Model endpoint probing + fetch errors | `lib/services/agent_discovery_service.dart` |
| One-shot model test (shared by Test buttons) | `lib/services/ai_endpoint_service.dart` |

## Tabs

- **Stats** — uptime, requests, failures, success rate, avg latency, in-flight
  count, log entries, error count, status-code and top-host breakdowns, plus a
  **clipboard** group (clips, copy events, favorites, AI-analyzed, tags, stored
  text, content-type breakdown). The clipboard group renders only where a
  `ClipboardProvider` is available and silently disappears otherwise.
- **Network** — every tracked exchange: method, URL, status, latency, response
  size, and a redacted request/response snippet; filterable to failures only.
- **Logs** — `debug/info/warn/error` records from the app **and** from
  PocketBase hooks (tagged `pb/<tag>`), filterable by level, each expandable to
  show the detail/error field.

## Scope and lifetime

- Buffers are **in-memory only** (400 network entries, 800 log entries, 2000
  ingested server-log ids) and reset when the app restarts.
- The dock window and the Settings window run in **separate engine isolates**,
  each with its own buffer and its own `ServerLogSync`.
- Secrets are redacted (`SecretRedactionService`) on write for both client and
  server records.

## What is tracked today

| Surface | Kind |
| --- | --- |
| Model fetch (`/v1/models`, Ollama `/api/tags`), per-model/connection test | real |
| Embedding + reranker test and rerank calls | real |
| PocketBase `app_settings` / `ai_models` / `app_logs` reads and writes (SDK) | real (task) |
| Agent-discovery probes (Ollama, LM Studio, OmniRoute, vLLM, LocalAI) | **soft** |
| URL metadata prefetch for copied links | real |
| Jev triage classification | real |
| Embedding calls (semantic search + Ollama native) | real |
| Clipboard image upload, file download, OCR image fetch | real |

Every raw `http` call in `lib/` goes through `trackRequest`/`trackTask` — there
are no untracked exchanges left.

**Soft** exchanges are expected to fail when the target simply isn't running:
they appear in the Network tab (grey `probe` chip) but never increment the
failure counter, never write an error log, and are excluded from the
"Failures" filter. Everything else counts, so a red `Net` badge always means a
real problem.

## Capturing a new client-side operation

```dart
// Raw HTTP exchange: status, latency, bytes, failure, in-flight counter.
await DiagnosticsService.instance.trackRequest(
  'POST',
  uri,
  note: 'what this call is for',
  send: () => http.post(uri, headers: headers, body: body),
  timeout: const Duration(seconds: 12),
  // soft: true  -> record it, but treat "not running" as normal (probes)
);

// Non-HTTP work (PocketBase SDK calls, service helpers).
final value = await DiagnosticsService.instance.trackTask('label', () async => ...);
```

Both rethrow, so existing error handling keeps working. Logging is
`DiagnosticsService.instance.info/warn/error(tag, message, error: ...)`; only
`warn`/`error` are mirrored to the console (debug/info would flood `flutter run`).

`FlutterError.onError` and `PlatformDispatcher.onError` are installed in
`main()`, so framework errors and uncaught async errors land in the Logs tab.

## Server-side (PocketBase hook) logs

Pipeline:

1. A hook calls `logServerEvent(level, tag, message, details)` → a record in the
   `app_logs` collection. The writer never throws and never logs secrets; if the
   collection is missing it degrades to the PocketBase console.
2. `ServerLogSync.start()` backfills the 100 newest records, then keeps a
   realtime subscription open for new ones.
3. `DiagnosticsService.ingestServerLog()` maps them into the Logs tab with the
   `pb/<tag>` prefix, deduplicated by record id (backfill and realtime overlap
   cannot double-count).

Hook coverage today: every outbound chat-completion (success with latency, HTTP
errors, 429 rate limits, transport errors, unparseable responses), the
"analysis failed after all attempts" summary, **both silent skip paths**
("no API key", "AI config unavailable"), embedding request failures, and
custom-prompt failures.

### Caveat — the collection must exist first

`app_logs` is created by migration `1735100000`. PocketBase only applies it the
next time **it** starts with the updated `db/pb_migrations` — which the app does
when *it* launches PocketBase. If another instance (e.g. a production
ClipboardManager.app) already owns port `8099`, the dev app connects to that
instance instead and `getAppLogs` fails gracefully (a `debug`-level record, no
error banner). Restart the PocketBase instance that owns `:8099` after pulling
this change to activate server-side logs.

Known limitation: the app starts PocketBase with `ProcessStartMode.detached`,
so the hook **console output** cannot be piped into the app — `app_logs` is the
supported channel.

## Related AI settings surfaces

- **Fetch Models** reports every outcome: spinner while running, a success
  banner (`N models from URL (source) in Xms`), or the exact failure (attempted
  URL + `HTTP <status>` body snippet / transport error). Failures never wipe an
  already-loaded model list, and payloads > 500 KB decode in a background
  isolate.
- **Model picker** is a searchable, virtualized dialog (Favorites → Recently
  used → All) with capability badges (text/vision/audio/video/image/embed/
  reasoning/tools), a per-row ⚡ test and a ⭐ favorite — built for gateways that
  expose thousands of models.
- **cURL import** parses a pasted `curl` command into base URL, bearer token and
  model.

## Validation

```sh
dart analyze lib test          # clean: zero issues
flutter test                   # includes the diagnostics suites below
```

- `test/diagnostics_service_test.dart` — logging, request/task tracking, failure
  accounting, breakdowns.
- `test/model_picker_scale_test.dart` — 5,000-model picker stays lazy and scrolls.
- `test/server_log_sync_test.dart` — ingestion mapping, dedupe, redaction,
  backfill ordering, realtime, resilient backfill.
- `test/curl_parser_test.dart`, `test/model_capabilities_test.dart`.
- `test/app_logs_integration_test.dart` — boots a **real PocketBase** in a
  temp dir with the project migrations + hooks, then verifies the whole
  server-side pipeline: `app_logs` created, SDK read and field mapping
  (`created_at`, `level`, `tag`, ...), ingestion into the `pb/` log buffer and
  the realtime subscription delivering a newly created record. It also fails
  if a hook file stops loading (the server never becomes healthy). Skips
  itself when the bundled PocketBase binary is unavailable.

Server-side path was verified end-to-end against a scratch PocketBase: create a
clipboard record with `ai_base_url` pointed at a dead port → the
`aiQueueDrain` cron produced real `app_logs` records for the connection error
and the final failure summary.

## Persistence & provider endpoint rules (added 2026-10-10)

Two root causes behind "settings don't save / provider keeps reverting":

- **Superuser credential drift.** `superuser create` (old code) left an existing
  account's password untouched, so `.pb_admin_pass` and the live account could
  drift apart → every read/write failed with `Failed to authenticate` and nothing
  persisted. Now `superuser upsert` runs on every start (creates or resets), and
  `PocketBaseService` retries auth on 401/403 (`_withAuth`) + exposes
  `reconnect()` for the self-heal loop in `main.dart`.
- **Preset providers own their endpoint.** A stale custom `ai_base_url`
  (e.g. `http://homelab:20590/v1` saved for a custom gateway) used to win over
  the active provider's endpoint in both Dart (`effectiveBaseUrl`) and the
  PocketBase hooks (`getAiConfig`). Presets (`ollama`, `lmstudio`, `omniroute`,
  `vllm`, `openai`, `openrouter`) now always resolve to their own endpoint;
  only `custom` uses the stored base URL.
- `app_settings` writes self-heal duplicates (dedupe on write, `-created` sort
  so the newest row wins) — old databases missing the unique index are covered.

