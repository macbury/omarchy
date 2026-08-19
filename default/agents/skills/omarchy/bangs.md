# Launcher Search Bangs

Read this before adding, listing, or troubleshooting search shortcuts in the omarchy menu.

Typing `!<shortcut> <query>` in the omarchy menu's search field (any level, `SUPER + SPACE`) shows a search row that opens the query in the browser — `!g rust lifetimes` searches Google. A bare `!` lists every available bang, sorted by shortcut; Enter on a suggestion completes the shortcut (fills the filter with `!shortcut `, ready for a query) rather than launching anything.

## Listing bangs

```bash
omarchy bang list
```

One bang per line as TSV: `shortcut, label, url, source, opener, icon, image`. `source` is `default` (shipped), `custom` (the user's file), or `webapp` (defined by a web app). On a shortcut collision, custom beats webapp beats default.

A source that fails to parse — the user's file has broken JSON, or one entry in it is neither an object nor `false` — is skipped with a warning on stderr. The command still exits 0 and every other source still comes through, so a warning means only that source lost its own entries: the shipped defaults and any web app bangs are unaffected.

## Adding a bang

Preferred — one command, non-interactive, fetches the site icon automatically:

```bash
omarchy setup bang so "Stack Overflow" "https://stackoverflow.com/search?q=%s"
```

Run `omarchy setup bang` with no arguments for an interactive picker (browse existing bangs by All / WebApps / Custom / Default, or add a new one through prompts).

The url must be the complete search address with `%s` where the url-encoded query goes — never guess it from the site's homepage; find the site's real search url. Validation: the shortcut must be lowercase letters, digits, or dashes; the url must start with `http://` or `https://` and contain `%s`. A taken shortcut is rejected with an error naming the bang and source that already own it.

Alternatively, edit `~/.config/omarchy/extensions/omarchy-bangs.jsonc` directly:

```jsonc
{
  "so": {"label": "Stack Overflow", "url": "https://stackoverflow.com/search?q=%s"},
  "g":  false  // removes the shipped !g
}
```

Keys are shortcuts (no `!`). An entry with a shipped shortcut overrides it; `false` removes it. The registry enforces the same rules `omarchy setup bang` does: a shortcut must be lowercase letters, digits, or dashes; `label` and `url` are both required; and `url` must contain `%s`. An entry that fails any of those (other than a `false` tombstone, which is exempt) is skipped with a warning on stderr — it never reaches the menu. Optional `icon` (icon-font glyph) or `image` (icon name resolvable in the hicolor theme) sets the row icon; a bang with neither gets a generic search glyph. Comments only on their own lines; trailing commas are fine. If you hand-write an entry with no trailing comma (normal, idiomatic JSON), that's fine too — `omarchy setup bang` inserts the missing comma itself the next time it appends a bang to the file. The file is read the next time the menu opens.

## Web app bangs

`omarchy webapp install <name> <url> <icon> [custom-exec] [mime-types] [bang-shortcut] [bang-url]` can register a bang for the web app it creates (the interactive wizard prompts for the same two, optionally, when run with no arguments). The bang opens searches inside the web app window and is stored as `X-Omarchy-Bang=` / `X-Omarchy-Bang-Url=` in the app's `.desktop` file, so removing the web app removes its bang. Re-running the installer for an app that already owns its bang is fine — that is not treated as a collision — but a shortcut owned by another web app, or by a custom entry in `~/.config/omarchy/extensions/omarchy-bangs.jsonc`, is still rejected.
