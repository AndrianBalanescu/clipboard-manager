/// <reference path="../pb_data/types.d.ts" />

migrate((app) => {
  // ====================================================================
  //  App Settings Collection - for storing global app configuration
  // ====================================================================
  const appSettingsCollection = new Collection({
    "name": "app_settings",
    "type": "base",
    "system": false,
    "listRule": "@request.auth.id != ''",
    "viewRule": "@request.auth.id != ''",
    "createRule": "@request.auth.id != ''",
    "updateRule": "@request.auth.id != ''",
    "deleteRule": "@request.auth.id != ''",
    "options": {},
    "indexes": [
      "CREATE UNIQUE INDEX idx_app_settings_key ON app_settings (key)"
    ],
    "fields": [
      {
        "name": "key",
        "type": "text",
        "required": true,
        "min": 1,
        "max": 100
      },
      {
        "name": "value",
        "type": "json",
        "required": false,
        "maxSize": 100000
      },
      {
        "name": "description",
        "type": "text",
        "required": false,
        "min": 0,
        "max": 500
      }
    ]
  });
  app.save(appSettingsCollection);
  console.log("Created app_settings collection");

  // Create default settings
  const settingsCollection = app.findCollectionByNameOrId("app_settings");
  
  const defaultSettings = [
    {
      key: "ai_enabled",
      value: true,
      description: "Enable AI analysis for new clipboard items"
    },
    {
      key: "ai_provider",
      value: "openrouter",
      description: "AI provider: openrouter or ollama"
    },
    {
      key: "openrouter_api_key",
      value: "",
      description: "OpenRouter API key"
    },
    {
      key: "ai_model",
      // Default model will be set from ai_models collection (via migration 1734000000)
      // or selected by user in UI. Leave empty initially.
      value: "",
      description: "AI model to use for analysis"
    },
    {
      key: "history_limit",
      value: 500,
      description: "Maximum number of items to keep in clipboard history"
    },
    {
      key: "retention_days",
      value: 30,
      description: "Auto-delete items older than this many days (0 = never)"
    },
    // Removed legacy prompt/task defaults; use unified ai_prompts instead
  ];

  for (const setting of defaultSettings) {
    try {
      const record = new Record(settingsCollection);
      record.set("key", setting.key);
      record.set("value", setting.value);
      record.set("description", setting.description);
      app.save(record);
      console.log("Created setting: " + setting.key);
    } catch (e) {
      console.log("Setting may already exist: " + setting.key);
    }
  }

  console.log("✅ App settings migration completed!");

}, (app) => {
  // Rollback
  try {
    const appSettings = app.findCollectionByNameOrId("app_settings");
    app.delete(appSettings);
    console.log("Deleted app_settings collection");
  } catch (e) {
    console.log("Could not delete app_settings collection:", e);
  }
});
