# Launcher Search Bangs

How `!g query` in the menu becomes an open browser. For the agent-facing how-to, see `default/agents/skills/omarchy/bangs.md`; this page is the wiring.

## Registry

`bin/omarchy-bang-list` merges three sources into TSV (`shortcut, label, url, source, opener, icon, image`), sorted by shortcut:

- `default/omarchy/omarchy-bangs.jsonc` — shipped defaults (`source=default`, `opener=browser`)
- `~/.config/omarchy/extensions/omarchy-bangs.jsonc` — user entries (`source=custom`, `opener=browser`); a `false` value is a tombstone that removes whatever it shadows
- `X-Omarchy-Bang=` / `X-Omarchy-Bang-Url=` keys in `~/.local/share/applications/*.desktop` — web app bangs (`source=webapp`, `opener=webapp`, icon from `Icon=`)

Later sources win: custom > webapp > default. The JSONC dialect allows full-line comments and trailing commas only — the parser is `strip_jsonc` in `omarchy-bang-list`, not `MenuModel.stripJsonc`.

Parsing is defensive at three levels. A source file that fails to parse at all (invalid JSON once comments and trailing commas are stripped) is skipped with a stderr warning naming the file. Inside a file that does parse, each entry is evaluated in its own `jq try/catch`; a value that is neither an object nor `false` is skipped with a warning naming the file and the offending key, while every other entry in that file still loads. Once the three sources are merged, `valid_bangs()` filters the combined stream before dedup: a row is kept only when it is a `disabled` tombstone, or its shortcut matches `^[a-z0-9-]+$` and its label and url are both non-empty with the url containing `%s`; anything else is dropped with a stderr warning naming the source and shortcut. This third level catches a hand-edited `X-Omarchy-Bang=` in a `.desktop` file exactly like a hand-written JSONC key. Either way `omarchy-bang-list` still exits 0, so a broken or partially broken user file costs only its own entries — the shipped defaults and any web app bangs always come through.

## Menu

`Menu.qml` runs `omarchy-bang-list` through a dedicated `Process` (`bangProc`, guarded by `bangProc.running` so a second open while one is already in flight does not start a duplicate) on every `openExistingMenu`, and keeps the parsed result in `root.bangs`. The registry is read once per menu open and held in memory for that session; it is not watched or re-read while the menu stays open.

`rebuildDisplay()` hands `!`-prefixed queries to `MenuModel.bangRows()`, which returns suggestion rows (`kind: "bang-suggest"`) while the shortcut is still being typed, one action row (`kind: "bang"`) once a known shortcut has a query, or `null` (unknown shortcut with a query) to fall through to the normal search. Activation: suggestions complete the filter to `!shortcut `; action rows carry a full `omarchy-launch-browser`/`omarchy-launch-webapp` command in `action` and run through the ordinary `applySelected` path. Queries are `encodeURIComponent`-encoded into the template's `%s`. A bang row backed by neither `icon` nor `image` falls back to a generic search glyph, assigned in `bangRow()` in `MenuModel.js`.

## Writing bangs

`bin/omarchy-setup-bang` browses the registry (tags: All / WebApps / Custom / Default) and appends validated entries to the user file: the shortcut must match `^[a-z0-9-]+$`, the url must match `^https?://` and contain `%s`, and the shortcut must not already be taken — the rejection names the existing bang's label and source. It fetches a site icon to `~/.local/share/icons/hicolor/256x256/apps/bang-<shortcut>.png` via `bin/omarchy-fetch-site-icon` (shared with `omarchy-webapp-install`) and records it as `image`; a failed fetch just leaves `image` unset, so the row falls back to the generic glyph. Appending also repairs a missing separator: a hand-written file's last entry commonly lacks a trailing comma (idiomatic JSON), so `append_entry` locates the real last entry line — skipping blank lines and full-line comments — and adds the comma itself before splicing in the new one.

`bin/omarchy-webapp-install <name> <url> <icon> [custom-exec] [mime-types] [bang-shortcut] [bang-url]` validates and writes the two `X-Omarchy-Bang*` desktop keys itself, using the same shortcut and url rules. Before rejecting a collision it reads its own `.desktop` file's current `X-Omarchy-Bang=` value directly, rather than trusting the merged registry (which only reports the winning source per shortcut) — so re-running the installer for an app that already owns its bang is not treated as a collision. That exemption only holds while the registry still resolves the shortcut to this app's own `webapp` entry: a shortcut currently won by a different web app, or by a custom entry (custom always outranks webapp in the merge, even over this app's own `.desktop` file), is still rejected. `omarchy-setup-bang` does not get this exemption — its job is adding a new custom bang, not reinstalling an app that already carries one.

Rejection behaves differently by install mode. In argument mode a rejected shortcut or url exits non-zero and writes nothing. In interactive mode, by the point a bang is validated the icon has already been fetched and the user has already answered name, url, and icon, so a rejected bang instead prints a warning and drops it — the web app still installs, just without a bang.
