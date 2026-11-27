/// Enforces unique tag names at the database level.
///
/// Starter tags are created on first run by whichever window opens first. The
/// main window and the Settings window run in separate Flutter engines with no
/// shared state, so both can seed the same tag at the same moment. A unique
/// index cannot express the case-insensitive intent on its own, so the real
/// guarantee lives in the tags.pb.js hook; this index is a second layer that
/// catches exact duplicates at the storage level.
///
/// Before adding the index, existing duplicates are collapsed. Duplicates are
/// real here: before this change any two windows could each create "Skills".
/// Clips referencing a duplicate are re-pointed at the surviving tag first so no
/// clip silently loses its tag association.
///
/// Relation fields are read with getStringSlice: `record.get()` returns an
/// opaque value in the JSVM and `.filter()` on it fails at runtime.
migrate((app) => {
  const tags = app.findCollectionByNameOrId("tags");

  try {
    const all = app.findRecordsByFilter("tags", "", "", 1000, 0);
    const keeperByName = {};
    let merged = 0;

    all.forEach((record) => {
      const name = String(record.getString("name") || "").trim().toLowerCase();
      if (!name) return;

      const keeperId = keeperByName[name];
      if (!keeperId) {
        keeperByName[name] = record.id;
        return;
      }

      // Move every clip from the duplicate onto the kept tag.
      const tagged = app.findRecordsByFilter(
        "clipboard",
        'tags_relation ~ "' + record.id + '"',
        "",
        1000,
        0,
      );
      tagged.forEach((clip) => {
        const current = clip.getStringSlice("tags_relation") || [];
        const next = [];
        for (let i = 0; i < current.length; i++) {
          if (current[i] !== record.id) next.push(current[i]);
        }
        if (next.indexOf(keeperId) === -1) next.push(keeperId);
        clip.set("tags_relation", next);
        app.save(clip);
      });

      app.delete(record);
      merged++;
    });

    console.log("Merged " + merged + " duplicate tag(s) before indexing");
  } catch (e) {
    console.log("Tag de-duplication before index creation skipped:", e);
  }

  tags.addIndex("idx_tags_name_unique", true, "name", "");
  app.save(tags);
  console.log("Added unique index on tags.name");
}, (app) => {
  const tags = app.findCollectionByNameOrId("tags");
  tags.removeIndex("idx_tags_name_unique");
  app.save(tags);
});
