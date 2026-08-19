#!/bin/bash

set -euo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/base-test.sh"

run_node_test <<'JS'
const menu = requireFromRoot('shell/plugins/menu/MenuModel.js')

const tsv = [
  'g\tGoogle\thttps://www.google.com/search?q=%s\tdefault\tbrowser\tG\t',
  'gh\tGitHub\thttps://github.com/search?q=%s\tcustom\tbrowser\t\tbang-gh',
  'v\tYouTube\thttps://www.youtube.com/results?search_query=%s\twebapp\twebapp\t\tyoutube'
].join('\n') + '\n'

const bangs = menu.parseBangsTsv(tsv)
assertEqual(bangs.length, 3, 'bang tsv parses one bang per line')
assertDeepEqual(
  bangs[1],
  {shortcut: 'gh', label: 'GitHub', url: 'https://github.com/search?q=%s', source: 'custom', opener: 'browser', icon: '', image: 'bang-gh'},
  'bang tsv fields map by position'
)
assertDeepEqual(menu.parseBangsTsv(''), [], 'empty tsv parses to no bangs')
assertDeepEqual(menu.parseBangsTsv('broken line without tabs\n'), [], 'short lines are skipped')

assertEqual(menu.bangRows(bangs, 'firefox'), null, 'plain queries are not bang queries')
assertEqual(menu.bangRows(bangs, '!zzz cats'), null, 'unknown shortcut with a query falls through to normal search')

const all = menu.bangRows(bangs, '!')
assertEqual(all.length, 3, 'bare ! lists every bang')
assertEqual(all[0].kind, 'bang-suggest', 'bare ! lists suggestions')
assertEqual(all[0].label, '!g', 'suggestion label is the bang shortcut')
assertEqual(all[0].detail, 'Google', 'suggestion detail is the bang name')
assertEqual(all[0].target, 'g', 'suggestion target carries the shortcut for completion')

const narrowed = menu.bangRows(bangs, '!g')
assertDeepEqual(narrowed.map(r => r.target), ['g', 'gh'], 'partial shortcut narrows by prefix')
const byLabel = menu.bangRows(bangs, '!hub')
assertDeepEqual(byLabel.map(r => r.target), ['gh'], 'label substring matches too')

const action = menu.bangRows(bangs, '!g puss in boots')
assertEqual(action.length, 1, 'a known shortcut with a query yields one action row')
assertEqual(action[0].kind, 'bang', 'action row kind is bang')
assertEqual(action[0].label, 'Search Google: puss in boots', 'action row label names the bang and query')
assertEqual(
  action[0].action,
  "omarchy-launch-browser 'https://www.google.com/search?q=puss%20in%20boots'",
  'action url-encodes the query into the template'
)

const webapp = menu.bangRows(bangs, '!v cats')
assertEqual(
  webapp[0].action,
  "omarchy-launch-webapp 'https://www.youtube.com/results?search_query=cats'",
  'webapp bangs launch through omarchy-launch-webapp'
)

const quoted = menu.bangRows(bangs, "!g it's")
assertEqual(
  quoted[0].action,
  "omarchy-launch-browser 'https://www.google.com/search?q=it'\\''s'",
  'single quotes in the query survive shell quoting'
)

const imaged = menu.bangRows(bangs, '!gh cli')
assertEqual(imaged[0].appIcon, 'bang-gh', 'action rows carry the bang image icon')

// Menu.qml always passes a trimmed query, so a known shortcut trailed only
// by whitespace is reachable only through the model's own contract, not
// through the shell. Pin the spec directly: "A known shortcut with an empty
// query (!yt  and nothing more) keeps showing the suggestion row -- the
// action row requires a non-empty query."
const whitespaceOnly = menu.bangRows(bangs, '!g   ')
assert(
  whitespaceOnly.every(r => r.kind === 'bang-suggest'),
  'a known shortcut with a whitespace-only query keeps showing suggestions, not an action row'
)

// The generic search glyph is the spec's stated fallback for a bang with
// neither its own icon-font glyph nor an image (a brand the icon font
// lacks). Written by codepoint, not pasted, so this assertion cannot be
// silently mangled the way the plan's own glyphs were.
const genericGlyph = String.fromCharCode(0xF002)
const noIconNoImage = menu.parseBangsTsv('d\tDuckDuckGo\thttps://duckduckgo.com/?q=%s\tdefault\tbrowser\t\t\n')
const fallbackGlyphRow = menu.bangRows(noIconNoImage, '!')
assertEqual(fallbackGlyphRow[0].icon, genericGlyph, 'a bang with neither icon nor image falls back to the generic search glyph')

const imagedIconRow = menu.bangRows(bangs, '!gh')
assertEqual(imagedIconRow[0].icon, '', 'a bang backed by an image leaves icon empty so the image renders')

const fs = require('fs')
const menuQml = fs.readFileSync(path.join(root, 'shell/plugins/menu/Menu.qml'), 'utf8')

assert(
  /property var bangs: \[\]/.test(menuQml),
  'menu holds a bangs registry property'
)
assert(
  /root\.bangs = MenuModel\.parseBangsTsv\(bangProc\.collected\)/.test(menuQml),
  'menu parses bang tsv through the model'
)
assert(
  /var bangRows = MenuModel\.bangRows\(root\.bangs, query\)/.test(menuQml),
  'rebuildDisplay consults the bang model'
)
assert(
  /row\.kind === "bang-suggest"[\s\S]{0,120}root\.setFilter\("!" \+ row\.target \+ " "\)/.test(menuQml),
  'activating a suggestion completes the filter instead of launching'
)

// The wiring alone proves nothing if the branches it lives in are hollow --
// pin the actual bodies, not just that the identifiers appear somewhere.
assert(
  /if \(!bangProc\.running\)[\s\S]{0,80}bangProc\.running = true/.test(menuQml),
  'opening the menu loads the bang registry once'
)
assert(
  /if \(bangRows\)[\s\S]{0,60}displayModel\.append\(bangRows\[b\]\)[\s\S]{0,200}return/.test(menuQml),
  'bang rows replace the search results instead of adding to them'
)

// A bang carrying an image (every user-created bang, via omarchy-setup-bang)
// has icon: "" and appIcon: <image>. The row delegate must draw its icon off
// that image role, not off row.kind === "app", or image-backed bangs render
// with no icon at all.
assert(
  /readonly property bool hasImage: row\.appIcon\.length > 0 \|\| row\.isApp/.test(menuQml),
  'the icon delegate treats appIcon as its own role instead of piggybacking on the app kind'
)
assert(
  /id: appIconImage\s*\n\s*visible: row\.hasImage/.test(menuQml),
  'the image element is gated on the image role, so an image-backed bang renders its icon'
)
assert(
  /visible: row\.hasIcon && !row\.hasImage/.test(menuQml),
  'the glyph element yields to an image so the two never draw on top of each other'
)
JS
