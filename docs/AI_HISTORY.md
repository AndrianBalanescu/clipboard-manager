# AI history backfill and optional vision

## User controls

Settings → AI now includes **History backfill** and **Vision (opt-in)**.

- Start backfill confirms that historical clipboard content will be sent to the configured AI endpoint, with potential provider charges.
- The server snapshots up to 500 old unanalyzed records per run (API hard cap 2000; scan window 5000). Run again for another batch.
- Triage-only and embedding-only records are not considered LLM-analyzed. Records containing an enabled prompt's result are excluded, and checked again before processing.
- Progress persists in `app_settings.ai_backfill_state`. Settings polls while running; closing Settings does not cancel the job. PocketBase must remain running.
- The minute cron processes a bounded historical batch after the normal capture queue. Cancellation drops pending historical work, not the normal queue; an in-flight request may finish.
- Completed, failed, skipped, pending and last-error/skip information are exposed by the server. Failures have bounded retries.

## Vision

Vision is disabled by default. Explicitly save `ai_vision_enabled` and a nonempty `ai_vision_model` available on the same configured endpoint as text analysis. No model is installed or selected automatically.

PNG, JPEG, WebP and GIF files are accepted by the server, with a 10 MiB raw-file limit. Endpoint/model support can be narrower. OpenAI-compatible requests use image_url data URLs; native generate requests include an images array. With vision disabled, no image pixels are sent; previously saved OCR/text may still be analyzed. Image-only items without an eligible vision request are skipped with a reason. OCR implementation is unchanged.

Analysis merges results into the existing AI object to preserve unrelated triage/embedding metadata. Backfill is not a backup or a database migration.

## API

Superuser authentication is required for all three endpoints:

- `POST /api/ai/backfill` — start; optional JSON `max` (bounded by the server).
- `GET /api/ai/backfill` — persisted progress, without internal ID list.
- `POST /api/ai/backfill/cancel` — stop pending historical work.

Updated hooks must be loaded by PocketBase; rebuilding Dart alone does not update an already-running hook runtime. A 404 in Settings reports this explicitly.

## Verification in this session

- Targeted Dart analysis passed and a native debug build succeeded.
- Real isolated PocketBase, separate port/data directory: unauthenticated access returned 401; authenticated status returned 200; selection included triage-only records and excluded analyzed records; repeated active start was idempotent; cancel cleared pending work.
- Actual minute cron processed an uploaded PNG with vision off: total=1, skipped=1, pending=0, running=false, with an explicit skip reason.
- Successful vision inference against a configured vision model and the live user-history backfill have NOT been exercised. Production database, model selection and vision opt-in were not modified.
