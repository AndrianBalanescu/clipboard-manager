// db/pb_hooks/docs.pb.js
// Serves interactive Scalar API Reference UI and OpenAPI 3.1 specification for ClipboardApp
//
// IMPORTANT (Goja/ES5 quirk): file-level `var`/`const` are NOT accessible
// inside route handler closures. The spec object is defined inside the handler.

// 1. Serve OpenAPI JSON spec.
// Must be under /api/ to avoid PB's file server intercepting .json paths.
routerAdd("GET", "/api/openapi.json", (e) => {
  var spec = {
  "openapi": "3.1.0",
  "info": {
    "title": "ClipboardApp Local HTTP API",
    "version": "1.0.0",
    "description": "High-performance local REST API for ClipboardApp. Enables external CLI tools, Raycast extensions, and AI agents to query, search, capture, and transform clipboard history directly on localhost (127.0.0.1:8099).",
    "contact": {
      "name": "ClipboardApp Dev Team"
    }
  },
  "servers": [
    {
      "url": "http://127.0.0.1:8099",
      "description": "Local ClipboardApp PocketBase Daemon"
    }
  ],
  "paths": {
    "/api/clipboard": {
      "post": {
        "summary": "Ingest new clipboard item",
        "description": "Creates or updates a clipboard item. Supports raw plain text, JSON payloads, and multipart form-data for image uploads. Automatically enqueues AI enrichment asynchronously.",
        "requestBody": {
          "required": true,
          "content": {
            "application/json": {
              "schema": {
                "type": "object",
                "properties": {
                  "text": {
                    "type": "string",
                    "description": "Plain text or raw content copied"
                  },
                  "type": {
                    "type": "string",
                    "enum": [
                      "text",
                      "code",
                      "url",
                      "image"
                    ],
                    "default": "text"
                  },
                  "source_app": {
                    "type": "string",
                    "description": "Source application bundle ID or name"
                  },
                  "tags": {
                    "type": "array",
                    "items": {
                      "type": "string"
                    },
                    "description": "Optional tags to attach"
                  },
                  "workspace_id": {
                    "type": "string",
                    "description": "Workspace ID for clipboard isolation"
                  }
                }
              }
            },
            "text/plain": {
              "schema": {
                "type": "string",
                "description": "Raw copied text"
              }
            },
            "multipart/form-data": {
              "schema": {
                "type": "object",
                "properties": {
                  "file": {
                    "type": "string",
                    "format": "binary",
                    "description": "Image file data"
                  },
                  "type": {
                    "type": "string",
                    "default": "image"
                  }
                }
              }
            }
          }
        },
        "responses": {
          "200": {
            "description": "Item saved or existing item updated",
            "content": {
              "application/json": {
                "schema": {
                  "type": "object",
                  "properties": {
                    "id": {
                      "type": "string"
                    },
                    "text": {
                      "type": "string"
                    },
                    "type": {
                      "type": "string"
                    },
                    "copied_at": {
                      "type": "array",
                      "items": {
                        "type": "string"
                      }
                    },
                    "created_at": {
                      "type": "string"
                    }
                  }
                }
              }
            }
          }
        }
      },
      "get": {
        "summary": "List or search clipboard history",
        "description": "Retrieves recent clipboard history items with optional sorting, pagination, and filter queries.",
        "parameters": [
          {
            "name": "page",
            "in": "query",
            "schema": {
              "type": "integer",
              "default": 1
            },
            "description": "Page number"
          },
          {
            "name": "perPage",
            "in": "query",
            "schema": {
              "type": "integer",
              "default": 50
            },
            "description": "Number of items per page"
          },
          {
            "name": "filter",
            "in": "query",
            "schema": {
              "type": "string"
            },
            "description": "PocketBase filter syntax (e.g. type = 'code' || favorite = true)"
          },
          {
            "name": "sort",
            "in": "query",
            "schema": {
              "type": "string",
              "default": "-created"
            },
            "description": "Sort fields (e.g. -created, +copied_at)"
          }
        ],
        "responses": {
          "200": {
            "description": "Paginated clipboard items",
            "content": {
              "application/json": {
                "schema": {
                  "type": "object",
                  "properties": {
                    "page": {
                      "type": "integer"
                    },
                    "perPage": {
                      "type": "integer"
                    },
                    "totalItems": {
                      "type": "integer"
                    },
                    "totalPages": {
                      "type": "integer"
                    },
                    "items": {
                      "type": "array",
                      "items": {
                        "type": "object",
                        "properties": {
                          "id": {
                            "type": "string"
                          },
                          "text": {
                            "type": "string"
                          },
                          "type": {
                            "type": "string"
                          },
                          "favorite": {
                            "type": "boolean"
                          },
                          "created": {
                            "type": "string"
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    },
    "/api/clipboard/{id}": {
      "get": {
        "summary": "Get specific clipboard item",
        "parameters": [
          {
            "name": "id",
            "in": "path",
            "required": true,
            "schema": {
              "type": "string"
            }
          }
        ],
        "responses": {
          "200": {
            "description": "Clipboard item details"
          },
          "404": {
            "description": "Item not found"
          }
        }
      },
      "delete": {
        "summary": "Delete clipboard item",
        "parameters": [
          {
            "name": "id",
            "in": "path",
            "required": true,
            "schema": {
              "type": "string"
            }
          }
        ],
        "responses": {
          "200": {
            "description": "Item deleted successfully"
          }
        }
      }
    },
    "/api/clipboard/{id}/trigger-custom-prompt": {
      "post": {
        "summary": "Trigger on-demand AI analysis",
        "description": "Executes a configured prompt or model transformation against this clipboard item.",
        "parameters": [
          {
            "name": "id",
            "in": "path",
            "required": true,
            "schema": {
              "type": "string"
            }
          }
        ],
        "requestBody": {
          "content": {
            "application/json": {
              "schema": {
                "type": "object",
                "properties": {
                  "prompt_key": {
                    "type": "string",
                    "description": "Key of prompt from app_settings.prompts"
                  },
                  "custom_instructions": {
                    "type": "string",
                    "description": "Optional ad-hoc instruction"
                  }
                }
              }
            }
          }
        },
        "responses": {
          "200": {
            "description": "Prompt result and updated item record"
          }
        }
      }
    },
    "/api/collections/tags/records": {
      "get": {
        "summary": "List all tags",
        "responses": {
          "200": {
            "description": "List of tags with names and colors"
          }
        }
      },
      "post": {
        "summary": "Create new tag",
        "requestBody": {
          "required": true,
          "content": {
            "application/json": {
              "schema": {
                "type": "object",
                "required": [
                  "name"
                ],
                "properties": {
                  "name": {
                    "type": "string"
                  },
                  "color": {
                    "type": "string",
                    "default": "#6366F1"
                  }
                }
              }
            }
          }
        },
        "responses": {
          "200": {
            "description": "Tag created"
          }
        }
      }
    },
    "/api/collections/snippets/records": {
      "get": {
        "summary": "List saved snippets",
        "responses": {
          "200": {
            "description": "List of reusable snippets"
          }
        }
      },
      "post": {
        "summary": "Create snippet",
        "requestBody": {
          "required": true,
          "content": {
            "application/json": {
              "schema": {
                "type": "object",
                "required": [
                  "title",
                  "content"
                ],
                "properties": {
                  "title": {
                    "type": "string"
                  },
                  "content": {
                    "type": "string"
                  },
                  "shortcut": {
                    "type": "string"
                  }
                }
              }
            }
          }
        },
        "responses": {
          "200": {
            "description": "Snippet created"
          }
        }
      }
    }
  }
};
  return e.json(200, spec);
});

// 2. Serve Scalar API Reference UI.
// Scalar fetches the spec from /api/openapi.json via data-url.
routerAdd("GET", "/docs", (e) => {
  var html = [
    '<!doctype html>',
    '<html>',
    '  <head>',
    '    <title>ClipboardApp API Reference</title>',
    '    <meta charset="utf-8" />',
    '    <meta name="viewport" content="width=device-width, initial-scale=1" />',
    '    <style>body { margin: 0; }</style>',
    '  </head>',
    '  <body>',
    '    <script',
    '      id="api-reference"',
    '      data-url="/api/openapi.json"',
    '      data-configuration=\'{"theme": "kepler", "layout": "modern", "showSidebar": true}\'',
    '    ></script>',
    '    <script src="https://cdn.jsdelivr.net/npm/@scalar/api-reference@1.25.106/dist/browser/standalone.js"></script>',
    '  </body>',
    '</html>'
  ].join('\n');
  return e.html(200, html);
});
