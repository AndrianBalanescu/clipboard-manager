/// <reference path="../pb_data/types.d.ts" />

/**
 * Migration: Add ai_prompts setting for dynamic prompt configuration
 * 
 * NOTE: The 'ai' field must be added manually via PocketBase Admin UI:
 * 1. Go to http://127.0.0.1:8090/_/
 * 2. Click on "clipboard" collection
 * 3. Click "New field" button
 * 4. Select "JSON" type
 * 5. Name it "ai"
 * 6. Set max size to 500000
 * 7. Save
 */

migrate((app) => {
  console.log("🔧 Running AI prompts migration...");
  
  // Add ai_prompts setting if not exists
  try {
    const settingsCollection = app.findCollectionByNameOrId("app_settings");
    
    let promptsRecord = null;
    try {
      promptsRecord = app.findFirstRecordByFilter("app_settings", `key = "ai_prompts"`);
    } catch (e) {
      // Not found - that's fine
    }
    
    if (!promptsRecord) {
      const defaultPrompts = {
        tags: { enabled: true, prompt: "Generate 1-5 relevant lowercase tags as a JSON array.", responseType: "array" },
        summary: { enabled: true, prompt: "Write one clear sentence summarizing this content.", responseType: "string" },
        action: { enabled: true, prompt: "Provide one concise action recommendation in 10 words or less.", responseType: "string" },
      };

      promptsRecord = new Record(settingsCollection);
      promptsRecord.set("key", "ai_prompts");
      promptsRecord.set("value", defaultPrompts);
      promptsRecord.set("description", "AI prompt configurations - add/edit/remove prompts dynamically");
      app.save(promptsRecord);
      console.log("✅ Created ai_prompts setting with default prompts");
    } else {
      console.log("ℹ️ ai_prompts setting already exists");
    }
  } catch (e) {
    console.log("⚠️ Could not create ai_prompts setting:", e.message || e);
  }

  console.log("");
  console.log("⚠️  MANUAL STEP REQUIRED:");
  console.log("   Add 'ai' JSON field to clipboard collection via Admin UI:");
  console.log("   1. Go to http://127.0.0.1:8090/_/");
  console.log("   2. Click 'clipboard' collection → 'New field'");
  console.log("   3. Type: JSON, Name: ai, Max Size: 500000");
  console.log("");
  
}, (app) => {
  console.log("Revert: Manual removal required");
});
