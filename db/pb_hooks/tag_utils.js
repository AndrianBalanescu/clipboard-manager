/// Tag helpers shared by the tag hooks.
///
/// Kept in a separate module because PocketBase's JSVM does not hoist function
/// declarations inside a `.pb.js` hook file: an inline helper resolved to
/// `ReferenceError: ... is not defined` when the handler ran.

/// Finds an existing tag whose name matches [name] ignoring case and
/// surrounding whitespace, skipping [excludeId] so a tag can be saved without
/// being renamed.
function findTagByName(name, excludeId) {
    const target = String(name || "").trim().toLowerCase();
    if (!target) return null;

    const all = $app.findRecordsByFilter("tags", "", "", 500, 0);
    for (let i = 0; i < all.length; i++) {
        const tag = all[i];
        if (excludeId && tag.id === excludeId) continue;
        const candidate = String(tag.getString("name") || "").trim().toLowerCase();
        if (candidate === target) return tag;
    }
    return null;
}

module.exports = { findTagByName };
