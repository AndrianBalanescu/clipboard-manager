/// <reference path="../pb_data/types.d.ts" />

// Server-side event log. The hooks write AI/embedding failures and latencies
// here; the Flutter app subscribes to it and mirrors the records into its
// in-app Logs tab (bottom-left diagnostics panel), so what happens inside
// PocketBase is visible in the app instead of only on the PB console.
migrate(
  (app) => {
    const logsCollection = new Collection({
      name: "app_logs",
      type: "base",
      system: false,
      // Local single-user app: the Flutter client authenticates as superuser,
      // rules kept open so the client can always read/write diagnostics.
      listRule: "",
      viewRule: "",
      createRule: "",
      updateRule: "",
      deleteRule: "",
      options: {},
      indexes: [
        "CREATE INDEX idx_app_logs_created_at ON app_logs (created_at)",
      ],
      fields: [
        {
          name: "level",
          type: "text",
          required: true,
          min: 1,
          max: 20,
        },
        {
          name: "tag",
          type: "text",
          required: true,
          min: 1,
          max: 60,
        },
        {
          name: "message",
          type: "text",
          required: true,
          min: 0,
          max: 4000,
        },
        {
          name: "details",
          type: "text",
          required: false,
          min: 0,
          max: 8000,
        },
        {
          // Project convention: base collections carry their own autodate
          // fields (see 1730500000_create_all_collections.js).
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

    app.save(logsCollection);
    console.log("Created app_logs collection");
  },
  (app) => {
    // Rollback: drop the server-side log collection.
    try {
      const logs = app.findCollectionByNameOrId("app_logs");
      app.delete(logs);
      console.log("Deleted app_logs collection");
    } catch (e) {
      console.log("Could not delete app_logs collection:", e);
    }
  }
);
