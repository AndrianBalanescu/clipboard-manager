/**
 * Clipboard AI Utils - Dynamic Prompt System
 * 
 * This module provides a flexible AI analysis system where:
 * - Prompts are stored in app_settings under "ai_prompts"
 * - Users can add/edit/remove prompts dynamically
 * - All AI results are stored in a single "ai" JSON field
 * - The system automatically builds prompts and parses responses
 */

const { models, endpoints, default_model } = require('./models.js');

// ============================================================================
// UTILITY FUNCTIONS
// ============================================================================

function hello(name) {
  console.log(`Hello ${name}`);
}

/**
 * Get an app setting from the app_settings collection
 * Handles JSON strings and cleans up the value
 */
function getAppSetting(key) {
  try {
    const record = $app.findFirstRecordByFilter("app_settings", `key = "${key}"`);
    if (record) {
      let value = record.get("value");
      console.log(`   getAppSetting("${key}"): typeof=${typeof value}`);

      // Handle weird byte array format that PocketBase sometimes returns
      if (Array.isArray(value) && value.length > 0 && typeof value[0] === 'number') {
        console.log(`   Value is byte array, converting to string...`);
        try {
          // Convert byte array back to string
          const byteArray = value;
          const str = String.fromCharCode.apply(null, byteArray);
          console.log(`   Converted to string: ${str.substring(0, 100)}...`);
          value = JSON.parse(str);
          console.log(`   Successfully parsed byte array to JSON:`, typeof value, Object.keys(value || {}));
        } catch (e) {
          console.log(`   Failed to parse byte array: ${e.message}`);
          return null;
        }
      } else if (typeof value === 'string') {
        console.log(`   Value is string, attempting to parse as JSON...`);
        try {
          value = JSON.parse(value);
          console.log(`   Successfully parsed JSON string:`, typeof value, Object.keys(value || {}));
        } catch (e) {
          console.log(`   Failed to parse as JSON: ${e.message}`);
          return null;
        }
      } else {
        console.log(`   Value is already parsed object/array:`, typeof value, value ? Object.keys(value) : 'null');
      }

      return value;
    } else {
      console.log(`   No record found for key "${key}"`);
    }
  } catch (e) {
    console.log(`   Error getting app setting "${key}": ${e.message}`);
  }
  return null;
}

/**
 * Check if AI is enabled globally
 */
function isAiEnabled() {
  const setting = getAppSetting("ai_enabled");
  return setting !== false;
}

function isEnabledFlag(value) {
  return !(
    value === false ||
    value === 0 ||
    value === "false" ||
    value === "0" ||
    value === null
  );
}
/**
 * Parse a JSON-typed field as handed back by record.get() in the JSVM.
 *
 * The copied_at normalizer below documents that json fields can arrive as the
 * RAW stored JSON bytes (an array of char codes) instead of a parsed object.
 * That byte view breaks naive consumers: `|| {}` keeps the array and
 * `{...bytes, ...result}` produces numeric-key garbage. This parser decodes
 * char-code byte views back to text and re-parses, passing real objects,
 * arrays, strings, and numbers through untouched.
 */
function parseJsonField(raw) {
  if (raw === null || raw === undefined) return null;
  if (typeof raw === "object") {
    if (Array.isArray(raw)) {
      if (raw.length === 0) return null;
      let isByteView = true;
      for (let i = 0; i < raw.length; i++) {
        const v = raw[i];
        if (typeof v !== "number" || !Number.isInteger(v) || v < 0 || v > 255) {
          isByteView = false;
          break;
        }
      }
      if (!isByteView) return raw;
      try {
        return JSON.parse(raw.map((c) => String.fromCharCode(c)).join(""));
      } catch (_) {
        return raw;
      }
    }
    return raw;
  }
  if (typeof raw === "string") {
    if (!raw.trim()) return null;
    try {
      return JSON.parse(raw);
    } catch (_) {
      return raw;
    }
  }
  return null;
}

/**
 * Object-shaped view of an ai json field value (null when the stored value is
 * not a plain object — byte views that fail to decode, numeric key debris,
 * etc. are never spread into an object).
 */
function aiObjectOf(value) {
  const parsed = parseJsonField(value);
  if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) return parsed;
  return null;
}

/** Explicit opt-in check: undefined / null / "no" are NOT enabled. */
function isExplicitlyEnabled(value) {
  return value === true || value === 1 || value === "true" || value === "1" || value === "yes";
}

/** Shared API-key resolution chain (app_settings → env fallbacks). */
function resolveAiApiKey() {
  let apiKey = getAppSetting("ai_api_key") || getAppSetting("openrouter_api_key") || $os.getenv("OPENROUTER_API_KEY") || $os.getenv("AI_API_KEY");
  if (typeof apiKey === "string") return apiKey.trim();
  return apiKey;
}

/** Bounded text clip for LLM payloads (existing ~8000 char convention). */
function clipForAi(text) {
  const MAX_CONTENT_LENGTH = 8000;
  if (typeof text !== "string") return "";
  if (text.length > MAX_CONTENT_LENGTH) {
    return text.substring(0, MAX_CONTENT_LENGTH) + "\n\n[CONTENT TRUNCATED - original was " + text.length + " chars]";
  }
  return text;
}

// ============================================================================
// VISION SUPPORT (opt-in via app_settings; the settings UI is owned by the
// desktop client / root coordinator).
//
//   ai_vision_enabled — must be explicitly true to allow image payloads
//   ai_vision_model   — explicitly configured vision-capable model
//
// Only the MODEL changes for vision requests: endpoint, key, and headers all
// come from the same effective getAiConfig() resolution as text analysis, so
// configured endpoint/key pairs are never silently swapped.
// ============================================================================

const MAX_VISION_FILE_BYTES = 10 * 1024 * 1024; // 10 MB raw image cap

const VISION_MIME_BY_EXT = {
  png: "image/png",
  jpg: "image/jpeg",
  jpeg: "image/jpeg",
  webp: "image/webp",
  gif: "image/gif",
};

function visionSettings() {
  const enabled = isExplicitlyEnabled(getAppSetting("ai_vision_enabled"));
  let model = getAppSetting("ai_vision_model") || getAppSetting("ai_image_model");
  if (typeof model === "string") {
    model = model.replace(/^["']+|["']+$/g, "").trim();
  } else if (model && typeof model === "object") {
    model = null;
  }
  // Model is optional: when enabled without an explicit ID, the primary text
  // model configured above is used (most modern models are vision-capable).
  return { enabled: enabled, model: model || null };
}

/**
 * Reasoning effort for chat-completion requests.
 *
 * Stored in app_settings "ai_reasoning_effort": "off" | "low" | "medium" |
 * "high". Default is "low" so reasoning-capable models don't burn tokens by
 * default; "off" maps to the OpenAI-compatible `reasoning_effort: "none"`
 * value (gateways that ignore unknown fields simply behave as before).
 */
const REASONING_EFFORT_VALUES = { off: "none", low: "low", medium: "medium", high: "high" };

function reasoningEffortSetting() {
  let raw = getAppSetting("ai_reasoning_effort");
  if (typeof raw === "string") {
    raw = raw.replace(/^["']+|["']+$/g, "").trim().toLowerCase();
  } else if (raw && typeof raw === "object") {
    raw = null;
  }
  const key = raw && REASONING_EFFORT_VALUES[raw] ? raw : "low";
  return REASONING_EFFORT_VALUES[key];
}

function imageMimeFromFilename(filename) {
  if (!filename) return null;
  const name = String(filename).toLowerCase();
  const dot = name.lastIndexOf(".");
  if (dot === -1) return null;
  return VISION_MIME_BY_EXT[name.substring(dot + 1)] || null;
}

/** Cheap magic-byte sanity check (catches empty/zeroed buffers, not a decoder). */
function looksLikeImageBytes(bytes) {
  if (!bytes || bytes.length < 12) return false;
  return (
    (bytes[0] === 0x89 && bytes[1] === 0x50) || // PNG
    (bytes[0] === 0xff && bytes[1] === 0xd8) || // JPEG
    (bytes[0] === 0x47 && bytes[1] === 0x49 && bytes[2] === 0x46) || // GIF
    (bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[8] === 0x57) // RIFF/WEBP
  );
}

/**
 * Read a stored record file as raw bytes.
 *
 * 1) Preferred: the PocketBase storage SDK ($app.newFilesystem().getReader,
 *    fileKey = "{collectionId}/{recordId}/{filename}") — the backend-agnostic
 *    safe API from db/types.d.ts; works for local AND S3-backed storage with
 *    no path guessing. blob.Reader.read() mutates a Go byte slice; a plain JS
 *    array may not reflect the read in this JSVM build, so the payload is
 *    verified via magic bytes and the disk path is the fallback.
 * 2) Fallback: absolute read under $app.dataDir() — the previous cwd-relative
 *    "pb_data/storage/..." guesses broke depending on how PocketBase launched.
 *
 * Returns { bytes, tooLarge, reason }; enforces maxBytes on the reported size
 * BEFORE reading (no memory spike for oversized files).
 */
function readStoredImageBytes(record, filename, maxBytes) {
  const fileKey = `${record.collection().id}/${record.id}/${filename}`;

  try {
    const fsys = $app.newFilesystem();
    try {
      if (fsys.exists(fileKey)) {
        const reader = fsys.getReader(fileKey);
        try {
          const size = reader.size();
          if (maxBytes && size > maxBytes) {
            return { bytes: null, tooLarge: true, reason: `size ${size}B > cap` };
          }
          const buf = new Array(size > 0 ? size : 1);
          const read = reader.read(buf);
          if (read > 0) {
            const bytes = buf.slice(0, read);
            if (looksLikeImageBytes(bytes)) {
              return { bytes: bytes, tooLarge: false, reason: null };
            }
            console.warn(`readStoredImageBytes: SDK read of ${fileKey} did not look like image bytes; falling back to disk read`);
          }
        } finally {
          reader.close();
        }
      }
    } finally {
      fsys.close();
    }
  } catch (err) {
    console.warn(`readStoredImageBytes: storage SDK read failed for ${fileKey}: ${err && err.message ? err.message : err}`);
  }

  const localPath = `${$app.dataDir()}/storage/${fileKey}`;
  // Size pre-check BEFORE reading (bounded memory). NB: this JSVM build has
  // no $io.readAll/$io.copy binds for blob.Reader (checked db/types.d.ts), so
  // the SDK read above fills a Go byte slice via reader.read() and is
  // verified by magic bytes; the disk fallback below is what carries the
  // stat()-based pre-check.
  try {
    const info = $os.stat(localPath);
    const size = info.size();
    if (maxBytes && size > maxBytes) {
      return { bytes: null, tooLarge: true, reason: `size ${size}B > cap (stat)` };
    }
  } catch (_) { /* stat unavailable / file missing — fall through to read */ }
  try {
    const bytes = $os.readFile(localPath);
    if (!looksLikeImageBytes(bytes)) {
      return { bytes: null, tooLarge: false, reason: "unrecognized image bytes on disk" };
    }
    if (maxBytes && bytes.length > maxBytes) {
      return { bytes: null, tooLarge: true, reason: `size ${bytes.length}B > cap` };
    }
    return { bytes: bytes, tooLarge: false, reason: null };
  } catch (err) {
    return { bytes: null, tooLarge: false, reason: `unreadable on disk (${err && err.message ? err.message : err})` };
  }
}

// ============================================================================
// HISTORICAL AI BACKFILL
//
// A bounded, persisted sweep that re-analyzes OLD clipboard records whose ai
// field lacks real LLM output (triage-only / embedding-only != analyzed).
//
// - POST /api/ai/backfill        → bounded snapshot (oldest first); snapshot
//                                  ids persist in app_settings
//                                  "ai_backfill_state"
// - aiQueueDrain cron            → drains the snapshot in small slices AFTER
//                                  the live capture queue (capture never
//                                  starved); MAX_AI_RETRIES bounded retries
// - GET  /api/ai/backfill        → persisted progress
// - POST /api/ai/backfill/cancel → drops pending ids, keeps counters
//
// Persistence guarantee (honest): progress is ONE app_settings row per
// drain. PocketBase may pool JS runtimes, so cron-vs-request (or parallel
// request) writes are NOT serialized by the JSVM alone. Ordering is instead
//
// protected by: (1) each drain RELOADS the persisted state before saving and
// folds only its own tick counters, (2) saveBackfillState uses a strict
// setter that THROWS on persist failure, and (3) a cancel/restart that
// happens mid-tick is honored — the drain never resurrects a cancelled job
// and never clobbers a replacement snapshot. No cross-runtime transactional
// compare-and-set is claimed beyond that.
// ============================================================================

const AI_BACKFILL_STATE_KEY = "ai_backfill_state";
const AI_BACKFILL_DEFAULT_MAX = 500;
const AI_BACKFILL_HARD_MAX = 2000;
const AI_BACKFILL_SCAN_LIMIT = 5000;
const AI_BACKFILL_BATCH = 3;      // per cron tick
const AI_BACKFILL_MAX_BATCH = 10; // safety clamp

function emptyBackfillProgress() {
  return {
    running: false,
    total: 0,
    completed: 0,
    failed: 0,
    skipped: 0,
    pending: 0,
    started_at: null,
    updated_at: null,
    last_error: null,
    last_skip: null,
    note: null,
  };
}

function loadBackfillState() {
  const parsed = parseJsonField(getAppSetting(AI_BACKFILL_STATE_KEY));
  if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) return parsed;
  return null;
}

function saveBackfillState(state) {
  state.updated_at = new Date().toISOString();
  // Strict: a failed persist propagates (start returns an explicit error,
  // drain surfaces the failure in the cron log) instead of silently losing a
  // running job.
  setAppSettingStrict(AI_BACKFILL_STATE_KEY, JSON.stringify(state));
}

/** Public progress view: never leaks the internal snapshot id list. */
function backfillProgressOf(state, note) {
  if (!state) {
    const empty = emptyBackfillProgress();
    if (note) empty.note = note;
    return empty;
  }
  const ids = Array.isArray(state.ids) ? state.ids : [];
  const progress = {
    running: !!state.running,
    total: state.total || 0,
    completed: state.completed || 0,
    failed: state.failed || 0,
    skipped: state.skipped || 0,
    pending: state.running ? ids.length : 0,
    started_at: state.started_at || null,
    updated_at: state.updated_at || null,
    last_error: state.last_error || null,
    last_skip: state.last_skip || null,
  };
  if (note) progress.note = note;
  return progress;
}

/** Names of currently enabled, non-empty prompts — the "real LLM fields". */
function enabledPromptNames(prompts) {
  const names = [];
  for (const entry of Object.entries(prompts || {})) {
    const name = entry[0];
    const cfg = entry[1];
    if (cfg && isEnabledFlag(cfg.enabled) && typeof cfg.prompt === "string" && cfg.prompt.trim() !== "") {
      names.push(name);
    }
  }
  return names;
}

/** A record counts as analyzed when ANY enabled prompt key exists in ai. */
function isRecordAnalyzed(record, promptNames) {
  const ai = aiObjectOf(record.get("ai"));
  if (!ai) return false;
  for (let i = 0; i < promptNames.length; i++) {
    if (ai[promptNames[i]] !== undefined && ai[promptNames[i]] !== null) return true;
  }
  return false;
}

/** Oldest-first records with the schema-tolerant sort fallback chain. */
function findOldestClipboardRecords(limit, offset) {
  const collection = $app.findCollectionByNameOrId("clipboard");
  const from = Math.max(0, parseInt(offset, 10) || 0);
  for (const sortField of ["+created_at", "+created", "+id"]) {
    try {
      return $app.findRecordsByFilter(collection.id, "", sortField, limit, from);
    } catch (_) { /* try the next sort field */ }
  }
  return [];
}

/**
 * Pause reason when the analysis pipeline cannot honestly run — without
 * silently substituting another provider's endpoint. A "custom" (or unknown)
 * provider with no configured base_url would otherwise fall back to
 * openrouter's public endpoint inside getAiConfig; the backfill workflow
 * refuses instead of sending traffic somewhere the user never pointed it.
 * Returns null when analysis can proceed.
 */
function aiBackfillPauseReason() {
  if (!isAiEnabled()) {
    return "AI analysis is disabled (ai_enabled)";
  }
  const config = getAiConfig();
  const provider = config && config.provider ? String(config.provider) : "";
  const customBase = getAppSetting("ai_base_url") || getAppSetting("ai_endpoint");
  const isExplicitCustom = provider === "custom" && !!customBase;
  const presetProviders = {
    ollama: 1, lmstudio: 1, omniroute: 1, vllm: 1, openai: 1, openrouter: 1,
  };
  const modelsEndpoints = (typeof endpoints !== "undefined" && endpoints) || {};
  if (!customBase && !presetProviders[provider] && !modelsEndpoints[provider]) {
    return `provider '${provider}' has no configured base_url — refusing to silently fall back to another provider's endpoint`;
  }
  const apiKey = resolveAiApiKey();
  const endpoint = config && config.endpoint ? String(config.endpoint) : "";
  const isLocal = endpoint.indexOf("127.0.0.1") !== -1 || endpoint.indexOf("localhost") !== -1;
  // An explicitly configured custom base_url is user-owned infrastructure: a
  // keyless LAN/homelab gateway must NOT pause the backfill. Key enforcement
  // applies to the preset default endpoints (public gateways).
  if (isExplicitCustom) {
    return null;
  }
  if (!apiKey && !isLocal) {
    return "no API key configured for the active provider";
  }
  return null;
}

/**
 * Start a bounded backfill: scan OLDEST FIRST for records lacking real LLM
 * fields, snapshot at most [maxItems] ids, and persist running progress. Safe
 * to call when one is already running (returns the current progress).
 */
function startAiBackfill(maxItems) {
  let cap = parseInt(maxItems, 10);
  if (isNaN(cap) || cap < 1) cap = AI_BACKFILL_DEFAULT_MAX;
  if (cap > AI_BACKFILL_HARD_MAX) cap = AI_BACKFILL_HARD_MAX;

  const promptNames = enabledPromptNames(getAiPrompts());
  if (!promptNames.length) {
    return backfillProgressOf(loadBackfillState(), "no enabled AI prompts configured — nothing to backfill");
  }

  const existing = loadBackfillState();
  if (existing && existing.running) {
    return backfillProgressOf(existing, "backfill already running (cancel it first)");
  }

  // Keep a persistent scan cursor. A user may have more than the 5,000-record
  // bounded window; when this window has no unanalyzed items, advance it rather
  // than repeatedly claiming the entire history is complete.
  const scanOffset = Math.max(0, parseInt(existing && existing.scan_offset, 10) || 0);
  const scanned = findOldestClipboardRecords(AI_BACKFILL_SCAN_LIMIT, scanOffset);
  const ids = [];
  for (const record of scanned) {
    if (ids.length >= cap) break;
    if (!isRecordAnalyzed(record, promptNames)) ids.push(record.id);
  }

  const nowIso = new Date().toISOString();
  const state = {
    running: ids.length > 0,
    total: ids.length,
    completed: 0,
    failed: 0,
    skipped: 0,
    started_at: nowIso,
    updated_at: nowIso,
    last_error: null,
    last_skip: null,
    scan_offset: scanOffset,
    ids: ids.map((id) => ({ id: id, retries: 0 })),
  };
  try {
    saveBackfillState(state);
  } catch (err) {
    const message = err && err.message ? err.message : String(err);
    logServerEvent("error", "backfill", `snapshot persist failed: ${message}`, "");
    // Nothing was persisted, so the previous run's identity/cancel state is
    // untouched; surface the failure explicitly instead of reporting "started".
    const failed = emptyBackfillProgress();
    failed.error = `backfill state persist failed: ${message}`;
    return failed;
  }
  logServerEvent(
    "info",
    "backfill",
    `snapshot started: ${ids.length} unanalyzed record(s) (scan window ${scanned.length})`,
    ""
  );
  if (!ids.length) {
    const nextOffset = scanOffset + scanned.length;
    if (scanned.length >= AI_BACKFILL_SCAN_LIMIT) {
      state.scan_offset = nextOffset;
      try {
        saveBackfillState(state);
      } catch (err) {
        return backfillProgressOf(state, `scan cursor save failed: ${err.message || err}`);
      }
      const note = `no unanalyzed clips in this ${AI_BACKFILL_SCAN_LIMIT}-record window; next run continues at record ${nextOffset + 1}`;
      logServerEvent("info", "backfill", note, "");
      return backfillProgressOf(state, note);
    }
    return backfillProgressOf(state, "nothing left to backfill (scanned the end of history)");
  }
  return backfillProgressOf(state, "started");
}

/** Drain the persisted backfill snapshot in a bounded slice. Cron-driven. */
function drainAiBackfill(maxItems) {
  const state = loadBackfillState();
  if (!state || !state.running) return;

  const pauseReason = aiBackfillPauseReason();
  if (pauseReason) {
    if (state.last_error !== `paused: ${pauseReason}`) {
      state.last_error = `paused: ${pauseReason}`;
      saveBackfillState(state);
      logServerEvent("warn", "backfill", `backfill paused: ${pauseReason}`, "");
    }
    return;
  }

  const promptNames = enabledPromptNames(getAiPrompts());
  if (!promptNames.length) {
    state.running = false;
    delete state.ids;
    saveBackfillState(state);
    logServerEvent("warn", "backfill", "backfill stopped: no enabled AI prompts", "");
    return;
  }

  if (!Array.isArray(state.ids) || !state.ids.length) {
    state.running = false;
    delete state.ids;
    saveBackfillState(state);
    logServerEvent(
      "info",
      "backfill",
      `backfill finished: ${state.completed || 0} completed, ${state.failed || 0} failed, ${state.skipped || 0} skipped`,
      ""
    );
    return;
  }

  // FROZEN batch: entries are removed from the pending list at entry and the
  // (bounded) retries are re-appended only AFTER the whole batch ran, so a
  // failing id is processed at most once per tick — never retried three
  // times against itself inside one drain.
  const batchLen = Math.max(1, Math.min(maxItems || AI_BACKFILL_BATCH, AI_BACKFILL_MAX_BATCH));
  const batch = state.ids.slice(0, batchLen);
  state.ids = state.ids.slice(batch.length);

  let tickCompleted = 0;
  let tickFailed = 0;
  let tickSkipped = 0;
  const retryItems = [];
  let lastError = null;
  let lastSkip = null;

  for (const item of batch) {
    const recordId = typeof item === "string" ? item : item && item.id;
    const retries = typeof item === "object" && item ? item.retries || 0 : 0;
    if (!recordId) {
      tickSkipped++;
      continue;
    }

    let record = null;
    try {
      record = $app.findRecordById("clipboard", recordId);
    } catch (_) {
      tickFailed++;
      lastError = `record ${recordId} no longer exists`;
      logServerEvent("warn", "backfill", `record ${recordId} deleted during backfill`, "");
      continue;
    }

    // Re-check at drain time: normal capture may have analyzed this record
    // between snapshot and here — never overwrite a completed analysis with
    // a backfill pass.
    if (isRecordAnalyzed(record, promptNames)) {
      tickCompleted++;
      logServerEvent("info", "backfill", `record ${recordId} already analyzed outside backfill`, "");
      continue;
    }

    try {
      const outcome = triggerAiAnalysis(record);
      if (typeof outcome === "string") {
        tickSkipped++;
        lastSkip = outcome;
        logServerEvent("info", "backfill", `skipped ${recordId}: ${outcome}`, "");
      } else if (outcome === true) {
        tickCompleted++;
      } else if (retries + 1 < MAX_AI_RETRIES) {
        // Bounded retry, spaced to a LATER tick: appended after the current
        // batch (and behind untouched pending), never reprocessed same tick.
        retryItems.push({ id: recordId, retries: retries + 1 });
      } else {
        tickFailed++;
        lastError = `record ${recordId} failed after ${MAX_AI_RETRIES} attempts`;
        logServerEvent("error", "backfill", `record ${recordId} failed after ${MAX_AI_RETRIES} attempts`, lastSkip || "");
      }
    } catch (err) {
      const message = err && err.message ? err.message : String(err);
      if (retries + 1 < MAX_AI_RETRIES) {
        retryItems.push({ id: recordId, retries: retries + 1 });
      } else {
        tickFailed++;
        lastError = `record ${recordId} threw: ${message}`;
        logServerEvent("error", "backfill", `record ${recordId} threw: ${message}`, "");
      }
    }
  }

  // Reload BEFORE saving: a cancel/restart HTTP call may have mutated the
  // persisted state while this tick was busy on network round-trips — never
  // resurrect a cancelled job or clobber a replacement snapshot.
  const persisted = loadBackfillState();
  if (persisted && persisted.started_at === state.started_at && persisted.running) {
    state.completed = (state.completed || 0) + tickCompleted;
    state.failed = (state.failed || 0) + tickFailed;
    state.skipped = (state.skipped || 0) + tickSkipped;
    if (lastError) state.last_error = lastError;
    if (lastSkip) state.last_skip = lastSkip;
    state.ids = (Array.isArray(state.ids) ? state.ids : []).concat(retryItems);
    if (!state.ids.length) {
      state.running = false;
      delete state.ids;
      logServerEvent(
        "info",
        "backfill",
        `backfill finished: ${state.completed || 0} completed, ${state.failed || 0} failed, ${state.skipped || 0} skipped`,
        ""
      );
    }
    saveBackfillState(state);
  } else {
    if (
      persisted &&
      persisted.started_at === state.started_at &&
      persisted.running === false
    ) {
      // Same run was cancelled mid-tick: fold in this tick's counters, keep
      // running=false, and drop leftover/retry ids (user asked to cancel).
      persisted.completed = (persisted.completed || 0) + tickCompleted;
      persisted.failed = (persisted.failed || 0) + tickFailed;
      persisted.skipped = (persisted.skipped || 0) + tickSkipped;
      if (lastError) persisted.last_error = `cancelled during drain — ${lastError}`;
      saveBackfillState(persisted);
    }
    logServerEvent("warn", "backfill", "drain stopped early: backfill state changed during tick (cancel/restart)", "");
  }
}

/** Cancel pending backfill; completed/failed/skipped counters are preserved. */
function cancelAiBackfill() {
  const state = loadBackfillState();
  if (!state) {
    return backfillProgressOf(null, "no backfill state (nothing to cancel)");
  }
  if (!state.running) {
    return backfillProgressOf(state, "backfill is not running");
  }
  state.running = false;
  delete state.ids;
  saveBackfillState(state);
  logServerEvent(
    "info",
    "backfill",
    `cancelled: ${state.completed || 0} completed, ${state.failed || 0} failed, ${state.skipped || 0} skipped before cancel`,
    ""
  );
  return backfillProgressOf(state, "cancelled");
}


/**
 * Analysis coverage across the whole clipboard history (not the backfill job).
 * `analyzed` counts records that carry at least one field of the currently
 * enabled prompts; `pending` is the honest remainder. Bounded scan so the
 * settings pane stays responsive on very large histories.
 */
function getAiAnalysisCoverage() {
  const prompts = getAiPrompts();
  const names = enabledPromptNames(prompts);
  const collection = $app.findCollectionByNameOrId("clipboard");
  const pageSize = 500;
  const maxScan = 20000;
  let offset = 0;
  let total = 0;
  let analyzed = 0;
  let scanned = 0;

  while (offset < maxScan) {
    let page = [];
    try {
      page = $app.findRecordsByFilter(collection.id, "", "+id", pageSize, offset);
    } catch (err) {
      console.warn(`coverage scan failed at offset ${offset}: ${err && err.message ? err.message : err}`);
      break;
    }
    if (!page.length) break;
    for (const record of page) {
      if (isRecordAnalyzed(record, names)) analyzed++;
    }
    total += page.length;
    scanned += page.length;
    if (page.length < pageSize) break;
    offset += pageSize;
  }

  return {
    total: total,
    analyzed: analyzed,
    pending: Math.max(0, total - analyzed),
    scanned: scanned,
    truncated: scanned >= maxScan,
    prompt_names: names,
  };
}

function getAiBackfillProgress() {
  const state = loadBackfillState();
  if (!state) {
    return backfillProgressOf(null, "not started");
  }
  return backfillProgressOf(state);
}


/**
 * Get all configured AI prompts
 * Returns: { promptName: { enabled, prompt, responseType }, ... }
 */
function getAiPrompts() {
  const defaultPrompts = {
    tags: {
      enabled: true,
      prompt: "Generate 1-5 relevant lowercase tags as a JSON array.",
      responseType: "array",
    },
    summary: {
      enabled: true,
      prompt: "Write one clear sentence summarizing this content.",
      responseType: "string",
    },
    action: {
      enabled: true,
      prompt: "Provide one concise action recommendation in 10 words or less.",
      responseType: "string",
    },
  };

  console.log("🔍 Loading AI prompts from database...");
  let prompts = getAppSetting("ai_prompts");
  console.log("   Raw ai_prompts from DB:", typeof prompts);
  if (prompts) {
    console.log("   Prompts data:", JSON.stringify(prompts).substring(0, 500));
  } else {
    console.log("   No ai_prompts setting found in database");
  }

  // Handle stringified JSON
  if (typeof prompts === "string") {
    try {
      prompts = JSON.parse(prompts);
      console.log("   Parsed JSON string to object");
    } catch (e) {
      console.log("   Failed to parse JSON string:", e.message);
      prompts = null;
    }
  }

  // Validate object shape
  if (!prompts || typeof prompts !== "object" || Array.isArray(prompts)) {
    console.log("   Invalid prompts format, starting with empty object");
    prompts = {};
  }

  const originalKeys = Object.keys(prompts);
  console.log("   Prompts before adding defaults:", originalKeys.join(", "));

  // Ensure defaults exist (do not override existing custom prompts)
  Object.entries(defaultPrompts).forEach(([key, cfg]) => {
    if (!prompts[key]) {
      prompts[key] = cfg;
      console.log("   Added default prompt:", key);
    }
  });

  const finalKeys = Object.keys(prompts);
  console.log("   Final prompts:", finalKeys.join(", "));

  return prompts;
}

/**
 * Build a simple analysis prompt - just 3 fields for speed
 */
function buildUnifiedPrompt(prompts) {
  // Collect enabled prompts with valid text
  const entries = Object.entries(prompts || {}).filter(([_, cfg]) => {
    if (!cfg) return false;
    const enabled = isEnabledFlag(cfg.enabled);
    return enabled && typeof cfg.prompt === "string" && cfg.prompt.trim() !== "";
  });

  // If nothing enabled, skip building
  if (!entries.length) return null;

  // Build JSON shape preview
  const shape = entries
    .map(([name, cfg]) => {
      const type = (cfg.responseType || "string").toLowerCase();
      switch (type) {
        case "array":
          return `"${name}": ["item1","item2"]`;
        case "number":
          return `"${name}": 0`;
        case "object":
          return `"${name}": {}`;
        default:
          return `"${name}": "text"`;
      }
    })
    .join(",");

  // Build per-field rules
  const rules = entries
    .map(([name, cfg]) => {
      const type = (cfg.responseType || "string").toLowerCase();
      let typeRule = "";
      if (type === "array") typeRule = "Return a JSON array.";
      else if (type === "number") typeRule = "Return a number (no quotes).";
      else if (type === "object") typeRule = "Return a JSON object.";
      else typeRule = "Return a short string.";
      return `- ${name} (${type}): ${cfg.prompt} ${typeRule}`;
    })
    .join("\n");

  return `TASK: Analyze the text after "INPUT:" and respond ONLY with valid JSON in this shape:
{${shape}}

RULES:
- Output ONLY the JSON object, no extra text
- Use the exact keys shown above
${rules ? rules + "\n" : ""}
INPUT:
`;
}

/**
 * Get AI configuration (provider, model, endpoint)
 * Priority order:
 * 1. PocketBase app_settings (managed via Flutter UI)
 * 2. Environment variables (.env file)
 * 3. Default from models.js
 */
function getAiConfig() {
  // 1. Try PocketBase app_settings first (single source of truth from UI)
  let provider = getAppSetting("ai_provider");
  let model = getAppSetting("ai_model");
  
  // Clean and validate provider
  if (provider) {
    provider = String(provider).trim();
    // Remove quotes if present
    if ((provider.startsWith('"') && provider.endsWith('"')) || 
        (provider.startsWith("'") && provider.endsWith("'"))) {
      provider = provider.slice(1, -1);
    }
    if (provider === '' || provider === 'null' || provider === 'undefined') {
      provider = null;
    }
  }
  
  // Clean and validate model
  if (model) {
    model = String(model).trim();
    // Remove quotes if present
    if ((model.startsWith('"') && model.endsWith('"')) || 
        (model.startsWith("'") && model.endsWith("'"))) {
      model = model.slice(1, -1);
    }
    if (model === '' || model === 'null' || model === 'undefined') {
      model = null;
    }
  }
  
  // 2. Fall back to environment variables
  if (!provider) {
    provider = $os.getenv("AI_PROVIDER");
  }
  if (!model) {
    model = $os.getenv("AI_MODEL");
  }
  
  // 3. Fall back to defaults from models.js
  if (!provider) {
    provider = "openrouter";
  }
  if (!model) {
    model = (typeof default_model !== 'undefined' && default_model[provider]) ? default_model[provider] : "openai/gpt-4o-mini";
  }
  
  // Final validation & endpoint resolution
  provider = String(provider).trim().toLowerCase();
  model = String(model).trim();
  
  let customBaseUrl = getAppSetting("ai_base_url") || getAppSetting("ai_endpoint");
  let endpoint = null;

  if (customBaseUrl) {
    let base = String(customBaseUrl).trim().replace(/\/+$/, "");
    // A preset provider ALWAYS owns its endpoint. A custom base_url saved for
    // a "custom" gateway (like http://homelab:20590/v1) must never hijack
    // preset traffic (omniroute/openai/openrouter/...): the saved value
    // belongs to whatever was active when it was written, and keeping it
    // caused "provider keeps reverting" / "can't add OmniRoute" bugs where
    // the app probed a dead custom host instead of the preset's real one.
    const presetEndpoints = {
      "ollama": "http://127.0.0.1:11434/v1",
      "lmstudio": "http://127.0.0.1:1234/v1",
      "omniroute": "http://127.0.0.1:20128/v1",
      "vllm": "http://127.0.0.1:8000/v1",
      "openai": "https://api.openai.com/v1",
      "openrouter": "https://openrouter.ai/api/v1"
    };
    if (presetEndpoints[provider]) {
      customBaseUrl = null;
      base = null;
    }
    if (base) {
      endpoint = base.endsWith("/chat/completions")
        ? base
        : (base.endsWith("/v1") ? `${base}/chat/completions` : `${base}/v1/chat/completions`);
    }
  }

  // Preset fallbacks apply ONLY when no endpoint was computed above (i.e. no
  // custom ai_base_url). Previously this chain was `if (!endpoint && ...)/else
  // if/.../else`, and the final `else` fires even when `endpoint` was already
  // resolved — for provider "custom" (absent from the chain) it overwrote the
  // valid custom endpoint with openrouter's, sending homelab traffic to
  // openrouter.ai and 401ing forever ("Missing Authentication header").
  if (!endpoint) {
    if (typeof endpoints !== 'undefined' && endpoints[provider]) {
      endpoint = endpoints[provider];
    } else if (provider === "ollama") {
      endpoint = "http://127.0.0.1:11434/v1/chat/completions";
    } else if (provider === "lmstudio") {
      endpoint = "http://127.0.0.1:1234/v1/chat/completions";
    } else if (provider === "omniroute") {
      endpoint = "http://127.0.0.1:20128/v1/chat/completions";
    } else if (provider === "openai") {
      endpoint = "https://api.openai.com/v1/chat/completions";
    } else {
      endpoint = "https://openrouter.ai/api/v1/chat/completions";
    }
  }

  return {
    provider,
    model,
    endpoint
  };
}

/**
 * Encode bytes to Base64
 */
function encodeBase64(bytes) {
  const b64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=';
  let result = '', i, l = bytes.length;

  for (i = 2; i < l; i += 3) {
    result += b64[bytes[i - 2] >> 2];
    result += b64[((bytes[i - 2] & 3) << 4) | (bytes[i - 1] >> 4)];
    result += b64[((bytes[i - 1] & 15) << 2) | (bytes[i] >> 6)];
    result += b64[bytes[i] & 63];
  }

  if (i === l + 1) {
    result += b64[bytes[i - 2] >> 2];
    result += b64[(bytes[i - 2] & 3) << 4];
    result += '==';
  }
  if (i === l) {
    result += b64[bytes[i - 2] >> 2];
    result += b64[((bytes[i - 2] & 3) << 4) | (bytes[i - 1] >> 4)];
    result += b64[(bytes[i - 1] & 15) << 2];
    result += '=';
  }

  return result;
}

/**
 * Parse AI response - handles JSON with or without markdown fences
 */
function parseAiResponse(response) {
  if (!response) return null;
  
  // Log raw response preview for debugging
  console.log("   Raw response preview:", response.substring(0, 300).replace(/\n/g, '\\n'));
  
  // Strip markdown code fences
  let cleaned = response;
  if (cleaned.includes('```')) {
    cleaned = cleaned.replace(/```json\s*/gi, '').replace(/```\s*/g, '').trim();
  }
  
  // Try to extract JSON object - look for { ... }
  const startIndex = cleaned.indexOf('{');
  const endIndex = cleaned.lastIndexOf('}');
  
  if (startIndex !== -1 && endIndex > startIndex) {
    const jsonStr = cleaned.substring(startIndex, endIndex + 1);
    console.log("   Extracted JSON:", jsonStr.substring(0, 200));
    
    try {
      const parsed = JSON.parse(jsonStr);
      
      // CRITICAL: Must be a plain object (not string, array, or null)
      if (parsed === null) {
        console.error("   Parsed result is null");
        return null;
      }
      
      if (typeof parsed === 'string') {
        console.error("   Parsed result is a string, not an object");
        return null;
      }
      
      if (Array.isArray(parsed)) {
        console.error("   Parsed result is an array, not an object");
        return null;
      }
      
      if (typeof parsed !== 'object') {
        console.error("   Parsed result type:", typeof parsed);
        return null;
      }
      
      // Filter out numeric keys and internal PocketBase keys
      const keys = Object.keys(parsed);
      const cleanResult = {};
      for (const key of keys) {
        // Skip numeric keys (line indices)
        if (!isNaN(parseInt(key))) continue;
        // Skip PocketBase internal keys
        if (['marshalJSON', 'scan', 'string', 'unmarshalJSON', 'value'].includes(key)) continue;
        // Keep the value
        cleanResult[key] = parsed[key];
      }
      
      const cleanKeys = Object.keys(cleanResult);
      if (cleanKeys.length === 0) {
        console.error("   No usable keys found in AI response");
        return null;
      }
      
      console.log("   ✓ Valid AI response with keys:", cleanKeys.join(", "));
      return cleanResult;
      
    } catch (e) {
      console.error("   JSON parse error:", e.message);
    }
  } else {
    console.error("   No JSON object markers {} found in response");
  }
  
  return null;
}

/**
 * Parse lenient JSON — handles unquoted keys, single quotes, trailing commas.
 * Safe alternative to eval/new Function().
 */
function parseLenientJson(str) {
  if (typeof str !== 'string') return null;
  const trimmed = str.trim();

  // Must start with { or [ to be a candidate
  if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) return null;

  // Step 1: Replace single quotes with double quotes (but not inside already-double-quoted strings)
  let cleaned = '';
  let inDouble = false;
  // Track if we are in a single-quoted string (only used when not in double)
  // and track escape sequences
  for (let i = 0; i < trimmed.length; i++) {
    const ch = trimmed[i];
    const prev = i > 0 ? trimmed[i - 1] : '';
    if (ch === '"' && prev !== '\\') {
      inDouble = !inDouble;
      cleaned += ch;
    } else if (ch === "'" && prev !== '\\' && !inDouble) {
      cleaned += '"'; // replace with double quote
    } else {
      cleaned += ch;
    }
  }

  // Step 2: Add quotes to unquoted keys (word chars before a colon)
  // Match patterns like key: and "key": — already quoted are fine
  cleaned = cleaned.replace(
    /([{,]\s*)([a-zA-Z_$][a-zA-Z0-9_$]*)(\s*:)/g,
    '$1"$2"$3'
  );

  // Step 3: Remove trailing commas before ] or }
  cleaned = cleaned.replace(/,\s*([}\]])/g, '$1');

  // Step 4: Remove trailing commas at end (edge case)
  cleaned = cleaned.replace(/,\s*$/, '');

  return JSON.parse(cleaned);
}

// NOTE: no sleep/sleepAsync helpers here. The JSVM runtime has neither
// setTimeout nor working Promise continuations, so any sleep is a CPU-spinning
// busy-wait that freezes the whole hook VM. Retries are instead spaced out by
// the queue drain cron (failed items are re-enqueued and retried next tick).

// ============================================================================
// MAIN AI ANALYSIS FUNCTION
// ============================================================================

/**
 * Trigger AI analysis for a clipboard record
 * - Reads prompts from settings
 * - Makes single API call with all prompts
 * - Stores results in 'ai' JSON field
 */
function triggerAiAnalysis(record, fileDataBuffer = null) {
  if (!isAiEnabled()) {
    console.log("AI is disabled, skipping analysis");
    return "skip:AI analysis is disabled (ai_enabled)";
  }

  console.log(`🤖 Triggering AI analysis for record:`, record.id);

  // Get prompts and build unified prompt
  const prompts = getAiPrompts();
  try {
    console.log("AI prompts raw:", JSON.stringify(prompts));
    const promptSummary = Object.entries(prompts || {}).map(([name, cfg]) => {
      const enabled = cfg ? isEnabledFlag(cfg.enabled) : false;
      return `${name}:${enabled ? "on" : "off"}`;
    });
    console.log("AI prompts used:", promptSummary.join(", "));
  } catch (_) {}
  const unifiedPrompt = buildUnifiedPrompt(prompts);
  
  if (!unifiedPrompt) {
    console.log("No enabled prompts, skipping analysis");
    return "skip:no enabled AI prompts configured";
  }

  // Check content type first
  const clipboardText = record.get("text");
  const fileField = record.get("file");
  const hasFile = fileField && (Array.isArray(fileField) ? fileField.length > 0 : fileField);

  // Get AI config
  const config = getAiConfig();
  if (!config) {
    // Silent skip: surface it so "why is nothing analyzed?" is answerable
    // from the app's Logs tab instead of only from the PocketBase console.
    logServerEvent(
      "warn",
      "ai",
      "analysis skipped: AI config unavailable",
      "check ai_enabled / ai_base_url / provider settings"
    );
    return "skip:AI config unavailable (check ai_enabled / ai_base_url / provider settings)";
  }
  
  let contentForAI = "";
  let imageBase64 = null;
  let imageFilename = null;

  let imageFormat = "png";
  // Vision is opt-in: pixels are only sent when ai_vision_enabled is on AND
  // an explicit ai_vision_model is configured. The vision request reuses the
  // EFFECTIVE configured endpoint/key/headers of the active provider — only
  // the model name changes. Without vision, image records fall back to any
  // stored OCR/text content, or are skipped with a useful reason.
  const vision = visionSettings();
  if (hasFile) {
    imageFilename = Array.isArray(fileField) ? fileField[0] : fileField;
    const ocrText = typeof clipboardText === "string" ? clipboardText.trim() : "";

    if (!vision.enabled) {
      if (!ocrText) {
        return "skip:vision not enabled (ai_vision_enabled / ai_vision_model) and no OCR/text fallback for image record";
      }
      contentForAI = clipForAi(ocrText);
    } else {
      const mime = imageMimeFromFilename(imageFilename);
      if (!mime) {
        if (ocrText) {
          console.warn(`Unsupported image type "${imageFilename}"; falling back to stored OCR/text`);
          contentForAI = clipForAi(ocrText);
        } else {
          return `skip:unsupported image type "${imageFilename}" (supported: png, jpeg, webp, gif)`;
        }
      } else {
        let fileData = fileDataBuffer;
        if (fileData && fileData.length > MAX_VISION_FILE_BYTES) {
          return `skip:image exceeds the ${Math.floor(MAX_VISION_FILE_BYTES / (1024 * 1024))}MB vision cap (upload buffer)`;
        }
        let readFailure = null;
        if (fileData) {
          console.log(`📸 Using file data from upload: ${fileData.length} bytes`);
        } else {
          const stored = readStoredImageBytes(record, imageFilename, MAX_VISION_FILE_BYTES);
          if (stored.tooLarge) {
            return `skip:image exceeds the ${Math.floor(MAX_VISION_FILE_BYTES / (1024 * 1024))}MB vision cap (${imageFilename})`;
          }
          if (stored.bytes) {
            fileData = stored.bytes;
            console.log(`✅ Read ${fileData.length} image bytes for ${imageFilename} (${record.id})`);
          } else {
            readFailure = stored.reason || "unreadable";
          }
        }
        if (fileData) {
          imageBase64 = encodeBase64(fileData);
          imageFormat = mime.substring(mime.indexOf("/") + 1) || "png";
          contentForAI = "[IMAGE - analyze the attached image]";
          console.log(`📤 Image encoded (${imageFormat}), base64 length: ${imageBase64.length}`);
        } else if (ocrText) {
          console.warn(`Image unreadable (${readFailure}); falling back to stored OCR/text for ${record.id}`);
          contentForAI = clipForAi(ocrText);
        } else {
          return `skip:image unreadable (${readFailure}) and no OCR/text fallback (record ${record.id})`;
        }
      }
    }

  } else if (clipboardText) {
    // Truncate very long content to keep the payload bounded.
    contentForAI = clipForAi(clipboardText);
    if (contentForAI.length !== clipboardText.length) {
      console.log(`Content truncated from ${clipboardText.length} chars`);
    }
  } else {
    console.log("No content to analyze");
    return "skip:no analyzable content found for record";
  }

  // Category-specific overrides
  const isImage = !!imageBase64;
  const isCode = !isImage && (
    contentForAI.includes("{") ||
    contentForAI.includes("function") ||
    contentForAI.includes("class ") ||
    contentForAI.includes("import ") ||
    contentForAI.includes("const ") ||
    contentForAI.includes("def ") ||
    contentForAI.includes("var ") ||
    contentForAI.includes("let ") ||
    contentForAI.includes("return ")
  );
  const isUrl = !isImage && (contentForAI.trim().startsWith("http://") || contentForAI.trim().startsWith("https://"));

  let activeModel = config.model;
  let categoryPromptOverride = null;

  // An explicitly configured vision model takes precedence for actual image
  // payloads; endpoint/key/headers stay whatever the active provider resolves
  // to (no silent endpoint or provider substitution).
  if (isImage) {
    if (vision.enabled) {
      activeModel = vision.model || activeModel;
    }
    categoryPromptOverride = getAppSetting("ai_image_prompt");
  } else if (isCode) {
    activeModel = getAppSetting("ai_code_model") || activeModel;
    categoryPromptOverride = getAppSetting("ai_code_prompt");
  } else if (isUrl) {
    activeModel = getAppSetting("ai_url_model") || activeModel;
    categoryPromptOverride = getAppSetting("ai_url_prompt");
  } else {
    activeModel = getAppSetting("ai_text_model") || activeModel;
    categoryPromptOverride = getAppSetting("ai_text_prompt") || getAppSetting("ai_system_prompt");
  }

  // API Key & Headers (shared chain — see resolveAiApiKey)
  let apiKey = resolveAiApiKey();
  if (typeof apiKey === "string") apiKey = apiKey.trim();
  const explicitCustomBase = config && config.provider === "custom" &&
    (getAppSetting("ai_base_url") || getAppSetting("ai_endpoint"));
  const isLocalEndpoint = config && (
    config.endpoint.includes("127.0.0.1") ||
    config.endpoint.includes("localhost")
  );

  if (!apiKey && !isLocalEndpoint && !explicitCustomBase && config.provider !== "ollama" && config.provider !== "lmstudio") {
    console.error("ERROR: AI API Key not configured for cloud provider");
    logServerEvent(
      "warn",
      "ai",
      `request skipped: no API key for provider=${config.provider}`,
      `endpoint=${config.endpoint}`
    );
    return;
  }

  const headers = { "Content-Type": "application/json" };
  if (apiKey && String(apiKey).trim().length > 0) {
    headers["Authorization"] = `Bearer ${String(apiKey).trim()}`;
  }
  if (config.provider === "openrouter" || config.endpoint.includes("openrouter")) {
    headers["HTTP-Referer"] = "https://github.com/AndrianBalanescu/clipboardApp";
    headers["X-Title"] = "ClipboardApp";
  }

  let systemInstruction = "You are a JSON generator. Output ONLY valid JSON, no other text.";
  if (categoryPromptOverride && categoryPromptOverride.trim().length > 0) {
    systemInstruction = categoryPromptOverride.trim() + "\nOutput ONLY valid JSON, no other text.";
  }

  const supportsSystemMessage = !activeModel.includes("gemma-3-27b-it") &&
                                 !activeModel.includes("gemma-3") &&
                                 !activeModel.includes("gemma-2");

  let requestBody;
  if (config.endpoint.endsWith("/api/generate")) {
    requestBody = {
      model: activeModel,
      prompt: systemInstruction + "\n\n" + unifiedPrompt + contentForAI,
      stream: false,
      format: "json"
    };
    // Ollama-native generate only accepts images via the `images` array —
    // include it whenever pixels are actually being sent. Never issue a
    // silent no-image vision call.
    if (imageBase64) {
      requestBody.images = [imageBase64];
    }
  } else {
    let userContent;
    if (imageBase64) {
      const imagePrompt = supportsSystemMessage
        ? unifiedPrompt + "[IMAGE]"
        : systemInstruction + "\n\n" + unifiedPrompt + "[IMAGE]";
      // imageFormat is derived from the stored filename's MIME at read time.
      userContent = [
        { type: "text", text: imagePrompt },
        { type: "image_url", image_url: { url: `data:image/${imageFormat};base64,${imageBase64}` } }
      ];
      console.log(`🖼️ Sending image to AI (format: ${imageFormat}, size: ${imageBase64.length} chars)`);
    } else {
      userContent = supportsSystemMessage
        ? unifiedPrompt + contentForAI
        : systemInstruction + "\n\n" + unifiedPrompt + contentForAI;
    }

    const messages = [];
    if (supportsSystemMessage) {
      messages.push({ role: "system", content: systemInstruction });
    }
    messages.push({ role: "user", content: userContent });

    requestBody = {
      model: activeModel,
      messages: messages
    };
    // Reasoning effort applies only to chat-completions endpoints; "off"
    // maps to the OpenAI-compatible "none" value.
    requestBody.reasoning_effort = reasoningEffortSetting();
  }

  // Make API call with retry. Two models are attempted in order: the primary
  // active model, then the user-configured fallback (app_settings
  // "ai_fallback_model") when it is set and differs. A dead/renamed/rate-limited
  // primary model no longer means the analysis is simply lost.
  const modelsToTry = [activeModel];
  const fallbackModel = String(getAppSetting("ai_fallback_model") || "").trim();
  if (!imageBase64 && fallbackModel && fallbackModel !== activeModel) {
    modelsToTry.push(fallbackModel);
  }

  for (let modelIndex = 0; modelIndex < modelsToTry.length; modelIndex++) {
    const modelToUse = modelsToTry[modelIndex];
    const isFallback = modelIndex > 0;
    // The text/image request bodies were built for activeModel; only the model
    // name changes per attempt, so override it in place.
    if (requestBody && typeof requestBody === "object") {
      requestBody.model = modelToUse;
    }

    let attempts = 0;
    const maxAttempts = 2;

    while (attempts < maxAttempts) {
      attempts++;
      console.log(
        `🚀 AI API call (Attempt ${attempts}/${maxAttempts}) using model ${modelToUse}` +
          (isFallback ? " [FALLBACK]" : "")
      );

      // Server-side observability: every outbound AI request is recorded in
      // app_logs (status + latency) so the Flutter Logs tab shows hook traffic.
      const requestStartedAt = Date.now();
      const requestLabel =
        `POST ${config.endpoint} · model=${modelToUse}` +
        (isFallback ? " · fallback" : "");

      try {
        const response = $http.send({
          method: "POST",
          url: config.endpoint,
          headers: headers,
          body: JSON.stringify(requestBody),
          timeout: 60
        });
        const elapsedMs = Date.now() - requestStartedAt;

        if (response.statusCode === 200 && response.json) {
          let aiResponse = "";
          if (response.json.choices && response.json.choices[0]?.message?.content) {
            aiResponse = response.json.choices[0].message.content;
          } else if (response.json.response) {
            aiResponse = response.json.response;
          }

          console.log("📥 AI Response received, length:", (aiResponse || "").length);

          const result = parseAiResponse(aiResponse);

          if (result) {
            // Merge into a FRESHLY loaded persisted record before saving: the
            // in-memory snapshot may be stale (triage / embedding writers can
            // update the record between load and here), and a blind
            // record.set("ai", result) erases unrelated ai metadata such as
            // _embedding.
            const freshRecord = $app.findRecordById(record.collection().id, record.id);
            const existingAi = aiObjectOf(freshRecord.get("ai"));
            const mergedAi = Object.assign({}, existingAi || {}, result);
            freshRecord.set("ai", mergedAi);
            $app.save(freshRecord);

            console.log(`✅ AI analysis saved for record:`, record.id);
            console.log(`   Model:`, modelToUse, isFallback ? "(fallback)" : "");
            console.log(`   Keys:`, Object.keys(result).join(", "));
            logServerEvent(
              "info",
              "ai",
              `HTTP 200 in ${elapsedMs}ms · ${requestLabel}`,
              `record=${record.id} keys=${Object.keys(result).join(",")}`
            );
            return true;
          } else {
            console.error("Failed to parse AI response");
            logServerEvent(
              "warn",
              "ai",
              `HTTP 200 but unparseable response in ${elapsedMs}ms · ${requestLabel}`,
              String(response.raw || "").substring(0, 400)
            );
          }
        } else if (response.statusCode === 429 && attempts < maxAttempts) {
          // No busy-wait: the queue-level re-enqueue spaces further retries across cron ticks.
          console.warn("Rate limited, retrying...");
          logServerEvent(
            "warn",
            "ai",
            `HTTP 429 rate limited in ${elapsedMs}ms · ${requestLabel}`,
            String(response.raw || "").substring(0, 400)
          );
          continue;
        } else {
          console.error(`API Error: ${response.statusCode}`, response.raw);
          logServerEvent(
            "error",
            "ai",
            `HTTP ${response.statusCode} in ${elapsedMs}ms · ${requestLabel}`,
            String(response.raw || "").substring(0, 600)
          );
        }
      } catch (err) {
        console.error(`Request error: ${err}`);
        logServerEvent(
          "error",
          "ai",
          `request failed after ${Date.now() - requestStartedAt}ms · ${requestLabel}`,
          String(err && err.message ? err.message : err)
        );
      }
    }

    if (isFallback) {
      console.error(`❌ Fallback model ${modelToUse} also failed`);
    } else {
      console.warn(`⚠️ Primary model ${modelToUse} failed; trying fallback if configured`);
    }
  }

  console.error("❌ AI analysis failed after all attempts (primary + fallback)");
  logServerEvent(
    "error",
    "ai",
    `analysis failed after all attempts · endpoint=${config.endpoint}`,
    `tried models: ${modelsToTry.join(", ")}`
  );
  return false;
}

// ============================================================================
// BACKGROUND AI QUEUE (app_settings key "ai_queue")
// ============================================================================

// Max background attempts per record before it is dropped from the queue.
// Prevents permanent failures (bad key, 401, oversized content) from
// re-enqueueing forever and burning API credits every minute.
const MAX_AI_RETRIES = 3;

/**
 * Enqueue a clipboard record id for background AI analysis.
 * Cheap, synchronous, no network — safe to call on the copy request path.
 * Deduplicates so repeated copies of the same item don't pile up.
 *
 * Queue items are plain string ids (legacy/attempt 0) or objects
 * { id: string, retries: number }. Cap: MAX_AI_RETRIES.
 *
 * @param {string} recordId
 * @returns {boolean} true if enqueued (or already queued)
 */
function enqueueAiAnalysis(recordId) {
  if (!recordId) return false;
  try {
    let queue = [];
    const raw = getAppSetting("ai_queue");
    if (Array.isArray(raw)) {
      queue = raw;
    } else if (typeof raw === "string" && raw.trim()) {
      try { queue = JSON.parse(raw); } catch (_) { queue = []; }
    }
    const idOf = (it) => (typeof it === "string" ? it : it && it.id);
    for (let i = 0; i < queue.length; i++) {
      if (idOf(queue[i]) === recordId) return true;
    }
    queue.push(recordId);
    setAppSetting("ai_queue", JSON.stringify(queue));
    return true;
  } catch (e) {
    console.error(`enqueueAiAnalysis failed for ${recordId}: ${e.message || e}`);
    return false;
  }
}

/**
 * Write an app_settings value (string key, JSON-encoded value).
 * Creates the row if missing.
 */
/**
 * Record a server-side event in the app_logs collection so the Flutter app can
 * surface it in its in-app Logs tab (bottom-left diagnostics panel). This is
 * how "in PocketBase we do [have logs], but in Flutter?!" is answered: hook
 * outcomes land in the same viewer as client-side logs.
 *
 * Never throws and never logs secrets — callers pass endpoint/model/status and
 * a short body snippet only. If the collection is missing (migration not yet
 * applied) the event degrades to the PocketBase console.
 */
function logServerEvent(level, tag, message, details) {
  try {
    const collection = $app.findCollectionByNameOrId("app_logs");
    const rec = new Record(collection);
    rec.set("level", String(level || "info").substring(0, 20));
    rec.set("tag", String(tag || "server").substring(0, 60));
    rec.set("message", String(message || "").substring(0, 4000));
    rec.set("details", String(details || "").substring(0, 8000));
    $app.save(rec);
  } catch (e) {
    console.log(
      `[app_logs] ${level}/${tag}: ${message}`,
      e && e.message ? e.message : e
    );
  }
}

function setAppSetting(key, value) {
  try {
    let record = null;
    try {
      record = $app.findFirstRecordByFilter("app_settings", `key = "${key}"`);
    } catch (_) { /* not found */ }
    if (record) {
      record.set("value", value);
      $app.save(record);
    } else {
      const collection = $app.findCollectionByNameOrId("app_settings");
      record = new Record(collection);
      record.set("key", key);
      record.set("value", value);
      $app.save(record);
    }
  } catch (e) {
    console.error(`setAppSetting("${key}") failed: ${e.message || e}`);
  }
}

/**
 * Strict app_settings write: unlike setAppSetting, persistence failures
 * PROPAGATE to the caller. Backfill state must never be reported as
 * "started" when the progress row failed to persist — the state row IS the
 * backfill job.
 */
function setAppSettingStrict(key, value) {
  let record = null;
  try {
    record = $app.findFirstRecordByFilter("app_settings", `key = "${key}"`);
  } catch (_) {
    record = null;
  }
  if (record) {
    record.set("value", value);
    $app.save(record); // save errors propagate
  } else {
    const collection = $app.findCollectionByNameOrId("app_settings");
    record = new Record(collection);
    record.set("key", key);
    record.set("value", value);
    $app.save(record);
  }
}

/**
 * Drain up to [maxItems] clipboard ids from the ai_queue and run AI analysis
 * on each. Called from the aiQueueDrain cron — never from the request path.
 */
function drainAiQueue(maxItems) {
  if (!isAiEnabled()) return;

  // Cheap pre-check: skip if cloud provider has no key configured
  let apiKey = resolveAiApiKey();
  if (!apiKey) {
    let provider = getAppSetting("ai_provider");
    provider = provider ? String(provider).trim().toLowerCase() : "";
    const isLocal = provider === "ollama" || provider === "lmstudio";
    const config = getAiConfig();
    const endpoint = config ? String(config.endpoint || "") : "";
    const isLocalEndpoint = endpoint.indexOf("127.0.0.1") !== -1 || endpoint.indexOf("localhost") !== -1;
    const customBase = getAppSetting("ai_base_url") || getAppSetting("ai_endpoint");
    const isExplicitCustom = provider === "custom" && !!customBase;
    if (!isLocal && !isLocalEndpoint && !isExplicitCustom) {
      return;
    }
  }

  let queue = [];
  const raw = getAppSetting("ai_queue");
  if (Array.isArray(raw)) {
    queue = raw;
  } else if (typeof raw === "string" && raw.trim()) {
    try { queue = JSON.parse(raw); } catch (_) { queue = []; }
  }
  if (!queue.length) return;

  const batch = queue.slice(0, maxItems);
  const remaining = queue.slice(maxItems);
  const failures = [];

  for (const item of batch) {
    const recordId = typeof item === "string" ? item : item && item.id;
    const retries = typeof item === "object" && item ? item.retries || 0 : 0;
    if (!recordId) continue;

    let record = null;
    try {
      record = $app.findRecordById("clipboard", recordId);
    } catch (_) {
      console.warn(`drainAiQueue: record ${recordId} no longer exists, dropping`);
      continue;
    }
    try {
      const outcome = triggerAiAnalysis(record);
      if (typeof outcome === "string") {
        // Explicit skip (AI disabled / no prompts / unsuitable payload).
        // Retrying can never succeed — drop immediately instead of burning
        // queue retries on a permanently-unanalyzable item.
        console.warn(`drainAiQueue: record ${recordId} skipped (${outcome})`);
        logServerEvent("warn", "ai", `record ${recordId} skipped`, outcome);
        continue;
      }
      if (!outcome) {
        if (retries + 1 < MAX_AI_RETRIES) {
          failures.push({ id: recordId, retries: retries + 1 });
        } else {
          console.warn(`drainAiQueue: record ${recordId} dropped after ${MAX_AI_RETRIES} attempts`);
        }
      }
    } catch (err) {
      console.error(`drainAiQueue: analysis error for ${recordId}: ${err.message || err}`);
      if (retries + 1 < MAX_AI_RETRIES) {
        failures.push({ id: recordId, retries: retries + 1 });
      } else {
        console.warn(`drainAiQueue: record ${recordId} dropped after ${MAX_AI_RETRIES} attempts`);
      }
    }
  }

  setAppSetting("ai_queue", JSON.stringify(remaining.concat(failures)));
}

// ============================================================================
// EMBEDDINGS GENERATION (Semantic Search Foundation)
// ============================================================================

/**
 * Generate an embedding vector for later semantic search.
 *
 * Uses OpenRouter's embeddings API (openai-compatible). The embedding is stored
 * alongside other AI results in the `ai` field under the `_embedding` key.
 *
 * DESIGN: non-blocking per item — failures are logged but never block the
 * main analysis pipeline. The embedding is useful even if stale.
 *
 * @param {string} text - Clipboard text content (first 8K chars)
 * @param {string} apiKey - OpenRouter API key
 * @returns {number[]|null} - Embedding vector (1536-d for text-embedding-3-small)
 */
function generateEmbedding(text, apiKey) {
  if (!text) return null;

  let embeddingEndpoint = getAppSetting("ai_embedding_endpoint") || getAppSetting("embedding_base_url");
  let embeddingModel = getAppSetting("ai_embedding_model") || getAppSetting("embedding_model") || "BAAI/bge-m3";
  let embeddingApiKey = getAppSetting("ai_embedding_api_key") || apiKey;

  if (!embeddingEndpoint) {
    const aiConfig = getAiConfig();
    if (aiConfig && aiConfig.endpoint) {
      embeddingEndpoint = aiConfig.endpoint.replace(/\/chat\/completions\/?$/, "/embeddings");
    } else {
      embeddingEndpoint = "https://openrouter.ai/api/v1/embeddings";
    }
  }

  const isLocal = embeddingEndpoint.includes("127.0.0.1") || embeddingEndpoint.includes("localhost");
  if (!embeddingApiKey && !isLocal && embeddingEndpoint.includes("openrouter")) {
    embeddingApiKey = $os.getenv("OPENROUTER_API_KEY");
  }

  const input = text.length > 8000 ? text.substring(0, 8000) : text;

  try {
    const headers = { "Content-Type": "application/json" };
    if (embeddingApiKey && String(embeddingApiKey).trim().length > 0) {
      headers["Authorization"] = `Bearer ${String(embeddingApiKey).trim()}`;
    }

    let url = String(embeddingEndpoint).trim().replace(/\/+$/, "");
    if (!url.endsWith("/embeddings")) {
      url = url.endsWith("/v1") ? `${url}/embeddings` : `${url}/v1/embeddings`;
    }

    const response = $http.send({
      method: "POST",
      url: url,
      headers: headers,
      body: JSON.stringify({
        model: embeddingModel,
        input: input
      }),
      timeout: 15
    });

    if (response.statusCode === 200 && response.json) {
      const embedding = response.json.data?.[0]?.embedding || response.json.embedding;
      if (embedding && Array.isArray(embedding)) {
        console.log(`📐 Embedding generated (${embedding.length}-d) with model ${embeddingModel}`);
        return embedding;
      }
    }

    // Support Ollama native /api/embeddings format if endpoint is on port 11434
    if (url.includes("11434")) {
      const ollamaUrl = "http://127.0.0.1:11434/api/embeddings";
      const ollamaResp = $http.send({
        method: "POST",
        url: ollamaUrl,
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          model: embeddingModel,
          prompt: input
        }),
        timeout: 15
      });
      if (ollamaResp.statusCode === 200 && ollamaResp.json?.embedding) {
        return ollamaResp.json.embedding;
      }
    }

    console.warn(`Embedding API returned ${response.statusCode}, skipping`);
    return null;
  } catch (err) {
    console.warn(`Embedding request failed (non-fatal): ${err.message || err}`);
    logServerEvent(
      "warn",
      "embedding",
      `embedding request failed · model=${embeddingModel}`,
      String(err && err.message ? err.message : err)
    );
    return null;
  }
}

// CUSTOM SINGLE PROMPT EXECUTION
// ============================================================================

/**
 * Execute a single custom prompt on a record
 * Used for manual prompt execution from the UI
 */
function executeCustomPrompt(record, promptName, promptText) {
  if (!isAiEnabled()) {
    console.log("AI is disabled");
    return null;
  }

  console.log(`🎯 Executing custom prompt "${promptName}" for record:`, record.id);

  const config = getAiConfig();
  if (!config) return null;

  const clipboardText = record.get("text") || "";
  
  const headers = { "Content-Type": "application/json" };
  // Use the configured credential chain (app_settings → env), the same one the
  // analysis path uses. Hardcoding OPENROUTER_API_KEY sent no usable credential
  // for any other provider and failed every manual prompt on a custom endpoint.
  const apiKey = resolveAiApiKey();
  if (typeof apiKey === "string" && apiKey.length > 0) {
    headers["Authorization"] = `Bearer ${apiKey}`;
  } else if (config.provider === "openai" || config.provider === "openrouter") {
    console.error(`ERROR: no AI API key configured for provider ${config.provider}`);
    return null;
  }
  // Local/self-hosted endpoints (custom, ollama, lmstudio, vllm, omniroute)
  // legitimately need no key; a missing key must not block them.

  const fullPrompt = `${promptText}

Return your response as JSON: { "${promptName}": <your response> }

Content to analyze:
"${clipboardText}"`;

  const requestBody = {
    model: config.model,
    messages: [{ role: "user", content: fullPrompt }],
    reasoning_effort: reasoningEffortSetting()
  };

  try {
    const response = $http.send({
      method: "POST",
      url: config.endpoint,
      headers: headers,
      body: JSON.stringify(requestBody),
      timeout: 60
    });

    if (response.statusCode === 200 && response.json) {
      const aiResponse = response.json.choices[0].message.content;
      const result = parseAiResponse(aiResponse);
      
      if (result) {
        // Merge with the persisted 'ai' field (byte-view safe — spreading a
        // raw byte array from record.get() would corrupt the stored JSON).
        const existingAi = aiObjectOf(record.get("ai")) || {};
        const updatedAi = Object.assign({}, existingAi, result);
        record.set("ai", updatedAi);
        $app.save(record);
        
        console.log(`✅ Custom prompt "${promptName}" saved`);
        return result;
      }
    }
  } catch (err) {
    console.error(`Custom prompt error: ${err}`);
    logServerEvent(
      "error",
      "prompt",
      `custom prompt "${promptName}" request failed · model=${config.model}`,
      String(err && err.message ? err.message : err)
    );
  }

  return null;
}

// ============================================================================
// copied_at sanitizer
//
// The clipboard.copied_at json field has historically been corrupted by
// double-encoding: the stored value can end up as an array of CHARACTER
// CODES of the original JSON string (e.g. [91, 34, 50, ...] for
// '["2026-..."]'), which made the UI "copied times" badge show counts like
// 33/59/174 instead of the real number of copies.
//
// This normalizer:
//   1. Recovers char-code arrays by decoding them back to the JSON text and
//      re-parsing (data self-heals on the next write).
//   2. Drops char codes / stray numeric noise embedded in otherwise-valid
//      arrays (leading [91,34,...] prefixes mixed with real timestamps).
//   3. Accepts JsonRaw byte-arrays the JSVM returns from record.get().
//
// Always returns a plain JS array of ISO strings (or [] on total garbage).
// ============================================================================
function normalizeCopiedAt(raw) {
  let arr = [];

  const isCharCode = (v) =>
    (typeof v === 'number' && Number.isInteger(v) && v >= 0 && v < 128) ||
    (typeof v === 'string' && /^\d{1,3}$/.test(v.trim()) && Number(v) < 128);

  if (Array.isArray(raw)) {
    arr = raw;
  } else if (typeof raw === 'string' && raw.trim().length > 0) {
    try {
      const parsed = JSON.parse(raw);
      arr = Array.isArray(parsed) ? parsed : [parsed];
    } catch (_) {
      arr = [raw];
    }
  } else if (raw !== null && raw !== undefined) {
    // Unknown object type (types.JsonRaw etc.) — try string coercion
    try {
      const parsed = JSON.parse(String(raw));
      arr = Array.isArray(parsed) ? parsed : [parsed];
    } catch (_) {
      arr = [];
    }
  }

  // Mixed arrays: leading char-code garbage followed by real timestamps.
  const real = [];
  let codeBuffer = [];
  const flushCodes = () => {
    if (codeBuffer.length === 0) return;
    try {
      // Strip control noise (NUL bytes etc.) the corruption appended after
      // the closing bracket; it would otherwise break JSON.parse.
      const text = codeBuffer
        .map((c) => String.fromCharCode(c))
        .join('')
        .replace(/[\u0000-\u001f]/g, '');
      const decoded = JSON.parse(text);
      const recovered = Array.isArray(decoded) ? decoded : [decoded];
      for (const r of recovered) {
        if (looksLikeIsoDate(r)) real.push(r);
      }
    } catch (_) {
      // Not decodable text — genuine garbage, drop it.
    }
    codeBuffer = [];
  };
  for (const v of arr) {
    if (isCharCode(v)) {
      codeBuffer.push(Number(v));
      continue;
    }
    flushCodes();
    if (looksLikeIsoDate(v)) {
      real.push(v);
    }
  }
  flushCodes();

  // Dedupe (corruption replays could double-append identical stamps).
  return [...new Set(real)];
}

// Date.parse('91') / Date.parse('0') parse as years in the JSVM — that kept
// char-code debris like '91','34' alive as "valid dates" during repair.
// Require an ISO-8601-shaped string instead of trusting Date.parse alone.
function looksLikeIsoDate(s) {
  if (typeof s !== 'string') return false;
  const v = s.trim();
  if (!/^\d{4}-\d{2}-\d{2}([T\s]\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}:?\d{2})?)?$/.test(v)) {
    return false;
  }
  return !isNaN(Date.parse(v));
}

function stringifyCanonical(obj) {
  if (obj === null || typeof obj !== 'object') {
    return JSON.stringify(obj);
  }

  if (Array.isArray(obj)) {
    return '[' + obj.map(item => stringifyCanonical(item)).join(',') + ']';
  }

  const keys = Object.keys(obj).sort();
  const sortedPairs = keys.map(key => {
    return JSON.stringify(key) + ':' + stringifyCanonical(obj[key]);
  });

  return '{' + sortedPairs.join(',') + '}';
}

/**
 * Prune the oldest records from the clipboard collection when the count exceeds
 * the configured history_limit app setting. Prevents unbounded DB growth —
 * the same memory leak Maccy users report (#384, #1080).
 *
 * Called after each create in the hook. Cheap since it only deletes when over
 * the cap; PocketBase filter-delete is efficient.
 *
 * @param {number} limit - Max records to keep (0 = unlimited)
 * @returns {number} Number of records deleted
 */
/**
 * Repair sweep: find clipboard records whose copied_at json field is
 * corrupted (char-code arrays of garbage / digit debris) and rewrite them
 * with the recovered, sanitized timestamp list.
 *
 * IMPORTANT: inside the JSVM, record.get() on a json field returns the RAW
 * BYTES of the stored JSON (a numeric byte array — [91,34,...] for
 * '["2026-..."]'), so raw element types CANNOT distinguish healthy from
 * corrupted values. Instead we normalize (which decodes the byte view) and
 * only write back when the round-trip actually changes the stored JSON.
 * Idempotent and cheap: on a healthy DB it saves nothing.
 */
function repairCopiedAtCorruption(limit) {
  try {
    const collection = $app.findCollectionByNameOrId('clipboard');
    // Bound the scan: an unbounded full-table walk every minute (the previous
    // wiring) competes with clipboard writes on the single-threaded JSVM.
    // Newest records are the ones that matter for the timeline; the caller
    // runs this hourly with an explicit cap.
    const maxScan =
      Number.isFinite(limit) && limit > 0 ? Math.floor(limit) : 2000;
    const raw = $app.findRecordsByFilter(
      collection.id,
      '',
      '-created_at',
      maxScan,
      0
    );
    let repaired = 0;
    for (const record of raw) {
      const copiedAt = record.get('copied_at');
      if (copiedAt === null || copiedAt === undefined) continue;

      // The JSVM hands us the raw stored bytes. The canonical stored form of
      // a healthy array is exactly JSON.stringify(<ISO string array>) — so
      // decode the byte view to text and compare. Only rewrite on mismatch.
      const sanitized = normalizeCopiedAt(copiedAt);
      const canonical = JSON.stringify(sanitized);
      let storedText = null;
      try {
        storedText = Array.isArray(copiedAt)
          ? copiedAt.map((c) => String.fromCharCode(Number(c))).join('')
          : String(copiedAt);
      } catch (_) {
        storedText = null;
      }
      if (storedText === canonical) continue; // healthy, no-op
      record.set('copied_at', canonical);
      $app.save(record);
      repaired++;
    }
    if (repaired > 0) {
      console.log(`repairCopiedAtCorruption: repaired ${repaired} corrupted records`);
    }
    return repaired;
  } catch (e) {
    console.log(`repairCopiedAtCorruption: error: ${e.message}`);
    return 0;
  }
}

function pruneOldRecords(limit) {
  // If no explicit limit given, read from app_settings
  if (!limit) {
    try {
      const setting = getAppSetting('history_limit');
      if (setting !== null && setting !== undefined) {
        limit = parseInt(setting, 10);
        if (isNaN(limit) || limit < 0) limit = 0;
      }
    } catch (e) {
      console.log(`pruneOldRecords: could not read history_limit: ${e.message}`);
    }
  }
  if (!limit || limit <= 0) return 0;

  try {
    const collection = $app.findCollectionByNameOrId('clipboard');
    // O(1) count instead of loading every record into the VM.
    const total = $app.countRecords('clipboard');
    if (total <= limit) return 0;

    const excess = total - limit;
    // Oldest records (clipboard schema uses created_at, not created)
    let oldest = [];
    try {
      oldest = $app.findRecordsByFilter(
        collection.id, '', '+created_at', excess, 0
      );
    } catch (_) {
      // Fallback in case schema uses created or id
      try {
        oldest = $app.findRecordsByFilter(
          collection.id, '', '+created', excess, 0
        );
      } catch (e2) {
        oldest = $app.findRecordsByFilter(
          collection.id, '', '+id', excess, 0
        );
      }
    }

    let deleted = 0;
    for (const record of oldest) {
      try {
        $app.delete(record);
        deleted++;
      } catch (e) {
        console.log(`pruneOldRecords: failed to delete ${record.id}: ${e.message}`);
      }
    }

    if (deleted > 0) {
      console.log(`pruneOldRecords: deleted ${deleted} oldest (limit=${limit}, had=${total})`);
    }
    return deleted;
  } catch (e) {
    console.log(`pruneOldRecords: error: ${e.message}`);
    return 0;
  }
}

// ============================================================================
// EXPORTS
// ============================================================================

module.exports = {
  hello,
  getAppSetting,
  isAiEnabled,
  getAiPrompts,
  getAiConfig,
  triggerAiAnalysis,
  executeCustomPrompt,
  parseAiResponse,
  parseLenientJson,
  stringifyCanonical,
  normalizeCopiedAt,
  repairCopiedAtCorruption,
  pruneOldRecords,
  generateEmbedding,
  enqueueAiAnalysis,
  drainAiQueue,
  setAppSetting,
  parseJsonField,
  aiObjectOf,
  startAiBackfill,
  drainAiBackfill,
  cancelAiBackfill,
  getAiBackfillProgress,
  getAiAnalysisCoverage
};
