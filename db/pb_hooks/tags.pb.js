// Tag names must be unique, ignoring case and surrounding whitespace.
//
// Starter tags are seeded on first run by whichever window opens first. The main
// window and the Settings window are separate Flutter engines with no shared
// state, so both can attempt to create "Skills" at the same moment; a
// client-side read-then-create check cannot close that race. This hook runs on
// the server for every create and update, so the guarantee does not depend on
// client behaviour.
//
// The helper is required *inside* each handler on purpose. PocketBase's JSVM
// does not expose top-level bindings to the handler callback: both a plain
// function declaration and a module captured at file scope resolved to
// `ReferenceError` when the request handler actually ran.

onRecordCreateRequest((e) => {
    const name = String(e.record.get("name") || "").trim();
    if (!name) {
        e.next();
        return;
    }

    const tagUtils = require(`${__hooks}/tag_utils.js`);
    const conflict = tagUtils.findTagByName(name, e.record.id);
    if (conflict) {
        throw new BadRequestError(
            'A tag named "' + conflict.getString("name") + '" already exists.',
        );
    }
    e.next();
}, "tags");

onRecordUpdateRequest((e) => {
    const name = String(e.record.get("name") || "").trim();
    if (!name) {
        e.next();
        return;
    }

    const tagUtils = require(`${__hooks}/tag_utils.js`);
    const conflict = tagUtils.findTagByName(name, e.record.id);
    if (conflict) {
        throw new BadRequestError(
            'A tag named "' + conflict.getString("name") + '" already exists.',
        );
    }
    e.next();
}, "tags");
