/// <reference path="../pb_data/types.d.ts" />

migrate((app) => {
  // Find users collection (created by default in PocketBase)
  const usersCollection = app.findCollectionByNameOrId("users");
  if (!usersCollection) {
    console.error("ERROR: users collection not found");
    return;
  }
  const usersCollectionId = usersCollection.id;

  // ====================================================================
  // Tags Collection
  // ====================================================================
  // Auth-gated: the desktop client always authenticates as the local
  // superuser before touching PocketBase, so "authenticated-only" rules
  // keep a same-machine attacker (or another local user account) out.
  const tagsCollection = new Collection({
    "name": "tags",
    "type": "base",
    "system": false,
    "listRule": "@request.auth.id != ''",
    "viewRule": "@request.auth.id != ''",
    "createRule": "@request.auth.id != ''",
    "updateRule": "@request.auth.id != ''",
    "deleteRule": "@request.auth.id != ''",
    "options": {},
    "fields": [
      {
        "name": "name",
        "type": "text",
        "required": true,
        "min": 1,
        "max": 100
      },
      {
        "name": "color",
        "type": "text",
        "required": false,
        "min": 0,
        "max": 20
      },
      {
        "name": "user",
        "type": "relation",
        "required": false,
        "collectionId": usersCollectionId,
        "cascadeDelete": false
      }
    ]
  });
  app.save(tagsCollection);
  console.log("Created tags collection");

  // ====================================================================
  //  Groups Collection
  // ====================================================================
  const groupsCollection = new Collection({
    "name": "groups",
    "type": "base",
    "system": false,
    "listRule": "@request.auth.id != ''",
    "viewRule": "@request.auth.id != ''",
    "createRule": "@request.auth.id != ''",
    "updateRule": "@request.auth.id != ''",
    "deleteRule": "@request.auth.id != ''",
    "options": {},
    "fields": [
      {
        "name": "name",
        "type": "text",
        "required": true,
        "min": 1,
        "max": 100
      },
      {
        "name": "description",
        "type": "text",
        "required": false,
        "min": 0,
        "max": 500
      },
      {
        "name": "color",
        "type": "text",
        "required": false,
        "min": 0,
        "max": 20
      },
      {
        "name": "user",
        "type": "relation",
        "required": false,
        "collectionId": usersCollectionId,
        "cascadeDelete": false
      }
    ]
  });
  app.save(groupsCollection);
  console.log("Created groups collection");

  // Get collection IDs after saving (for relations)
  const tagsCollectionRef = app.findCollectionByNameOrId("tags");
  const groupsCollectionRef = app.findCollectionByNameOrId("groups");
  const tagsCollectionId = tagsCollectionRef.id;
  const groupsCollectionId = groupsCollectionRef.id;

  // ====================================================================
  //  Clipboard Collection
  // ====================================================================
  const clipboardCollection = new Collection({
    "name": "clipboard",
    "type": "base",
    "system": false,
    "listRule": "@request.auth.id != ''",
    "viewRule": "@request.auth.id != ''",
    "createRule": "@request.auth.id != ''",
    "updateRule": "@request.auth.id != ''",
    "deleteRule": "@request.auth.id != ''",
    "options": {},
    "fields": [
      {
        "type": "json",
        "name": "json",
        "required": false,
        "maxSize": 900000
      },
      {
        "type": "text",
        "name": "text",
        "required": false,
        "min": null,
        "max": 900000,
        "pattern": ""
      },
      {
        "type": "file",
        "name": "file",
        "required": false
      },
      {
        "type": "autodate",
        "name": "created_at",
        "required": false,
        "onCreate": true,
        "onUpdate": true
      },
      {
        "type": "autodate",
        "name": "updated_at",
        "required": false,
        "onCreate": true,
        "onUpdate": true
      },
      {
        "type": "json",
        "name": "copied_at",
        "required": false
      },
      {
        "type": "json",
        "name": "tags",
        "required": false
      },
      {
        "type": "json",
        "name": "ai_tags",
        "required": false
      },
      {
        "type": "json",
        "name": "custom_prompts",
        "required": false,
        "maxSize": 500000
      },
      {
        "type": "json",
        "name": "ai",
        "required": false,
        "maxSize": 500000
      },
      {
        "name": "tags_relation",
        "type": "relation",
        "required": false,
        "collectionId": tagsCollectionId,
        "cascadeDelete": false
      },
      {
        "name": "group",
        "type": "relation",
        "required": false,
        "collectionId": groupsCollectionId,
        "cascadeDelete": false
      },
      {
        "name": "user",
        "type": "relation",
        "required": false,
        "collectionId": usersCollectionId,
        "cascadeDelete": false
      }
    ]
  });
  app.save(clipboardCollection);
  console.log("Created clipboard collection");

  // ====================================================================
  //  User Prompts Collection
  // ====================================================================
  const userPromptsCollection = new Collection({
    "name": "user_prompts",
    "type": "base",
    "system": false,
    "listRule": "@request.auth.id != ''",
    "viewRule": "@request.auth.id != ''",
    "createRule": "@request.auth.id != ''",
    "updateRule": "@request.auth.id != ''",
    "deleteRule": "@request.auth.id != ''",
    "options": {},
    "fields": [
      {
        "name": "user",
        "type": "relation",
        "required": false,
        "collectionId": usersCollectionId,
        "cascadeDelete": false
      },
      {
        "name": "name",
        "type": "text",
        "required": true,
        "min": 1,
        "max": 100
      },
      {
        "name": "prompt_text",
        "type": "text",
        "required": true,
        "min": 1,
        "max": 10000
      },
      {
        "name": "field_name",
        "type": "text",
        "required": true,
        "min": 1,
        "max": 50
      },
      {
        "name": "response_format",
        "type": "select",
        "required": true,
        "values": ["json", "markdown"],
        "maxSelect": 1
      },
      {
        "name": "enabled",
        "type": "bool",
        "required": false,
        "options": {}
      }
    ]
  });
  app.save(userPromptsCollection);
  console.log("Created user_prompts collection");

  // ====================================================================
  //  Create Initial Superuser
  // ====================================================================
  try {
    const superusers = app.findCollectionByNameOrId("_superusers");
    const record = new Record(superusers);
    
    // Use environment variables if available, otherwise use the in-app generated default
    record.set("email", $os.getenv("PB_SUPERUSER_EMAIL") || "admin@clipboard.local");
    record.set("password", $os.getenv("PB_SUPERUSER_PASSWORD") || $os.getenv("PB_ADMIN_PASSWORD") || "");
    
    app.save(record);
    console.log("Superuser created: " + record.get("email"));
  } catch (e) {
    console.log("Superuser may already exist or error creating: " + e);
  }

  console.log("✅ All migrations completed successfully!");

}, (app) => {
  // Rollback: delete collections in reverse order
  try {
    const userPrompts = app.findCollectionByNameOrId("user_prompts");
    app.delete(userPrompts);
    console.log("Deleted user_prompts collection");
  } catch (e) {
    console.log("Could not delete user_prompts collection:", e);
  }

  try {
    const clipboard = app.findCollectionByNameOrId("clipboard");
    app.delete(clipboard);
    console.log("Deleted clipboard collection");
  } catch (e) {
    console.log("Could not delete clipboard collection:", e);
  }

  try {
    const groups = app.findCollectionByNameOrId("groups");
    app.delete(groups);
    console.log("Deleted groups collection");
  } catch (e) {
    console.log("Could not delete groups collection:", e);
  }

  try {
    const tags = app.findCollectionByNameOrId("tags");
    app.delete(tags);
    console.log("Deleted tags collection");
  } catch (e) {
    console.log("Could not delete tags collection:", e);
  }

  // Rollback superuser
  try {
    const email = $os.getenv("PB_SUPERUSER_EMAIL") || "admin@clipboard.local";
    const record = app.findAuthRecordByEmail("_superusers", email);
    app.delete(record);
    console.log("Superuser deleted: " + email);
  } catch (e) {
    console.log("Superuser not found during rollback or already deleted");
  }
});
