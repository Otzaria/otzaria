# AI Agent Guidelines for Otzaria Plugins

For agents that write or change an Otzaria plugin. The SDK itself is documented in
[README.md](README.md) (guide), [API_REFERENCE.md](API_REFERENCE.md) (full API),
[COOKBOOK.md](COOKBOOK.md) (recipes) and [otzaria_plugin.d.ts](otzaria_plugin.d.ts) (types).
Otzaria is a Hebrew, right-to-left app: titles, tooltips and messages are in Hebrew.

## Placement: the narrowest scope that works (MANDATORY)

The host shows a component everywhere unless the plugin narrows it, and every user who installs
the plugin pays for that. Decide placement before writing the manifest or any registration call.

### 1. Answer these before adding a component

| Question | Narrow with |
|---|---|
| Which screens is it useful on? | `contexts` (toolbar, context menu) |
| Which books? One format or source? | `bookTypes`, `bookSources` |
| One subject area, with its subcategories? | `bookCategories` |
| A closed list of books? | `bookUids` |
| Which search: in a book, library-wide, finding a book, finding a reference? | `fields` (`inBook`, `fullText`, `library`, `findRef`) |
| Which search modes? | `visibleInModes` |
| Only with certain words selected, or with text in the field? | `showWhen`, `visibleWhen` |
| Only when the user turned something on? | `when` |
| Is the same action already shown elsewhere? | Remove one, unless both places are justified |

If the request does not say where the component is useful, infer the narrowest reasonable scope from
what the action does, and tell the user which scope you chose and how to widen it.

### 2. Rules

- Never register a component in every area by default. Each area needs its own functional reason.
- Always declare `contexts` and `fields` explicitly; omitting `fields` means all four search fields.
- Do not add an in-book search button for an action that only makes sense library-wide, or the reverse.
- Do not show an action on books where it is unsupported or useless. A hidden item is better than one
  that answers "not supported here".
- Do not duplicate one action across the toolbar, a menu and a search field without a reason.
- A global component is legitimate only when its function does not depend on the book or the screen
  (e.g. voice typing in every search field). State that reason to the user.
- Prefer these declarative filters over running the plugin in the background just to add and remove
  items: the host evaluates them without starting the plugin engine, per pane in a split view.

### 3. Get the filter values right

- Filters combine with AND; inside one list any value matches; an empty or missing list restricts
  nothing. There is no "all except" filter.
- Category values are full paths from the library root, as in `path` of `library.getTree`
  (`"/הלכה/שולחן ערוך"`, not `"שולחן ערוך"`). **Do not invent paths or `bookUid` values.** A wrong value
  is accepted and silently hides the component. Copy them from `library.getTree`, or ask the user.
- `uid:<n>` identifies a personal book on one machine. Use it only in runtime registration, never in a
  manifest.
- In the `searchDialogItems` area and the `fullText` field, `bookCategories` and `bookUids` are checked
  against the selected search scope, and match only when the whole scope is covered. Such an item is
  hidden when searching the entire library.
- `findRef` supports no book filter, `library` supports only `bookCategories`, and `searchDialogItems`
  rejects `bookTypes` and `bookSources`.
- The four book filters need `"minAppVersion": "0.9.99"` when declared in a manifest.

Full rules: [API_REFERENCE.md, "מסנני ספר"](API_REFERENCE.md#מסנני-ספר--באילו-ספרים-וקטגוריות-להציג-רכיב).

### 4. Example

Request: "Add a button that opens my summary of the current siman in the Shulchan Aruch."

```json
{
  "id": "open-siman",
  "title": "סיכום הסימן",
  "icon": "book_24_regular",
  "contexts": ["reader-text"],
  "bookCategories": ["/הלכה/שולחן ערוך"],
  "openPlugin": true
}
```

Not: the same item without `contexts` and `bookCategories`, which would also appear on Tanach, on PDFs
and on personal books; and not a second copy in the context menu "for convenience".

## Before you finish

- Every declared component has a scope you can justify in one sentence.
- `minAppVersion` covers the newest API or field in use.
- The package builds with `otzaria pack-plugin <folder>` and its warnings are handled, not ignored.
- Checked in the app: the component appears where it should, and does **not** appear on another book
  type, in another category, in the other pane of a split view, or in the other search fields.
