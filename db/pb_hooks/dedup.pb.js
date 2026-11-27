// Dedup: on clipboard create, if same text/file exists -> bump it, reject duplicate
// ponytail: O(n) scan per insert via PocketBase filter; fine for <10k items, switch to hash index if >50k

onRecordCreateRequest((e) => {
    const text = e.record?.get("text");
    const file = e.record?.get("file");

    // nothing to dedup — let it through
    if (!text && !file) {
        e.next();
        return;
    }

    try {
        let existing = null;
        if (text) {
            existing = $app.findFirstRecordByFilter("clipboard", "text = {:text}", { text: text });
        } else if (file) {
            existing = $app.findFirstRecordByFilter("clipboard", "file = {:file}", { file: file });
        }
        if (existing) {
            // same content already exists — bump its timestamp, append to copied_at, reject duplicate
            const utils = require(`${__hooks}/utils.js`);
            const nowIso = new Date().toISOString();
            existing.set("created_at", nowIso);
            existing.set("updated_at", nowIso);

            // Sanitize before appending: recovers char-code-corrupted arrays
            // (e.g. [91,34,50,...]) instead of appending onto garbage, which
            // previously inflated the "copied times" badge massively.
            const copiedAtArray = utils.normalizeCopiedAt(existing.get("copied_at"));
            copiedAtArray.push(nowIso);
            existing.set("copied_at", JSON.stringify(copiedAtArray));

            $app.save(existing);

            // return the existing record so the client treats it as "re-copied to top"
            e.json(200, existing);
            return; // block the create
        }
    } catch (_) {
        // no match or error — let the create proceed
    }

    e.next();
}, "clipboard");
