migrate(
  (app) => {
    let collection = new Collection({
      name: "snippets",
      type: "base",
      fields: [
        {
          name: "title",
          type: "text",
          required: true,
          min: 1,
          max: 200,
        },
        {
          name: "content",
          type: "text",
          required: true,
          max: 900000,
        },
        {
          name: "category",
          type: "text",
          required: false,
          max: 100,
        },
        {
          name: "shortcut",
          type: "text",
          required: false,
          max: 50,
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

    app.save(collection);
  },
  (app) => {
    // Rollback: delete the snippets collection
    let collection = app.findCollectionByNameOrId("snippets");
    if (collection) {
      app.delete(collection);
    }
  }
)