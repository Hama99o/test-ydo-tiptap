# Spike: Y.Doc + Tiptap — Collaborative Editing with Backend-Driven Content Updates

## Goal

Can we use Y.Doc (CRDT) with Tiptap so that:

1. The document is stored as a **binary (Y.Doc state)** in the database.
2. Multiple users can **collaboratively edit** the same document in real-time.
3. We can **update the Y.Doc binary from the backend** (Rails console, service, API) by providing Tiptap JSON — without going through the browser editor.

This last point is critical: it means an AI (or any backend process) can receive Tiptap JSON, modify it, and inject the result back into the Y.Doc binary. The editor will then reflect the changes on the next load.

---

## Why This Matters

In our product, AI features need to generate or modify rich-text content (tables, formatted text, headings, etc.). The AI works with structured JSON. We need a way to take that JSON output and push it into the collaborative document system so that:

- The content is immediately available to all users.
- The Y.Doc history remains consistent.
- No browser/editor is required for the update — it happens entirely server-side.

---

## Technology Stack

| Layer       | Technology                  | Version                         |
| ----------- | --------------------------- | ------------------------------- |
| Editor      | Tiptap (via `SvnProTiptap`) | —                               |
| CRDT (JS)   | Yjs                         | 13.6.x                          |
| CRDT (Ruby) | y-rb                        | 0.7.0                           |
| Framework   | Rails                       | 8.1.3                           |
| Real-time   | ActionCable (WebSocket)     | built-in                        |
| Frontend    | Vue 3 + Vuetify 3           | 3.5 / 3.8                       |
| Bundler     | Vite (via vite_rails)       | 5.4                             |
| Database    | SQLite3                     | —                               |
| UI Library  | svn-ui-library              | `97854089` on `test-ydoc-build` |

---

## Architecture Overview

```
┌─────────────────────────────────────────────────────────────────────┐
│                          Browser (Vue 3)                           │
│                                                                     │
│  ┌─────────────────┐    ┌───────────────────┐    ┌──────────────┐  │
│  │  SvnProTiptap   │◄──►│    Y.Doc (Yjs)    │◄──►│ ActionCable  │  │
│  │  (Tiptap editor) │    │ XmlFragment       │    │  Provider    │  │
│  └─────────────────┘    └───────────────────┘    └──────┬───────┘  │
│                                                         │ WebSocket│
└─────────────────────────────────────────────────────────┼──────────┘
                                                          │
┌─────────────────────────────────────────────────────────┼──────────┐
│                        Rails Server                     │          │
│                                                         │          │
│  ┌──────────────────┐    ┌───────────────────┐    ┌─────▼────────┐ │
│  │ ReplaceYdocContent│──►│  Document Model   │◄───│ Document     │ │
│  │ (backend JSON     │   │  (y-rb: Y::Doc)   │    │ Channel      │ │
│  │  → binary inject) │   │                   │    │ (ActionCable)│ │
│  └──────────────────┘    └───────┬───────────┘    └──────────────┘ │
│                                  │                                  │
│                          ┌───────▼───────────┐                     │
│                          │    SQLite DB       │                     │
│                          │  ydoc_binary (BLOB)│                     │
│                          │  content_json (TEXT)│                     │
│                          └───────────────────┘                     │
└─────────────────────────────────────────────────────────────────────┘
```

---

## How It Works

### 1. Database Schema

A single `documents` table stores both representations:

```ruby
# db/migrate/20260404133914_create_documents.rb
create_table :documents do |t|
  t.string  :title
  t.text    :content_json   # Tiptap JSON (human-readable, for AI/debugging)
  t.binary  :ydoc_binary    # Y.Doc full state (binary, for collaborative sync)
  t.timestamps
end
```

- **`ydoc_binary`**: The Y.Doc CRDT state, stored as a binary blob. This is the **source of truth** for the editor.
- **`content_json`**: The Tiptap JSON equivalent, kept in sync for convenience (AI processing, debugging, API responses).

### 2. Y.Doc Binary Format

Yjs stores documents as a sequence of CRDT operations in a compact binary format. Key concepts:

- **State vector**: A compact summary of "which operations have I seen?" — used to compute diffs.
- **Full diff** (`doc.full_diff` in y-rb): The complete binary encoding of the entire document state.
- **Incremental update**: A diff containing only new operations since a given state vector.
- **Root-level types**: Y.Doc can have multiple named root types. Tiptap Collaboration uses `XmlFragment("default")` — this is where the ProseMirror document tree lives.

### 3. Document Model

The `Document` model handles all Y.Doc binary operations:

```ruby
class Document < ApplicationRecord
  after_initialize :initialize_ydoc, if: :new_record?

  # Creates an empty Y.Doc with an XmlFragment root type
  def initialize_ydoc
    return if ydoc_binary.present?

    doc = Y::Doc.new
    doc.get_xml_fragment("default")  # Must match what Tiptap Collaboration uses
    self.ydoc_binary = doc.full_diff.pack("C*")
    self.content_json = { type: "doc", content: [{ type: "paragraph" }] }.to_json
  end

  # Applies an incremental Y.Doc update from a client
  def apply_update(update_data, content_json: nil)
    doc = Y::Doc.new
    sync_from_binary(doc)           # Load existing state
    doc.sync(to_byte_array(update_data))  # Apply incremental update
    self.ydoc_binary = doc.full_diff.pack("C*")  # Save full state
    self.content_json = content_json if content_json.present?
    save!
  end
end
```

**Important**: The root type **must be `get_xml_fragment("default")`**, not `get_text("default")`. Tiptap's Collaboration extension uses `Y.XmlFragment` to store the ProseMirror document tree. Using `Y.Text` would create a separate, incompatible root type.

### 4. Real-Time Sync (ActionCable)

The sync flow between browser and server:

```
  Client A                    Server                     Client B
     │                          │                           │
     │──── subscribe ──────────►│                           │
     │◄─── sync_step1 ─────────│  (sends full Y.Doc state) │
     │                          │                           │
     │  [user types]            │                           │
     │──── sync_update ────────►│                           │
     │                          │── apply_update(binary) ──►│ (DB)
     │                          │── broadcast ─────────────►│
     │                          │                           │◄─ applyUpdate
```

**DocumentChannel** (server side):

- On `subscribed`: sends the full `ydoc_binary` as `sync_step1` to the connecting client.
- On `sync_update`: decodes the incremental update, applies it to the document via `apply_update`, broadcasts to all other clients.

**ActionCableProvider** (client side):

- On `sync_step1`: applies the full state to the local `Y.Doc` via `Y.applyUpdate()`.
- On local doc change: encodes the update and sends it to the server as `sync_update`.
- **Pending queue**: Updates generated before the WebSocket is connected are queued and flushed once connected (critical for attribute type fixes — see "Problems Solved" below).

### 5. The Editor Component

`SvnProTiptap` (from svn-ui-library) accepts a `collaboration` prop:

```typescript
const collaborationConfig = {
  document: ydoc, // Y.Doc instance
  field: "default", // Root type name (matches XmlFragment)
  provider: provider, // ActionCableProvider (needs .awareness)
  caret: {
    user: { name: "Alice", color: "#958DF1" },
  },
};
```

```html
<svn-pro-tiptap :collaboration="collaborationConfig" />
```

The library internally initializes the Tiptap `Collaboration` and `CollaborationCursor` extensions, binding the editor to the shared Y.Doc.

---

## The Key Service: `ReplaceYdocContent`

This is the core of the spike — the service that allows **backend-driven content injection**.

### What It Does

Takes Tiptap JSON and converts it into a Y.Doc binary, replacing the document's content entirely.

### Usage

```ruby
# From Rails console, a service, a job, or an API endpoint:
ReplaceYdocContent.call(
  document_id: 1,
  content_json: {
    type: "doc",
    content: [
      { type: "heading", attrs: { level: 2 }, content: [{ type: "text", text: "AI Generated Title" }] },
      { type: "paragraph", content: [
        { type: "text", text: "This content was ", marks: [] },
        { type: "text", text: "generated by AI", marks: [{ type: "bold" }] }
      ] },
      { type: "table", content: [
        { type: "tableRow", content: [
          { type: "tableHeader", attrs: { colspan: 1, rowspan: 1 }, content: [{ type: "paragraph", content: [{ type: "text", text: "Column A" }] }] },
          { type: "tableHeader", attrs: { colspan: 1, rowspan: 1 }, content: [{ type: "paragraph", content: [{ type: "text", text: "Column B" }] }] }
        ] },
        { type: "tableRow", content: [
          { type: "tableCell", attrs: { colspan: 1, rowspan: 1 }, content: [{ type: "paragraph", content: [{ type: "text", text: "Value 1" }] }] },
          { type: "tableCell", attrs: { colspan: 1, rowspan: 1 }, content: [{ type: "paragraph", content: [{ type: "text", text: "Value 2" }] }] }
        ] }
      ] }
    ]
  }
)
```

### Via API

```bash
curl -X PATCH http://localhost:3000/api/documents/1/replace_content \
  -H "Content-Type: application/json" \
  -d '{"content_json": {"type": "doc", "content": [{"type": "paragraph", "content": [{"type": "text", "text": "Updated by API"}]}]}}'
```

### How It Works Step-by-Step

The service converts Tiptap JSON → Y.Doc XML tree → binary:

```
Tiptap JSON                    Y.Doc XmlFragment              Binary (ydoc_binary)
─────────────────────────────────────────────────────────────────────────────────

{                              XmlFragment("default")         [1, 2, 196, 148,
  type: "doc",                   ├── <heading level="2">       234, 12, 0, 7,
  content: [                     │     "AI Generated Title"    100, 101, ...]
    {                            ├── <paragraph>
      type: "heading",           │     "This content was "
      attrs: { level: 2 },       │     "generated by AI" [bold]
      content: [...]             └── <table>
    },                                 ├── <tableRow>
    {                                  │     ├── <tableHeader colspan="1">
      type: "paragraph",              │     │     <paragraph>"Column A"
      content: [...]                   │     └── <tableHeader colspan="1">
    },                                 │           <paragraph>"Column B"
    {                                  └── <tableRow>
      type: "table",                         ├── <tableCell colspan="1">
      content: [...]                         │     <paragraph>"Value 1"
    }                                        └── <tableCell colspan="1">
  ]                                                <paragraph>"Value 2"
}
```

**Step 1 — Parse and normalize** the input JSON:

- Accept either a JSON string or a Ruby Hash.
- Deep-stringify all keys.
- Parse any JSON-encoded string values back to their native types (handles edge cases from serialized data).

**Step 2 — Clean tables** (if present):

- Detect the correct column count from the header row.
- Trim excess empty cells (AI sometimes generates extra columns).
- Fix `colspan`/`rowspan` values less than 1 → set to 1.

**Step 3 — Build the Y.Doc XML tree**:

- Create a new `Y::Doc` and get its `XmlFragment("default")`.
- Recursively walk the JSON tree:
  - **Elements** (paragraph, heading, table, tableRow, tableCell, etc.): Create `XmlElement` nodes via `parent << node_type`, set attributes.
  - **Text nodes**: Insert via `parent.push_text(content)`, then apply marks (bold, italic, link, etc.) via `xml_text.format(offset, length, attrs)`.

**Step 4 — Serialize attributes**:

- y-rb can only store **string** attribute values on XML elements (this is a Rust/FFI limitation).
- Numbers → `"1"`, Arrays → `"[306]"` (JSON string), `nil` → skip (omit attribute).

**Step 5 — Save**:

- `doc.full_diff.pack("C*")` → binary string → `ydoc_binary` column.
- The original JSON → `content_json` column.

### Supported Tiptap Node Types

The service handles **any** Tiptap node type generically. Some examples:

| Node Type     | Attrs Example                                 | Notes                         |
| ------------- | --------------------------------------------- | ----------------------------- |
| `paragraph`   | —                                             | Most basic block              |
| `heading`     | `{ level: 2 }`                                | Levels 1-6                    |
| `bulletList`  | —                                             | Contains `listItem` children  |
| `orderedList` | `{ start: 1 }`                                | Contains `listItem` children  |
| `listItem`    | —                                             | Contains paragraphs/lists     |
| `table`       | —                                             | Contains `tableRow` children  |
| `tableRow`    | —                                             | Contains cell children        |
| `tableHeader` | `{ colspan: 1, rowspan: 1, colwidth: [200] }` | Column widths as arrays       |
| `tableCell`   | `{ colspan: 1, rowspan: 1, colwidth: [200] }` | Column widths as arrays       |
| `blockquote`  | —                                             | Contains paragraphs           |
| `codeBlock`   | `{ language: "ruby" }`                        | Code with syntax highlighting |
| `image`       | `{ src: "...", alt: "..." }`                  | Inline images                 |

**Text marks** (applied via `format()`):

| Mark        | Attrs Example                               |
| ----------- | ------------------------------------------- |
| `bold`      | `true` (no attrs)                           |
| `italic`    | `true`                                      |
| `underline` | `true`                                      |
| `strike`    | `true`                                      |
| `code`      | `true`                                      |
| `link`      | `{ href: "https://...", target: "_blank" }` |
| `textStyle` | `{ color: "#ff0000" }`                      |

---

## Problems Solved

### Problem 1: y-rb Stores All Attributes as Strings

**Root cause**: The y-rb gem (Rust FFI) can only store **string** values as XML element attributes. When y-rb writes `colspan: 1`, it becomes `"1"` (string) in the Y.Doc.

**Why it breaks**: ProseMirror's table plugin does `col += cell.attrs.colspan`. With string `"1"`, JavaScript does string concatenation instead of numeric addition: `0 + "1"` → `"01"` → the table map becomes completely wrong → ProseMirror tries to "fix" the table by adding hundreds of empty cells → "Applying a mismatched transaction" errors on every mouse movement.

**Solution (two parts)**:

**Part A — Ruby side** (`serialize_attr` in `ReplaceYdocContent`):

```ruby
def serialize_attr(value)
  case value
  when String, Numeric then value.to_s     # "1", "hello"
  when NilClass then nil                    # Skip — ProseMirror uses schema defaults
  when Array then JSON.generate(value)      # "[306]" — parseable JSON string
  else JSON.generate(value)
  end
end
```

**Part B — JavaScript side** (`fixYDocAttributeTypes` in `CollaborativeEditor.vue`):
After receiving the Y.Doc state from the server, we walk the entire XML tree and parse string attributes back to their native types:

```typescript
function fixYDocAttributeTypes(doc: Y.Doc, field: string) {
  const fragment = doc.getXmlFragment(field);
  doc.transact(() => {
    // Walk every XmlElement in the tree
    // "1" → 1 (number), "[306]" → [306] (array), "" → remove
  }, "fixAttrs");
}
```

This runs in `onSync` (after receiving `sync_step1` from the server), before the editor mounts.

### Problem 2: fixAttrs Update Was Dropped (State Divergence)

**Root cause**: The `fixYDocAttributeTypes` function modifies the Y.Doc, which generates a Y.Doc update. But at the time it runs (during `onSync`), the ActionCable WebSocket is not yet `connected` — so the update was silently dropped. The client's Y.Doc had native-type attributes, but the server's still had string attributes. All subsequent typing updates referenced state the server didn't have → state divergence → content lost on reload.

**Solution**: Added a **pending update queue** to `ActionCableProvider`:

```typescript
private pendingUpdates: Uint8Array[] = []

private onDocUpdate(update: Uint8Array, origin: unknown) {
  if (origin === 'remote') return
  if (!this.connected) {
    this.pendingUpdates.push(update)  // Queue instead of drop
    return
  }
  this.sendUpdate(update)
}

// Called when WebSocket connects
private flushPendingUpdates() {
  if (this.pendingUpdates.length === 0) return
  const merged = Y.mergeUpdates(this.pendingUpdates)
  this.pendingUpdates = []
  this.sendUpdate(merged)
}
```

### Problem 3: Table Ghost Columns

**Root cause**: AI-generated JSON sometimes has inconsistent table structures — extra empty cells in some rows, or `colspan: 0` values.

**Solution**: `clean_table` in `ReplaceYdocContent`:

- Detects the correct column count from the header row (cells with actual text content).
- Trims each row to that column count.
- Fixes `colspan`/`rowspan` values `< 1` → `1`.

### Problem 4: Root Type Mismatch

**Root cause**: `initialize_ydoc` was using `doc.get_text("default")` but Tiptap Collaboration uses `doc.getXmlFragment("default")`. In Yjs, `Y.Text` and `Y.XmlFragment` are separate root-level types — even with the same name `"default"`, they don't share data.

**Solution**: Changed `initialize_ydoc` to use `doc.get_xml_fragment("default")`.

---

## svn-ui-library

The `SvnProTiptap` component from svn-ui-library was used **as-is** from the `test-ydoc-build` branch (commit `97854089`). The library already had native collaboration support built in.

### What the library provides

- `SvnProTiptap` component with a `collaboration` prop.
- When `collaboration` is provided, the component internally initializes:
  - Tiptap `Collaboration` extension (binds editor to `Y.XmlFragment`).
  - Tiptap `CollaborationCursor` extension (shows other users' cursors).
- Full Tiptap extension set: tables, headings, lists, images, text formatting, etc.

### What was NOT changed in svn-ui-library

- No modifications to the `Collaboration` or `CollaborationCursor` extension setup.
- No changes to the Tiptap schema or node types.
- The library was rebuilt on the `test-ydoc-build` branch to expose the `collaboration` prop in the built dist, but no logic changes were made.

### Collaboration prop interface

```typescript
interface CollaborationConfig {
  document: Y.Doc; // The shared Y.Doc instance
  field: string; // Root type name ("default")
  provider: {
    awareness: Awareness; // y-protocols Awareness instance
  };
  caret: {
    user: {
      name: string; // Display name for cursor label
      color: string; // CSS color for cursor
    };
  };
}
```

---

## How to Implement in the Main Project

### Step 1 — Database

Add `ydoc_binary` (binary) and `content_json` (text) columns to the model that holds the rich-text content (e.g., `InterviewApp::Campaign`, or a new `RichTextDocument` model).

### Step 2 — Gems and packages

```ruby
# Gemfile
gem "y-rb", "~> 0.7.0"
```

```json
// package.json
"yjs": "^13.6.0",
"y-protocols": "^1.0.0"
```

### Step 3 — Model

Copy the Y.Doc methods from `Document`:

- `initialize_ydoc` — seeds empty Y.Doc binary on new records.
- `apply_update` — applies incremental updates from clients.
- `sync_from_binary` / `to_byte_array` — helpers for binary conversion.

### Step 4 — ActionCable channel

Copy `DocumentChannel`:

- `subscribed` → send `sync_step1` with full binary.
- `receive` → handle `sync_update` (apply + broadcast) and `awareness` (broadcast only).

### Step 5 — ActionCableProvider (JavaScript)

Copy `ActionCableProvider.ts`:

- Handles WebSocket connection lifecycle.
- Sends/receives Y.Doc updates encoded as Base64.
- Has the pending update queue for attribute type fixes.

### Step 6 — Editor component

Pass the `collaboration` prop to `SvnProTiptap`:

```typescript
const collaborationConfig = {
  document: ydoc,
  field: "default",
  provider: provider, // must have .awareness
  caret: { user: { name, color } },
};
```

### Step 7 — Backend content injection service

Copy `ReplaceYdocContent` and adapt it to your model. The service is generic — it converts any Tiptap JSON structure to a Y.Doc binary. The only thing you need to change is the model name.

### Step 8 — `fixYDocAttributeTypes`

Copy the `fixYDocAttributeTypes` function. This is required as long as y-rb stores attributes as strings (which is a Rust FFI limitation). Call it in `onSync` before mounting the editor.

---

## Summary

| Question                                    | Answer                                                                                             |
| ------------------------------------------- | -------------------------------------------------------------------------------------------------- |
| Can we use Y.Doc for collaborative editing? | **Yes.** Yjs + y-rb + ActionCable works.                                                           |
| Can we store the document as binary?        | **Yes.** `doc.full_diff.pack("C*")` → binary blob in DB.                                           |
| Can we update the binary from the backend?  | **Yes.** `ReplaceYdocContent` takes Tiptap JSON and produces a Y.Doc binary.                       |
| Can AI update the document?                 | **Yes.** AI generates Tiptap JSON → `ReplaceYdocContent.call(document_id:, content_json:)` → done. |
| Does it work with tables?                   | **Yes**, with fixes for y-rb string attributes and table cleanup.                                  |
| Does it work with all Tiptap node types?    | **Yes.** The service is generic — it handles any node type, any attributes, any marks.             |
| What about the svn-ui-library?              | Used as-is. The `collaboration` prop was already supported. No logic changes were needed.          |

### Key Files

| File                                                | Purpose                                                 |
| --------------------------------------------------- | ------------------------------------------------------- |
| `app/services/replace_ydoc_content.rb`              | **Core service** — Tiptap JSON → Y.Doc binary injection |
| `app/models/document.rb`                            | Y.Doc binary storage, sync, and initialization          |
| `app/channels/document_channel.rb`                  | ActionCable channel for real-time sync                  |
| `app/javascript/composables/ActionCableProvider.ts` | Client-side Y.Doc sync over WebSocket                   |
| `app/javascript/components/CollaborativeEditor.vue` | Editor wrapper with attribute type fixes                |
| `app/controllers/api/documents_controller.rb`       | REST API with `replace_content` endpoint                |
