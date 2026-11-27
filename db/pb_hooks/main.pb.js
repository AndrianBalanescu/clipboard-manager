onBootstrap((e) => {
  e.next()
  const utils = require(`${__hooks}/utils.js`)
  utils.hello("world from bootstrap! 🤖 🌍 🐮");
  utils.hello("✅ All good here!");
})
// ─────────────────────────────────────────────────────────────────────────
// Background AI analysis queue.
//
// Copy requests only ENQUEUE the record id into app_settings (ai_queue);
// this cron drains the queue so the single-threaded JSVM never blocks the
// copy path on an AI round-trip. pruneOldRecords also runs here instead of
// inline, so history capping never delays a copy either.
// ─────────────────────────────────────────────────────────────────────────
// PocketBase cron only accepts 5-segment expressions or macros (no seconds),
// so the finest drain cadence is every minute.
cronAdd("aiQueueDrain", "* * * * *", () => {
  try {
    const utils = require(`${__hooks}/utils.js`)
    utils.drainAiQueue(3)
    utils.pruneOldRecords()
    // Self-heal any copied_at char-code corruption (idempotent, cheap when clean)
    utils.repairCopiedAtCorruption()
  } catch (err) {
    console.error("aiQueueDrain failed:", err.message || err)
  }
})


// [REMOVED] Cron "hello" that pinged checkago.com every minute — was unused


onRecordUpdateRequest((e) => {
  // e.app
  // e.collection
  // e.record
  // and all RequestEvent fields...
  console.log("On Record Update Request for collection", e.collection , "and record", e.record , e);
  e.next()
}, "agents", "users")


routerAdd("GET", "/hello/{name}", (e) => {
  let name = e.request.pathValue("name");
  return e.json(200, { message: "Hello " + name });
});

routerAdd("GET", "/test2", (e) => {
  let allCollections = $app.findAllCollections();
  return e.json(200, allCollections);
});

// // let collection = $app.findCollectionByNameOrId("example")
// routerAdd("GET", "/test/{zipcode}", (e) => {
//     let zipcode = e.request.pathValue("zipcode")
//     let weight = e.request.pathValue("weight")
//     // get collection zipZones to get the zone by zipcode
//     let collection = $app.findCollectionByNameOrId("zipZones")
//     let record = collection.get(zipcode)
//     let zone = record.get("zone")
//     let rate = record.get("rate")
//     let total = rate * weight

//     // return e.json(200, { "zone": zone, "rate": rate, "total": total })
//     return e.json(200,collection)
//  })

// match "GET example.com/index.html"
// routerAdd("GET", "example.com/index.html", ...)

// match "GET /index.html" (for any host)
routerAdd("GET", "/index.html", (e) => {
  return e.json(200, { message: "Hello World" });
});

routerAdd("GET", "/test.html", (e) => {
  return e.json(200, { message: "Hello World" });
});

onRecordAfterUpdateSuccess((e) => {
  console.log("user updated...", e.record.get("email"));

  e.next();
}, "users");


routerAdd("POST", "/api/clipboard", (e) => {
  // Local-only capture API: refuse unauthenticated writes. The desktop client
  // always carries a superuser token (PocketBase SDK attaches it automatically
  // via authStore). An explicit check closes the previous bypass where
  // $app.save() silently ignored the collection's createRule.
  if (!e.auth) {
    return e.json(401, { error: "Authentication required for clipboard capture." });
  }
  // The desktop client authenticates as the local superuser (service account);
  // its id belongs to _superusers, not users, so skip the user relation for it.
  const isSuperuser = e.auth.collection().name === "_superusers";
  const collection = $app.findCollectionByNameOrId("clipboard");
  const contentType = e.request.header.get("Content-Type") || "";
  const utils = require(`${__hooks}/utils.js`);

  function appendCopiedAt(record) {
    // Sanitize first: recovers char-code-corrupted arrays and drops garbage
    // instead of appending new timestamps onto a corrupted history.
    const utils = require(`${__hooks}/utils.js`);
    const copiedAtArray = utils.normalizeCopiedAt(record.get("copied_at"));
    const nowIso = new Date().toISOString();
    copiedAtArray.push(nowIso);
    record.set("copied_at", JSON.stringify(copiedAtArray));
    record.set("created_at", nowIso);
    record.set("updated_at", nowIso);
  }

  // --- Handle JSON/Text Content ---
  if (contentType.startsWith("application/json")) {
    const data = new DynamicModel({ content: "", source_app: "", group: "", tags_relation: [] });
    e.bindBody(data);
    const originalContent = data.content || "";
    const sourceApp = data.source_app || "";

    if (!originalContent.trim()) {
      return e.json(400, { error: "Content cannot be empty." });
    }

    // Try to parse as JSON first (handles properly quoted JSON).
    let convertedJson = null;
    try {
      convertedJson = JSON.parse(originalContent);
    } catch (_) {
      // Not strict JSON — try lenient parse (unquoted keys, single quotes, trailing commas).
      try {
        // Safe alternative: wrap keys, handle single quotes, strip trailing commas,
        // then parse. This avoids eval/new Function entirely.
        convertedJson = utils.parseLenientJson(originalContent);
      } catch (_2) {
        // Not convertible JSON either — treat as plain text below.
      }
    }

    // Case 1: The content was a convertible JS object/array
    if (typeof convertedJson === 'object' && convertedJson !== null) {
      const jsonStr = utils.stringifyCanonical(convertedJson);
      let existing = null;
      try {
        existing = $app.findFirstRecordByFilter("clipboard", "json = {:json}", { json: jsonStr });
      } catch (err) { /* ignore not found */ }

        // Fallback: scan all records if filter fails (multiline text bug workaround)
        if (!existing) {
            try {
                const allRecords = $app.findRecordsByFilter("clipboard", "", "", 1000, 0);
                for (const record of allRecords) {
                    if (record.get("text") === originalContent) {
                        existing = record;
                        break;
                    }
                }
            } catch (e) { /* ignore */ }
        }

      if (existing) {
        // --- UPDATE EXISTING RECORD ---
        appendCopiedAt(existing);
        $app.save(existing);

        // --- Enqueue background AI analysis ---
        utils.enqueueAiAnalysis(existing.id);

        return e.json(200, { "status": "updated", "id": existing.id });
      } else {
        // --- CREATE NEW RECORD ---
        const newRecord = new Record(collection);
        // Store the canonical string in the json field for reliable searching.
        const nowIso = new Date().toISOString();
        newRecord.set("json", jsonStr);
        newRecord.set("text", originalContent); // Save the original raw text
        newRecord.set("tags", ["json", "text"]);
        newRecord.set("copied_at", JSON.stringify([nowIso]));
        newRecord.set("created_at", nowIso);
        newRecord.set("updated_at", nowIso);
        if (sourceApp) {
          newRecord.set("source_app", sourceApp);
        }
        
        // Set user relation if authenticated
        if (e.auth && !isSuperuser) {
          newRecord.set("user", e.auth.id);
        }
        
        $app.save(newRecord);

        // --- Enqueue background AI analysis ---
        utils.enqueueAiAnalysis(newRecord.id);

        return e.json(200, { "status": "created", "id": newRecord.id });
      }
    }
    // Case 2: The content is plain text
    else {
        // Normalize the text robustly to ensure consistent duplicate checking:
        // 1. Replace all newline variants with a single space.
        // 2. Collapse multiple whitespace characters into a single space.
        // 3. Trim any leading/trailing space from the result.
        const normalizedContent = originalContent.replace(/(\r\n|\n|\r)/gm, " ").replace(/\s+/g, ' ').trim();

        if (!normalizedContent) {
             return e.json(400, { error: "Content cannot be empty after normalization." });
        }

        let existing = null;
        try {
            existing = $app.findFirstRecordByFilter("clipboard", "text = {:text}", { text: originalContent });
        } catch (err) { /* ignore not found */ }

        if (!existing && normalizedContent !== originalContent) {
            try {
                existing = $app.findFirstRecordByFilter("clipboard", "text = {:text}", { text: normalizedContent });
            } catch (err2) { /* ignore not found */ }
        }


      // Workaround: parameterized filters do not reliably match text containing
      // newlines in this PocketBase build; fall back to a bounded JS scan.
      if (!existing) {
            try {
                const allRecords = $app.findRecordsByFilter("clipboard", "", "", 1000, 0);
                for (const record of allRecords) {
                    if (record.get("text") === originalContent) {
                        existing = record;
                        break;
                    }
                }
            } catch (e) { /* ignore */ }
        }

      if (existing) {
          // --- UPDATE EXISTING RECORD ---
          appendCopiedAt(existing);
          $app.save(existing);

        // --- Enqueue background AI analysis ---
        utils.enqueueAiAnalysis(existing.id);

          return e.json(200, { "status": "updated", "id": existing.id });
      } else {
        // --- CREATE NEW RECORD ---
        const newRecord = new Record(collection);
        const nowIso = new Date().toISOString();
        newRecord.set("text", originalContent); // Save the original raw text
        newRecord.set("tags", ["text"]);
        newRecord.set("copied_at", JSON.stringify([nowIso]));
        newRecord.set("created_at", nowIso);
        newRecord.set("updated_at", nowIso);
        if (sourceApp) {
          newRecord.set("source_app", sourceApp);
        }
        
        // Set user relation if authenticated
        if (e.auth && !isSuperuser) {
          newRecord.set("user", e.auth.id);
        }
        
        $app.save(newRecord);

        // --- Enqueue background AI analysis ---
        utils.enqueueAiAnalysis(newRecord.id);

        return e.json(200, { "status": "created", "id": newRecord.id });
      }
    }
  }

  // --- Handle File Content ---
  if (contentType.startsWith("multipart/form-data")) {
    const newRecord = new Record(collection);

    // "file" is the name of the multipart field from the client
    const files = e.findUploadedFiles("file")
    if (files.length === 0) {
      return e.json(400, { "error": "File content cannot be empty." });
    }

    const nowIso = new Date().toISOString();
    newRecord.set("file", files);
    newRecord.set("tags", ["file", "image"]);
    newRecord.set("copied_at", JSON.stringify([nowIso]));
    newRecord.set("created_at", nowIso);
    newRecord.set("updated_at", nowIso);
    
    // Set user relation if authenticated
    if (e.auth && !isSuperuser) {
      newRecord.set("user", e.auth.id);
    }

    try {
      $app.save(newRecord);
      // --- Enqueue background AI analysis ---
      utils.enqueueAiAnalysis(newRecord.id);
      return e.json(200, { "status": "created", "id": newRecord.id });
    } catch (err) {
      return e.json(400, { "error": "Failed to save file record.", "details": err.toString() });
    }
  }

  return e.json(400, { "error": "Invalid content type." });
});

// GET /api/clipboard - DISABLED: Use standard PocketBase API instead
// This endpoint is kept for backward compatibility but returns a helpful error
routerAdd("GET", "/api/clipboard", (e) => {
  return e.json(400, { 
    error: "Please use /api/collections/clipboard/records instead",
    message: "The GET /api/clipboard endpoint is deprecated. Use PocketBase's standard collection API: /api/collections/clipboard/records"
  });
});

// GET /api/clipboard/:id - Get specific clipboard item
routerAdd("GET", "/api/clipboard/:id", (e) => {
  const collection = $app.findCollectionByNameOrId("clipboard");
  const id = e.request.pathValue("id");

  if (!e.auth) {
    return e.json(401, { error: "Authentication required." });
  }

  try {
    const record = $app.dao().findRecordById(collection.id, id);

    if (!e.auth.collection().name.includes("superusers") && record.get("user") !== e.auth.id) {
      return e.json(403, { error: "Access denied" });
    }

    return e.json(200, {
      id: record.id,
      text: record.get("text"),
      json: record.get("json"),
      file: record.get("file"),
      tags: record.get("tags"),
      ai_tags: record.get("ai_tags"),
      copied_at: record.get("copied_at"),
      created_at: record.get("created_at"),
      updated_at: record.get("updated_at"),
      user: record.get("user"),
      tags_relation: record.get("tags_relation"),
      group: record.get("group"),
    });
  } catch (err) {
    return e.json(404, { error: "Clipboard item not found", details: err.toString() });
  }
});

// DELETE /api/clipboard/:id - Delete clipboard item
routerAdd("DELETE", "/api/clipboard/:id", (e) => {
  const collection = $app.findCollectionByNameOrId("clipboard");
  const id = e.request.pathValue("id");

  if (!e.auth) {
    return e.json(401, { error: "Authentication required." });
  }

  try {
    const record = $app.dao().findRecordById(collection.id, id);

    if (!e.auth.collection().name.includes("superusers") && record.get("user") !== e.auth.id) {
      return e.json(403, { error: "Access denied" });
    }

    $app.dao().deleteRecord(record);
    return e.json(200, { status: "deleted", id: id });
  } catch (err) {
    return e.json(404, { error: "Clipboard item not found", details: err.toString() });
  }
});

// POST /api/clipboard/:id/trigger-custom-prompt - Trigger custom prompt for a clipboard item
routerAdd("POST", "/api/clipboard/:id/trigger-custom-prompt", (e) => {
  const collection = $app.findCollectionByNameOrId("clipboard");
  const id = e.request.pathValue("id");
  const utils = require(`${__hooks}/utils.js`);
  
  if (!e.auth) {
    return e.json(401, { error: "Authentication required." });
  }

  try {
    const record = $app.dao().findRecordById(collection.id, id);

    if (!e.auth.collection().name.includes("superusers") && record.get("user") !== e.auth.id) {
      return e.json(403, { error: "Access denied" });
    }

    // Get prompt_id from request body
    const body = e.request.json();
    const promptId = body.prompt_id;
    
    if (!promptId) {
      return e.json(400, { error: "prompt_id is required" });
    }
    
    // Get custom prompt
    const customPromptCollection = $app.findCollectionByNameOrId("user_prompts");
    const customPrompt = $app.dao().findRecordById(customPromptCollection.id, promptId);
    
    // Check if user owns the prompt
    if (!e.auth.collection().name.includes("superusers") && customPrompt.get("user") !== e.auth.id) {
      return e.json(403, { error: "Access denied to custom prompt" });
    }
    
    // Check if prompt is enabled
    if (!customPrompt.get("enabled")) {
      return e.json(400, { error: "Custom prompt is disabled" });
    }
    
    // Trigger custom prompt execution
    utils.triggerCustomPrompt(record, customPrompt);
    
    return e.json(200, { status: "triggered", id: id });
  } catch (err) {
    return e.json(400, { error: "Failed to trigger custom prompt", details: err.toString() });
  }
});


