/// <reference path="../pb_data/types.d.ts" />

/**
 * Migration: Create ai_models collection
 * 
 * This replaces the JSON file approach with a database collection.
 * Models can now be managed through the PocketBase API.
 */

migrate((app) => {
  console.log("🔧 Creating ai_models collection...");
  
  // ====================================================================
  //  AI Models Collection
  // ====================================================================
  const aiModelsCollection = new Collection({
    "name": "ai_models",
    "type": "base",
    "system": false,
    "listRule": "@request.auth.id != ''",
    "viewRule": "@request.auth.id != ''",
    "createRule": "@request.auth.id != ''",
    "updateRule": "@request.auth.id != ''",
    "deleteRule": "@request.auth.id != ''",
    "options": {},
    "indexes": [
      "CREATE UNIQUE INDEX idx_ai_models_provider_model ON ai_models (provider, model_id)"
    ],
    "fields": [
      {
        "name": "provider",
        "type": "select",
        "required": true,
        "values": ["openrouter", "ollama"],
        "maxSelect": 1
      },
      {
        "name": "model_id",
        "type": "text",
        "required": true,
        "min": 1,
        "max": 200
      },
      {
        "name": "name",
        "type": "text",
        "required": true,
        "min": 1,
        "max": 200
      },
      {
        "name": "endpoint",
        "type": "text",
        "required": true,
        "min": 1,
        "max": 500
      },
      {
        "name": "is_default",
        "type": "bool",
        "required": false,
        "options": {}
      },
      {
        "name": "supports_images",
        "type": "bool",
        "required": false,
        "options": {}
      },
      {
        "name": "is_free",
        "type": "bool",
        "required": false,
        "options": {}
      },
      {
        "name": "enabled",
        "type": "bool",
        "required": false,
        "options": {}
      }
    ]
  });
  app.save(aiModelsCollection);
  console.log("✅ Created ai_models collection");

  // Seed default models
  const modelsCollection = app.findCollectionByNameOrId("ai_models");
  
  // Default models data (from pb_hooks/ai_models.json)
  const defaultModels = [
    // OpenRouter models
    {
      provider: "openrouter",
      model_id: "google/gemini-2.0-flash-exp:free",
      name: "Gemini 2.0 Flash (Free)",
      endpoint: "https://openrouter.ai/api/v1/chat/completions",
      is_default: false,
      supports_images: true,
      is_free: true,
      enabled: true
    },
    {
      provider: "openrouter",
      model_id: "google/gemini-2.5-flash-image-preview",
      name: "Gemini 2.5 Flash (Image)",
      endpoint: "https://openrouter.ai/api/v1/chat/completions",
      is_default: false,
      supports_images: true,
      is_free: false,
      enabled: true
    },
    {
      provider: "openrouter",
      model_id: "google/gemini-2.5-flash-lite",
      name: "Gemini 2.5 Flash Lite",
      endpoint: "https://openrouter.ai/api/v1/chat/completions",
      is_default: true,
      supports_images: true,
      is_free: false,
      enabled: true
    },
    {
      provider: "openrouter",
      model_id: "google/gemma-3-27b-it:free",
      name: "Gemma 3 27B (Free)",
      endpoint: "https://openrouter.ai/api/v1/chat/completions",
      is_default: false,
      supports_images: false,
      is_free: true,
      enabled: true
    },
    {
      provider: "openrouter",
      model_id: "x-ai/grok-code-fast-1",
      name: "Grok Code Fast",
      endpoint: "https://openrouter.ai/api/v1/chat/completions",
      is_default: false,
      supports_images: false,
      is_free: false,
      enabled: true
    },
    {
      provider: "openrouter",
      model_id: "openai/gpt-oss-20b:free",
      name: "GPT OSS 20B (Free)",
      endpoint: "https://openrouter.ai/api/v1/chat/completions",
      is_default: false,
      supports_images: false,
      is_free: true,
      enabled: true
    },
    {
      provider: "openrouter",
      model_id: "amazon/nova-2-lite-v1:free",
      name: "Amazon Nova 2 Lite (Free)",
      endpoint: "https://openrouter.ai/api/v1/chat/completions",
      is_default: false,
      supports_images: true,
      is_free: true,
      enabled: true
    },
    {
      provider: "openrouter",
      model_id: "anthropic/claude-3.5-sonnet",
      name: "Claude 3.5 Sonnet",
      endpoint: "https://openrouter.ai/api/v1/chat/completions",
      is_default: false,
      supports_images: true,
      is_free: false,
      enabled: true
    },
    {
      provider: "openrouter",
      model_id: "openai/gpt-4o-mini",
      name: "GPT-4o Mini",
      endpoint: "https://openrouter.ai/api/v1/chat/completions",
      is_default: false,
      supports_images: true,
      is_free: false,
      enabled: true
    },
    {
      provider: "openrouter",
      model_id: "openai/gpt-4o",
      name: "GPT-4o",
      endpoint: "https://openrouter.ai/api/v1/chat/completions",
      is_default: false,
      supports_images: true,
      is_free: false,
      enabled: true
    },
    {
      provider: "openrouter",
      model_id: "meta-llama/llama-3.3-70b-instruct",
      name: "Llama 3.3 70B",
      endpoint: "https://openrouter.ai/api/v1/chat/completions",
      is_default: false,
      supports_images: false,
      is_free: false,
      enabled: true
    },
    {
      provider: "openrouter",
      model_id: "mistralai/mistral-small-3.1-24b-instruct:free",
      name: "Mistral Small 3.1 24B (Free)",
      endpoint: "https://openrouter.ai/api/v1/chat/completions",
      is_default: false,
      supports_images: false,
      is_free: true,
      enabled: true
    },
    // Ollama models
    {
      provider: "ollama",
      model_id: "gemma3:4b",
      name: "Gemma 3 4B",
      endpoint: "http://127.0.0.1:11434/api/generate",
      is_default: false,
      supports_images: true,
      is_free: true,
      enabled: true
    },
    {
      provider: "ollama",
      model_id: "gemma3:1b",
      name: "Gemma 3 1B",
      endpoint: "http://127.0.0.1:11434/api/generate",
      is_default: true,
      supports_images: false,
      is_free: true,
      enabled: true
    },
    {
      provider: "ollama",
      model_id: "gemma3n:latest",
      name: "Gemma 3N Latest",
      endpoint: "http://127.0.0.1:11434/api/generate",
      is_default: false,
      supports_images: false,
      is_free: true,
      enabled: true
    },
    {
      provider: "ollama",
      model_id: "meta-llama/llama-3.3-8b-instruct:free",
      name: "Llama 3.3 8B (Free)",
      endpoint: "http://127.0.0.1:11434/api/generate",
      is_default: false,
      supports_images: false,
      is_free: true,
      enabled: true
    }
  ];

  let createdCount = 0;
  let skippedCount = 0;

  for (const model of defaultModels) {
    try {
      // Check if model already exists
      const existing = app.findFirstRecordByFilter(
        "ai_models",
        `provider = "${model.provider}" && model_id = "${model.model_id}"`
      );
      
      if (existing) {
        skippedCount++;
        continue;
      }
    } catch (e) {
      // Not found - that's fine, we'll create it
    }

    try {
      const record = new Record(modelsCollection);
      record.set("provider", model.provider);
      record.set("model_id", model.model_id);
      record.set("name", model.name);
      record.set("endpoint", model.endpoint);
      record.set("is_default", model.is_default);
      record.set("supports_images", model.supports_images);
      record.set("is_free", model.is_free);
      record.set("enabled", model.enabled);
      app.save(record);
      createdCount++;
    } catch (e) {
      console.log(`⚠️ Could not create model ${model.provider}/${model.model_id}: ${e.message || e}`);
    }
  }

  console.log(`✅ Seeded ${createdCount} AI models (${skippedCount} already existed)`);
  
  // Set default model in app_settings if not already set
  try {
    const appSettingsCollection = app.findCollectionByNameOrId("app_settings");
    if (appSettingsCollection) {
      let aiModelSetting = null;
      try {
        aiModelSetting = app.findFirstRecordByFilter("app_settings", 'key = "ai_model"');
      } catch (e) {
        // Not found - that's fine
      }
      
      // Find the default model for openrouter
      const defaultModelRecord = app.findFirstRecordByFilter(
        "ai_models",
        'provider = "openrouter" && is_default = true && enabled = true'
      );
      
      if (defaultModelRecord && (!aiModelSetting || !aiModelSetting.get("value") || aiModelSetting.get("value") === "")) {
        const defaultModelId = defaultModelRecord.get("model_id");
        if (aiModelSetting) {
          // Update existing setting
          aiModelSetting.set("value", defaultModelId);
          app.save(aiModelSetting);
          console.log(`✅ Set default ai_model in app_settings: ${defaultModelId}`);
        } else {
          // Create new setting
          const newSetting = new Record(appSettingsCollection);
          newSetting.set("key", "ai_model");
          newSetting.set("value", defaultModelId);
          newSetting.set("description", "AI model to use for analysis");
          app.save(newSetting);
          console.log(`✅ Created ai_model setting with default: ${defaultModelId}`);
        }
      }
    }
  } catch (e) {
    console.log(`⚠️ Could not set default ai_model in app_settings: ${e.message || e}`);
  }
  
  console.log("✅ AI models migration completed!");

}, (app) => {
  // Rollback
  console.log("🔄 Rolling back ai_models collection...");
  try {
    const aiModels = app.findCollectionByNameOrId("ai_models");
    app.delete(aiModels);
    console.log("✅ Deleted ai_models collection");
  } catch (e) {
    console.log("⚠️ Could not delete ai_models collection:", e.message || e);
  }
});
