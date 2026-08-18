# Plan: Launcher search bangs — `!g query` opens the browser mid-search

## Problem

The launcher (the omarchy menu, `SUPER + SPACE` / `SUPER + ALT + SPACE`) only finds what is already on the machine: apps, menu entries, provider rows. Searching the web means opening the browser first, then typing. Search engines solved this years ago with bangs — `!g cats` goes to Google, `!yt cats` to YouTube. The launcher should do the same: type `!g cats` anywhere in the menu's search field, press Enter, and the browser opens the search.

Upstream history worth knowing: PR #2537 added bangs to the Walker-era launcher by routing every query through unduck.link and was rejected specifically for depending on an external domain, with the idea itself called clever. Issue #7012 / PR #7075 (open) add a plain web-search fallback row to the native menu. This plan implements bangs natively and locally — no third-party routing — and overlaps PR #7075 only in touching the same `rebuildDisplay()` area.

## Bang sources and precedence

A bang is a shortcut (no `!`), a label, a search URL template with `%s` where the query goes, and an icon. Three sources feed one registry:

- **default** — `default/omarchy/omarchy-bangs.jsonc`, shipped with Omarchy
- **custom** — `~/.config/omarchy/extensions/omarchy-bangs.jsonc`, user-owned
- **webapp** — `X-Omarchy-Bang=` / `X-Omarchy-Bang-Url=` keys in web app `.desktop` files under `~/.local/share/applications/`

On shortcut collision, precedence is custom > webapp > default. A custom entry whose value is `false` disables a default bang. Web app bangs live and die with their `.desktop` file: removing the web app removes its bang, so the registry can never hold an orphan.

Search URLs are always written out in full — never derived or guessed from a site's base URL.

## File format

Same pair-of-files pattern as `omarchy-menu.jsonc` (shipped defaults plus user extension file, watched and merged). Keys are shortcuts, values are objects:

```jsonc
{
  "g":  {"icon": "", "label": "Google",  "url": "https://www.google.com/search?q=%s"},
  "yt": {"icon": "", "label": "YouTube", "url": "https://www.youtube.com/results?search_query=%s"},
  "x":  false  // disables a default bang
}
```

Fields: `label` (required), `url` (required, must contain `%s`), and one of `icon` (a glyph from the icon font) or `image` (an icon name resolvable in the hicolor theme — what the bang creator writes after fetching a favicon).

## Aggregator: `bin/omarchy-bang-list`

One source of truth consumed by both the launcher and the bang creator. A bash command that merges the three sources, applies precedence, and prints one bang per line as TSV:

```
shortcut<TAB>label<TAB>url<TAB>source<TAB>opener<TAB>icon<TAB>image
```

`source` is `default`, `custom`, or `webapp`. `opener` is `browser` (open via `omarchy-launch-browser`) or `webapp` (open via `omarchy-launch-webapp`, used for webapp-sourced bangs so the search lands in the web app window). JSONC parsing strips comments and feeds `jq`; `.desktop` scanning greps the two `X-Omarchy-Bang*` keys. Pure bash, testable in `test/cli` against a fabricated `$HOME`.

## Launcher behavior (`Menu.qml` + `MenuModel.js`)

Bangs work in the search field at any menu route (root, apps, anywhere), in regular menu mode only — dmenu mode is untouched. The menu runs `omarchy-bang-list` once per open through the existing provider process mechanism and keeps the parsed registry in memory. If the command fails, the menu simply behaves as if no bangs exist.

Typing drives three states:

- `!` alone — every bang as a suggestion row (icon, `!shortcut`, label), sorted alphabetically by shortcut.
- `!y` (partial, no space) — suggestions narrowed by shortcut prefix match plus label substring match. Enter on a suggestion completes the field to `!yt ` and keeps the menu open; nothing launches.
- `!yt cats` (known shortcut, space, non-empty query) — a single action row "Search YouTube: cats". Enter URL-encodes the query, substitutes it for `%s`, launches via the bang's opener, and closes the menu.

An unknown shortcut (`!zzz cats`) falls through to today's normal search results. A known shortcut with an empty query (`!yt ` and nothing more) keeps showing the suggestion row — the action row requires a non-empty query. Query parsing, suggestion filtering, and URL building live as pure functions in `MenuModel.js` so Node tests cover them like the rest of the model.

## Bang creator: `bin/omarchy-setup-bang`

Interactive gum wizard, reachable from the Install menu next to Web App. Two screens:

1. **List** — every registered bang with a tag filter: All / WebApps / Custom / Default. Rows show `!shortcut`, label, and tag, so what is taken is visible before anything gets added and duplicates never happen.
2. **Add** — prompts for shortcut (validated as free; a collision names the existing bang and its source), name, and the full search URL (validated to contain `%s`). Then it fetches the site icon and appends the entry to the user's JSONC file with an `image` field. Appending, not rewriting, so user comments in the file survive.

Like `omarchy-webapp-install`, arguments skip the wizard: `omarchy-setup-bang <shortcut> <name> <url>` runs non-interactively with the same validations and automatic favicon fetch — this is the path agents use. Removing a custom bang is editing the file (the help text says so); removing a web app removes its bang.

Favicon fetching is extracted from `omarchy-webapp-install` into a shared `bin/omarchy-fetch-site-icon <url> <dest.png>` (apple-touch-icon from the page, then the well-known path, then Google's favicon service) so both creators run the same code.

## Web app creator changes

`omarchy-webapp-install` gains two optional prompts at the end of the interactive flow: "Bang shortcut (optional)" and, if given, "Search URL (%s = query)". Answers are written as `X-Omarchy-Bang=` / `X-Omarchy-Bang-Url=` into the generated `.desktop` file. The argument form gains the same two optional trailing arguments; existing invocations are unaffected.

## Default set

Ten bangs. The seven sites are the intersection of DuckDuckGo's bang popularity ranking with Omarchy's audience (Arch desktop, developer-leaning); the shortcuts match the DuckDuckGo/Brave canon so existing muscle memory transfers. The three AI assistants use our own shortcuts — no search-engine bang points at any of them.

| Bang | Target | URL template |
|---|---|---|
| `!g` | Google | `https://www.google.com/search?q=%s` |
| `!yt` | YouTube | `https://www.youtube.com/results?search_query=%s` |
| `!w` | Wikipedia (en) | `https://en.wikipedia.org/wiki/Special:Search?search=%s` |
| `!r` | Reddit | `https://www.reddit.com/search/?q=%s` |
| `!gh` | GitHub | `https://github.com/search?q=%s` |
| `!aw` | Arch Wiki | `https://wiki.archlinux.org/index.php?search=%s` |
| `!gm` | Google Maps | `https://www.google.com/maps/search/%s` |
| `!claude` | Claude | `https://claude.ai/new?q=%s` |
| `!gpt` | ChatGPT | `https://chatgpt.com/?q=%s` |
| `!gemini` | Google AI Mode | `https://www.google.com/search?q=%s&udm=50` |

Caveats, stated honestly in the shipped file's comments: the Claude URL is the format Anthropic's own deep-link docs use for the `q` parameter but is not officially documented for the web app; Gemini's web app ignores query parameters entirely, so `!gemini` opens Google's AI Mode (Gemini backend) instead and degrades to plain results where AI Mode is unavailable. Deliberately excluded from the defaults: X/Twitter (results behind a login wall), Amazon (region-locked to .com), Twitch (`!twitch` canonically opens a channel, not a search — a trap).

Default icons are icon-font glyphs so they work offline on a fresh install. Claude and Gemini glyphs come from the branded `omarchy.ttf` if present or get added per the icon-font procedure; a generic search glyph is the fallback.

## Documentation

- New topic guide `default/agents/skills/omarchy/bangs.md`, linked from the Topic Guides list in `SKILL.md`: how bangs work, listing them with `omarchy-bang-list`, adding one non-interactively with `omarchy-setup-bang`, editing the extension JSONC directly (it hot-reloads like other extension files), giving a web app a bang, precedence, and the `%s` contract.
- A short reference section on the bangs file in `docs/` next to the menu reference.
- Everything user-facing and in-repo — code, comments, UI strings, docs, commits, PR — is in English.

## Testing

- `test/cli`: `omarchy-bang-list` against a fabricated `$HOME` — three-source merge, precedence order, `false` disabling, TSV shape; `omarchy-setup-bang` argument-mode validations (taken shortcut, missing `%s`, malformed URL).
- `test/shell.d/bangs-test.sh`: the pure `MenuModel.js` functions — `!` query parsing, suggestion filtering, `%s` substitution with URL encoding.
- Visual verification in the running UI per the repo's visual-verification procedure; the graphical acceptance suite runs in its VM as usual.

## Out of scope

- A removal/edit UI in the bang creator (editing the JSONC file covers it).
- Importing or syncing the DuckDuckGo bang database.
- Menu aliases for the new Install entry.
- Any change to dmenu mode or to PR #7075's no-match fallback row (if that lands upstream, the two features compose: bangs answer prefixed queries, the fallback answers unmatched plain ones).
