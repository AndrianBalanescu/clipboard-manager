/// AI Configuration Constants
///
/// NOTE: These are only used as initial fallback values before loading from PocketBase.
/// The single source of truth for AI models is the ai_models PocketBase collection
/// (seeded via migration 1734000000_create_ai_models_collection.js).
class AIConstants {
  // Default provider (fallback only - actual value comes from app_settings)
  static const String defaultProvider = 'openrouter';

  // Default model (fallback only - actual value comes from app_settings or ai_models collection)
  static const String defaultModel = 'google/gemini-2.5-flash-lite';

  // Private constructor to prevent instantiation
  AIConstants._();
}
