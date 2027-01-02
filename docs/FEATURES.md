# Features & Capabilities — ClipboardApp

Comprehensive, accurate inventory of all implemented and verified features in this project.

---

## 1. Core Capture & Management

| Feature | Description |
|---|---|
| **Automatic Clipboard Capture** | Background watcher on macOS (Carbon/NSPasteboard polling) capturing text and images in real-time. |
| **Image Capture & OCR** | Images saved to PocketBase; `ocr_service.dart` uses macOS Vision framework (`VNRecognizeTextRequest`) via MethodChannel for in-app OCR. |
| **Full-Text Search** | Live search across entire clipboard history via PocketBase filter expressions. |
| **Infinite Scroll** | Lazy pagination on the history grid for large datasets. |
| **Batch Selection & Operations** | Multi-select mode in `ClipboardProvider` with batch delete, batch tag, and select-all. |
| **Edit & Delete** | Inline editing, quality score badges, safe delete with suppression flag (prevents re-ingestion). |
| **Tags & Organization** | Create, assign, filter by custom colored tags. |
| **Favorites / Pinned** | Pin items to top with star indicator. |
| **Export / Import** | JSON backup and restore of all clipboard items via Settings UI. |
| **Retention Policy** | Configurable auto-pruning of items older than N days (stored in PocketBase `app_settings`). |
| **History Limit** | Bounded in-memory ring (default 500 items) configurable in PocketBase `app_settings`. |

---

## 2. Smart Content Previews & Detection

| Feature | Description |
|---|---|
| **Smart Content Preview** | Automatic detection and rendering of: |
|  | • **URLs** with live favicon and OpenGraph metadata (`url_metadata_service.dart`) |
|  | • **Code blocks** with syntax highlighting (highlight package) |
|  | • **JSON** with formatted tree viewer and collapsible nodes (`json_viewer.dart`) |
|  | • **Email addresses** |
|  | • **Images** with JPEG-converted previews and byte savings stats (`ImageConverter`) |

---

## 3. Developer Productivity & In-Process Transforms

| Feature | Description |
|---|---|
| **JSON → TypeScript** | Generates typed `interface` definitions from any JSON snippet. |
| **JSON → Dart** | Generates `class` with `fromJson` / `toJson` factory methods. |
| **JSON → SQL** | Generates `CREATE TABLE` schema with inferred types. |
| **cURL → JS Fetch** | Converts cURL command to `fetch()` with headers, body, and method. |
| **cURL → Python Requests** | Converts cURL command to `requests.request()` snippet. |
| **JWT Decoder** | Decodes and pretty-prints JWT payload (header + claims). |
| **Unix Timestamp Parser** | Converts Unix epoch to human-readable and relative dates. |
| **Secret Redaction Shield** | Regex-based detection and masking of: OpenAI keys (`sk-...`), GitHub PATs (`ghp_...`), AWS Access Keys (`AKIA...`), Slack tokens, Bearer tokens, RSA/SSH private keys. One-click copy of clean version. |
| **Quick Action Stripper** | Detects and strips shell command prefixes, prompt fragments, and common boilerplate from copied code. |

All transforms run **< 2ms in-process** (pure Dart, no network, no native calls).

The Dev Tools button (✨ on a card) is offered only when a transform actually
applies to the clip: JSON, cURL, a decodable JWT, an epoch timestamp, or a
detectable secret. Plain prose hides it, and the dialog lists only the tabs that
apply to the current content.

---

## 4. Smart Triage & Context Awareness

| Feature | Description |
|---|---|
| **Tier 0 Deterministic Triage** | Real-time (<0.1ms) heuristic classifier. Categories: `CODE`, `URL`, `DATA`, `CREDENTIAL`, `TRANSIENT`, `PROSE`, `MISC`. |
| **Source App Detection** | Reads macOS `source_app` metadata on copy to bias classification (Terminal → CODE, Chrome → PROSE, VS Code → CODE). |
| **Project Context Inference** | Infers project name from file paths and `git clone/checkout` commands in clipboard text; stores in `ai._triage.project`. |
| **Retroactive Triage** | Batch re-triage tool for older unclassified items with real-time UI progress bar. |
| **Smart Command Bar** | Natural-language batch filtering dialog ("show code", "from terminal") for triage category, source app, and content type. |

---

## 5. History Clustering & Cleanup

| Feature | Description |
|---|---|
| **Iterative Edit Clustering** | Groups rapid successive edits (Jaccard / Levenshtein similarity) and keeps only the final version. |
| **Transient Cleaner** | Detects and purges OTP codes, short numeric sequences, and short-lived snippets. |
| **Safe Review Wizard** | Non-destructive pre-execution diff preview before any deletion. |
| **Deduplication** | Automatic exact-match and normalized-text deduplication on capture (`RecentContentRing`). |

---

## 6. AI & Semantic Search

| Feature | Description |
|---|---|
| **Semantic Vector Search** | 1536-d `text-embedding-3-small` embeddings stored in `ai._embedding`. |
| **Hybrid Search** | Combines full-text with vector similarity + reranking (`rerank_service.dart`). |
| **AI-Powered Analysis** | Asynchronous background queue (PocketBase cron) for auto-tagging, summaries, and action recommendations. Fully decoupled from copy path (0ms added latency). |
| **Live AI Diagnostics** | Settings panel with real-time connection test, embedding test, and reranker test with latency reporting. |
| **Custom Prompts** | Fully user-editable AI analysis prompts. |
| **Ollama / OpenRouter Support** | Local or cloud AI backends configurable in Settings. |

---

## 7. Backend & API

| Feature | Description |
|---|---|
| **Embedded PocketBase** | Go binary auto-managed by app, runs on port `8099`. Zero external setup. |
| **REST API** | `POST /api/clipboard` (JSON, plain text, multipart image). |
| **Realtime SSE** | Live updates pushed to Flutter client via PocketBase realtime subscriptions. |
| **OpenAPI 3.1 + Scalar Docs** | Interactive API reference at `http://127.0.0.1:8099/docs`. |
| **Background AI Queue** | Asynchronous `ai_queue` in `app_settings` drained by 1-minute cron with 3-retry cap. |
| **Async Pruning** | O(1) record count check + sorted deletion by `created_at` in same cron cycle. |
| **Cross-Platform Binary Bundling** | PocketBase binaries bundled for macOS, Linux, Windows. |

---

## 8. UI / UX

| Feature | Description |
|---|---|
| **Grid View** | Masonry layout showing 3+ rows on laptop screens. |
| **Dark / Light Theme** | Full Material 3 theme support. |
| **Keyboard-First** | Global hotkey for show/hide, Escape to dismiss, ⌘, for preferences. |
| **Statistics Dashboard** | Usage stats, top apps, content type breakdown. |
| **Snippets Screen** | Reusable snippet templates with categories and keyboard shortcuts. |
| **TODO List** | Dedicated `todos` collection fed from clips (card tag menu, item detail bar, multi-select bar, Library → Todos). Each task snapshots the clip content, so history prunes cannot delete it. Sections: Overdue / Today / Upcoming / No date / Done. Checkbox cycles open → doing → done; drag to reorder; optional due date and priority. |
| **Card quick actions** | The tag icon on a card opens tags **plus** Add to TODO and Save as Snippet, so a clip can be filed without opening it. The multi-select bar has a TODO button that converts every selected clip into a task (textless clips are skipped and reported). |
| **Paste Stack** | LIFO/FIFO sequential paste workflow. |
| **Window Management** | `window_manager` package for native macOS menu bar window behavior. |
| **OCR Section** | Rendered inline on image items when Vision OCR succeeds. |

---

## 9. Testing

| Feature | Description |
|---|---|
| **Full Test Suite** | Unit tests (models, services, transforms) + widget tests (cards, screens, providers). Run `flutter test` to verify. |
| **Test Coverage Areas** | Clipboard item model, tag model, AI triage, code transform, secret redaction, history clustering, project context, quick actions, smart command bar, provider performance, home screen, snippet model, OCR section, metadata refresh, tag seeding race. |
| **Test Coverage Areas (cont.)** | Todo model (section derivation, status cycle, copyWith), TodoProvider (create, status cycle with rollback, reorder, delete restore), Todos screen widget tests, dangling `clip_id` retry contract. |
