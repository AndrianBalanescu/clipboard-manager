/**
 * AI Models Configuration
 * 
 * Loads models from ai_models PocketBase collection - SINGLE SOURCE OF TRUTH
 * 
 * IMPORTANT: Model selection priority (in getAiConfig):
 * 1. PocketBase app_settings (managed via Flutter UI Settings) - SINGLE SOURCE OF TRUTH
 * 2. Environment variables (.env file)
 * 3. Default from ai_models collection
 * 
 * Models can be managed through the PocketBase API or Admin UI.
 */

// Load models from PocketBase collection
let models = {};
let endpoints = {};
let default_model = {};

/**
 * Load models from ai_models collection
 * This function is called on module load and can be called again to refresh
 */
function loadModelsFromCollection() {
    try {
        const collection = $app.findCollectionByNameOrId("ai_models");
        if (!collection) {
            throw new Error("ai_models collection not found");
        }

        // Get all enabled models
        // Using findRecordsByFilter with empty filter to get all, then filter in code
        // Or use the DAO method - try both approaches
        let records = [];
        try {
            // Try using $app.findRecordsByFilter (PocketBase API) - sort by id or empty (no created field in schema)
            records = $app.findRecordsByFilter(
                collection.id,
                "enabled = true",
                "",
                0, // limit: 0 means no limit
                0  // offset
            );
        } catch (e) {
            // Fallback: try DAO method
            try {
                const dao = $app.dao();
                records = dao.findRecordsByFilter(
                    collection.id,
                    "enabled = true",
                    ""
                );
            } catch (e2) {
                throw new Error(`Failed to query records: ${e.message || e}`);
            }
        }

        // Reset data structures
        models = {};
        endpoints = {};
        default_model = {};

        // Group models by provider
        for (const record of records) {
            const provider = record.get("provider");
            const modelId = record.get("model_id");
            const endpoint = record.get("endpoint");
            const isDefault = record.get("is_default") || false;
            const supportsImages = record.get("supports_images") || false;
            const isFree = record.get("is_free") || false;

            // Initialize provider if not exists
            if (!models[provider]) {
                models[provider] = [];
                endpoints[provider] = endpoint; // Store endpoint from first model of provider
            }

            // Add model
            models[provider].push({
                model_id: modelId,
                image_model: supportsImages,
                free: isFree
            });

            // Set default model if this is marked as default
            if (isDefault) {
                default_model[provider] = modelId;
            }
        }

        // If no default set, use first model
        for (const provider of Object.keys(models)) {
            if (!default_model[provider] && models[provider].length > 0) {
                default_model[provider] = models[provider][0].model_id;
            }
        }

        console.log(`✅ Loaded AI models from collection: ${Object.keys(models).length} providers`);
    } catch (error) {
        console.error(`❌ Failed to load ai_models collection: ${error.message}`);
        console.error(`   Make sure migration 1734000000_create_ai_models_collection.js has run`);
        
        // Minimal fallback: provide provider endpoints structure (no models)
        // This allows provider validation to work even if collection doesn't exist yet
        // Models must be seeded via migration - this is just to prevent system failure
        models = {};
        endpoints = {
            "openrouter": "https://openrouter.ai/api/v1/chat/completions",
            "ollama": "http://127.0.0.1:11434/api/generate"
        };
        default_model = {};
        
        console.warn(`⚠️ Using minimal fallback - no models available. Run migration to seed models.`);
    }
}

// Load models on module initialization
loadModelsFromCollection();

module.exports = { models, endpoints, default_model };