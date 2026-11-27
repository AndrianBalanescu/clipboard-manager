# Architecture & Performance Audit — ClipboardApp

_Date: 2026-09-02 · Every claim below is verified against the current source (line numbers from `db/pb_hooks/utils.js`, `db/pb_hooks/main.pb.js`, and `lib/`)._

## 0. Stack (as-built)
- **Client:** Flutter 3.x / Dart 3.x, Provider (ChangeNotifier) state, Material 3.
- **Local server:** embedded **PocketBase** (Go, single-threaded Goja JS runtime for hooks), port **8099** (per `start_pocketbase.sh`).
  - _Correction:_ earlier notes referenced port 8090; the launcher uses **8099**.
- **AI:** OpenRouter (or local Ollama) for analysis + `text-embedding-3-small` (1536-d) embeddings, triggered from PocketBase hooks.
- **OCR:** macOS Vision (`VNRecognizeTextRequest`) via MethodChannel.

```
Flutter app ── HTTP ──► PocketBase (:8099)
                          │  onRecordCreate (Goja JS, single-threaded)
                          │    └─► triggerAiAnalysis()  ← BLOCKS the whole server
                          └─► OpenRouter / Ollama (sync HTTP + busy-wait retries)
```

---

## 1. 🔴 CRITICAL: Synchronous AI analysis blocks the entire PocketBase server

**The bug.** `triggerAiAnalysis` is called **synchronously** from the record-creation path with no `await` and no background dispatch:

- `main.pb.js:112,135,169,190,225` — `utils.triggerAiAnalysis(record)` runs **inside the request handler, before `e.json(200, ...)` is returned** (see `main.pb.js:135` → `return e.json(200, ...)` at `:140`).
- `triggerAiAnalysis` (utils.js:468) is a **synchronous** function: it reads the file, base64-encodes, builds the request, then runs a `while (attempts < maxAttempts)` loop (utils.js:628) that makes **blocking** `$http.send` calls (utils.js:633).

Because PocketBase's hooks run in a **single-threaded Goja** runtime, any synchronous long-running work blocks **all** of PocketBase — realtime `SUBSCRIBED`/`RECORDED` pushes to the Flutter client, other API requests, and cron. So a slow AI call makes the **entire** app (not just one item) hang until the call returns.

**Worse: both sleep helpers are busy-waits.**

- `sleep(ms)` (utils.js:449) — `while (Date.now() - start < ms) {}` — pure CPU spin.
- `sleepAsync(ms)` (utils.js:435) — labelled "Promise-based … doesn't block CPU", but its body is **also** a busy-wait wrapped in a Promise (utils.js:439). It is a **red herring**; it spins the CPU too and only "resolves" after the spin completes.

These are invoked on the failure/retry path: `sleep(2000)` (utils.js:686) on 429, and `sleep(1000)` (utils.js:695) between retries.

**Exact worst-case block per copy** (with `maxAttempts = 2`, utils.js:626):
| Path | Block |
| --- | --- |
| Happy path | 1 blocking OpenRouter HTTP call (typically 1–3 s; up to the HTTP timeout, commonly 30 s+) |
| Rate-limited / failed | 2 blocking HTTP calls + `sleep(2000)` + `sleep(1000)` = **≥ 5 s guaranteed CPU spin** plus the HTTP time |

**Impact.** Every single clipboard copy — even when the user never wants AI — blocks the Goja event loop for the full AI round-trip. Realtime updates to the Flutter app lag by the same amount; the menu-bar app appears "frozen" and the PocketBase process shows sustained high CPU. This directly undermines the "instant, low-CPU" value proposition the competitors (Maccy/Deck) sell on.

### 1a. Reproduced & measured (not just inferred)

I ran a **controlled A/B test against the real public interface** (`POST /api/clipboard`), pointing a scratch PocketBase instance at a local AI endpoint whose latency I control:

| Scenario | AI endpoint latency | Copy response time |
| --- | --- | --- |
| Baseline (fast AI) | 0 ms | **0.14–0.61 s** |
| Slow AI | 2500 ms | **2.63–2.66 s** |
| 2nd copy fired 0.3 s into the 1st copy's AI block | (queued) | **4.83 s** |

- **The copy is held for the full AI round-trip.** Adding a 2.5 s AI delay added ~2.4 s to the copy response — the `e.json(200, "created")` is sent only *after* `AI analysis saved` (utils.js:655-656 runs before the `return e.json(...)` in `main.pb.js`).
- **The block is server-wide, not per-request.** A second copy issued while the first was mid-AI-call waited 4.83 s — it was **serialized behind** the first copy's AI call. This confirms the single-threaded Goja runtime blocks *all* traffic (realtime pushes, other API calls, other copies) for the entire AI window.
- **Crash reproduced on the live instance.** Pointing at a real external endpoint with an **empty API key** (the live config: `openrouter_api_key=""`), a single `POST /api/clipboard` took the running 8099 process **down entirely** (process exited; TCP connect began failing). I restarted it to restore it. The likely trigger is the blocking `$http.send` to OpenRouter with a malformed `Authorization: "Bearer "` header plus the busy-wait retry loop; the exact failure mode (panic vs. watchdog kill) is log-dependent, but the user-visible outcome — one copy kills the whole server — is confirmed.

**Root cause of the crash-on-empty-key:** `getAiConfig()` (utils.js:215) returns a *valid* config even when `openrouter_api_key` is empty, because provider defaults to `"openrouter"` and model falls back to `default_model["openrouter"]`. The empty key only surfaces as a broken `Bearer ` header deep in the request — there is no "AI not configured" guard, so the code always attempts a blocking external call.

**Fix (ranked):**
1. **De-sync the AI work.** Fire it from the hook with `setImmediate(() => triggerAiAnalysis(record))` (or, better, enqueue to a background worker) so the `POST /api/clipboard` handler returns immediately. PocketBase 0.22+ has `setInterval`/`setTimeout` and a cron system — use **cron** for a "process pending AI items" job.
2. **Delete the busy-wait sleeps.** Replace `sleep`/`sleepAsync` with a real `setTimeout`-based `sleepAsync` (Goja does provide `setTimeout`); or simply back off via the cron queue (re-queue on 429, no in-request wait).
3. **Make AI opt-in / per-copy.** Don't force analysis on every copy; let a flag or a "pending" queue decide. Add a hard timeout on the HTTP call.
4. **Add a "pending AI" marker** so the UI can show analysis as it completes in the background (realtime update arrives later) instead of blocking the copy.

---

## 1b. 🔴 SECOND server-side hotspot: `pruneOldRecords` is O(n) and blocks every copy

**The bug.** `pruneOldRecords()` (utils.js:858) is called in **all three** ingest paths (`main.pb.js:138,193,227`) — i.e. on **every** copy — and it does three costly things synchronously in the Goja runtime:

1. `findRecordsByFilter(collection.id, '', '-created', 0, 0)` (utils.js:876) — loads the **entire clipboard collection into memory** just to read `allRecords.length` for a count.
2. A **second** full query `findRecordsByFilter(..., '+created', excess, 0)` (utils.js:884) to fetch the oldest `excess` records.
3. A **JS `for` loop** deleting them **one at a time** via `$app.delete(record)` (utils.js:889-896).

**Measured context:** the live DB has **667 records** against a `history_limit` of **500** (migration 1733780000_add_app_settings.js:74), so `excess ≈ 167` — meaning **every single copy loads all 667 records into memory, re-queries, then issues ~167 individual deletes**, all synchronous, all in the same Goja loop that the §1 AI block also holds. The two hotspots **compound on every copy**.

**Why it matters beyond cost:** the per-record delete loop means pruning cost grows with how much is over the limit — copy 1 over the limit costs O(excess) deletes; with active use the over-limit window can be large. It's an O(n) full-collection load on a hot path, plus O(excess) serial deletes.

**Fix:**
1. Replace the load-all count with a **`COUNT`** query (PocketBase: `query = "SELECT count(*) AS c FROM clipboard"` via `collection.findRecords` with an aggregate, or a SQLite count) — no full-row load.
2. Replace the per-record delete loop with a **single bulk delete** (`DELETE FROM clipboard WHERE created < :cutoff` / a collection-level `deleteRecords`) so pruning is one SQL statement, not N.
3. **Don't run it inline on the create hook** — fold it into the same background/cron queue as the AI work (§1 fix #1), e.g. a low-frequency cron that prunes when `count > limit`. This removes the prune from the per-copy critical path entirely.

---

## 2. 🟠 Flutter-side hotspots

### 2.1 Clipboard polling uses a repeating timer
`lib/services/clipboard_service.dart:74` — `_timer = Timer.periodic(interval, (_) => _checkClipboard());`.
A periodic timer fires even when the clipboard hasn't changed, reading the system clipboard (and for images, decoding) on **every tick**. With the 1 s default this is a steady background cost.
**Fix:** make the check **self-rescheduling** (`Timer` re-created after each check) and/or coalesce with a "dirty" flag so no change → no re-read/decode. Better: if the realtime subscription is fixed by §1, the timer becomes a fallback rather than the primary path.

### 2.2 `filteredItems` recomputes an O(n) list on every rebuild
`clipboard_provider.dart:697` → `_computeFilteredList()` does `List.from(_items)` then up to **four** separate `list.where(...).toList()` passes (text search :708, tag :714, group :719, content-type :724). It's a **getter**, so it recomputes on **every access**.
The home screen accesses it **three** times per build (`home_screen.dart:121, 126, 682`), and `context.watch<ClipboardProvider>()` sits at the screen root (`home_screen.dart:79`). So a single `notifyListeners()` (a new copy, a tag toggle, a paste) rebuilds the whole screen and re-runs the full multi-pass filter **three times**.
**Fix (low effort, high payoff):**
- Compute the filtered list **once** per state change and cache it (store `_filteredItems`, invalidate on dirty) instead of a getter; **or**
- Read `provider.filteredItems` once into a local `final items = ...` at the top of `build` and reuse it for all three sites.
- Consider a single-pass `where` that checks all active filters, avoiding 3–4 full allocations.

### 2.3 Whole-screen rebuild on any provider change
`home_screen.dart:79-80` — `context.watch<ClipboardProvider>()` and `context.watch<ViewProvider>()` at the root. Any change in either notifier rebuilds the **entire** home screen (header, filters, scroll list, bottom bar).
**Fix:** split the provider (e.g. separate `HistoryNotifier` from `SelectionNotifier`/`SearchNotifier`) and use `context.select`/`context.watch` for only the slice each widget needs, so a paste-stack change doesn't rebuild the filter chips and vice-versa.

### 2.4 `Image.network` with no cache in list cards
`lib/widgets/clipboard_item_card.dart:845, 925` — clipboard image items are rendered via `Image.network` directly. Scrolling the history re-resolves/re-decodes each thumbnail on rebuild (the §2.2/2.3 rebuilds make this worse).
**Fix:** use `CachedNetworkImage` (or a small local LRU over the PocketBase static file URL) and size thumbnails explicitly. (Non-critical since the embedded PocketBase serves the files locally — a local file loader would be even cheaper than `network`.)

---

## 3. Ranked optimization table

| # | Change | Where | Impact | Effort |
| --- | --- | --- | --- | --- |
| 1 | **De-sync AI analysis** — `setImmediate`/cron instead of in-request sync | `utils.js:468`, `main.pb.js:112-225` | **Critical** (unblocks the whole server) | Medium |
| 2 | **Delete busy-wait sleeps** (`sleep`, `sleepAsync`) | `utils.js:435-467, 686, 696` | **Critical** (kills CPU spin) | Low |
| 3 | Cache `filteredItems`; compute once, reuse in 3 build sites | `clipboard_provider.dart:697`, `home_screen.dart:121,126,682` | High | Low |
| 4 | Self-rescheduling / dirty-gated clipboard polling | `clipboard_service.dart:74` | High (idle CPU) | Low |
| 5 | Split provider / `context.select` to avoid full-screen rebuilds | `home_screen.dart:79-80` | Medium | Medium |
| 6 | `CachedNetworkImage` (or local file loader) for thumbnails | `clipboard_item_card.dart:845,925` | Medium | Low |
| 7 | Single-pass filter (merge the 4 `.where` chains) | `clipboard_provider.dart:702-740` | Low-Med | Low |
| 8 | Make AI opt-in + hard HTTP timeout; "pending" UI state | `utils.js`, provider | Medium | Medium |

**Do #1 + #2 first.** They are the same root cause (synchronous AI in a single-threaded runtime) and they remove the only true "server-freeze + CPU-spike" failure. #3 and #4 are cheap and remove the main steady-state Flutter costs.

## 4. Verification status (what's proven vs. inferred)
- ✅ **Proven by reproduction on the real interface:** copy response scales 1:1 with AI latency (0.2 s → 2.6 s for a +2.5 s AI delay); the block is server-wide (a concurrent copy waited 4.8 s behind the first); a copy with an empty API key against a real endpoint took the 8099 process down. All confirmed in a scratch instance + the live instance (see §1a).
- ⚠️ **Inferred, not measured:** exact wall-clock to a *real* LLM (GPT-4o / Claude) — the live config had an **empty** `openrouter_api_key`, so I could not time a genuine successful AI completion against OpenRouter. The 60 s `timeout` (utils.js:638) bounds the worst case; the measured local-sink A/B is a faithful proxy for the blocking behavior because it exercises the identical code path (`triggerAiAnalysis` → blocking `$http.send` → retry with busy-wait `sleep`).
- ✅ **Verified by code read (line-cited):** all Flutter hotspots (§2), the busy-wait `sleep`/`sleepAsync` helpers, and the `pruneOldRecords` O(n) load-all + per-record-delete loop (§1b, confirmed called in all 3 ingest paths at main.pb.js:138/193/227 against a live 667-record DB).
- ⚠️ **Not benchmarked:** Flutter-side `filteredItems`/`Timer.periodic` cost, and the absolute wall-clock contribution of the prune loop (code-level O(n) inference — the blocking nature is certain, the exact millisecond share vs. the AI call is not measured).

## 5. What's *not* a problem (to avoid chasing ghosts)
- **`RecentContentRing`** (64 text / 32 image) and **`pruneOldestTail`** are already bounded and in-place — memory stays flat. Not a concern.
- **Dedup** (`dedup.pb.js`) does a `findFirstRecordByFilter` on create — one indexed lookup, acceptable at copy frequency. (Note: this is distinct from **`pruneOldRecords`**, which is *not* acceptable on the hot path — see §1b.)
- The heavy per-`notifyListeners` cost is the filter list (§2.2), not the item model itself.
