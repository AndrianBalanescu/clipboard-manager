/// <reference path="../pb_data/types.d.ts" />

// Dedicated TODO list. Kept OUT of the `clipboard` collection on purpose:
// clipboard records are pruned by history_limit (every minute, see
// utils.js pruneOldRecords) and by retention_days (deleteClipboardItemsOlderThan),
// neither of which spares favorites or tags. A task stored as a flag on a clip
// would silently disappear days later, so each task owns a snapshot of the clip
// content and survives the original clip being pruned.
//
// clip_id is an optional pointer back to the originating clipboard record for
// "show source clip"; the content copy is authoritative for the task itself.
migrate(
  (app) => {
    const usersCollection = app.findCollectionByNameOrId("users");
    if (!usersCollection) {
      console.error("ERROR: users collection not found");
      return;
    }
    const usersCollectionId = usersCollection.id;

    const clipboardCollection = app.findCollectionByNameOrId("clipboard");
    const clipboardCollectionId = clipboardCollection
      ? clipboardCollection.id
      : null;

    const todosCollection = new Collection({
      name: "todos",
      type: "base",
      system: false,
      // Local single-user app: the desktop client authenticates as superuser
      // before touching PocketBase (same rule style as the other collections).
      listRule: "@request.auth.id != ''",
      viewRule: "@request.auth.id != ''",
      createRule: "@request.auth.id != ''",
      updateRule: "@request.auth.id != ''",
      deleteRule: "@request.auth.id != ''",
      options: {},
      indexes: [
        "CREATE INDEX idx_todos_status ON todos (status)",
        "CREATE INDEX idx_todos_due_at ON todos (due_at)",
      ],
      fields: [
        {
          name: "title",
          type: "text",
          required: true,
          min: 1,
          max: 200,
        },
        {
          // Snapshot of the clipboard content. Survives clip deletion.
          name: "content",
          type: "text",
          required: false,
          max: 900000,
        },
        {
          name: "status",
          type: "select",
          required: true,
          values: ["open", "doing", "done"],
          maxSelect: 1,
        },
        {
          // 0 = no deadline. Stored as text because PocketBase date fields
          // coerce to its own datetime format; the client parses ISO-8601.
          name: "due_at",
          type: "text",
          required: false,
          max: 40,
        },
        {
          name: "priority",
          type: "number",
          required: false,
          min: 0,
          max: 2,
        },
        {
          // Manual ordering inside a section. Lower sorts first.
          name: "sort_order",
          type: "number",
          required: false,
        },
        {
          name: "done_at",
          type: "text",
          required: false,
          max: 40,
        },
        {
          name: "clip_id",
          type: "relation",
          required: false,
          collectionId: clipboardCollectionId,
          cascadeDelete: false,
          maxSelect: 1,
        },
        {
          name: "user",
          type: "relation",
          required: false,
          collectionId: usersCollectionId,
          cascadeDelete: false,
        },
        {
          name: "created_at",
          type: "autodate",
          onCreate: true,
          onUpdate: false,
        },
        {
          name: "updated_at",
          type: "autodate",
          onCreate: true,
          onUpdate: true,
        },
      ],
    });

    app.save(todosCollection);
    console.log("Created todos collection");
  },
  (app) => {
    // Rollback: drop the todos collection.
    try {
      const todos = app.findCollectionByNameOrId("todos");
      app.delete(todos);
      console.log("Deleted todos collection");
    } catch (e) {
      console.log("Could not delete todos collection:", e);
    }
  }
);
