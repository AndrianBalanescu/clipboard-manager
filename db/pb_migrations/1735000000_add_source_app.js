/// Add source_app field to clipboard collection for tracking where clips were copied from.
/// Uses raw SQL ALTER TABLE. Column is added idempotently.
migrate((app) => {
  try {
    const db = app.db();
    // Check if column already exists
    const rows = db.query("SELECT 1 FROM pragma_table_info('clipboard') WHERE name = 'source_app'");
    if (rows.length === 0) {
      db.exec("ALTER TABLE `clipboard` ADD COLUMN `source_app` TEXT DEFAULT ''");
      console.log("✅ Added source_app column to clipboard table");
    } else {
      console.log("ℹ️ source_app column already exists, skipping");
    }
  } catch (e) {
    console.log("source_app migration: " + e);
  }
}, (app) => {
  // No rollback needed
});
