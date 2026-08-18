#!/bin/bash

set -euo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/base-test.sh"

test_tmp=$(mktemp -d)
trap 'rm -rf "$test_tmp"' EXIT

fake_omarchy="$test_tmp/omarchy"
fake_home="$test_tmp/home"
mkdir -p "$fake_omarchy/default/omarchy" "$fake_home/.config/omarchy/extensions" "$fake_home/.local/share/applications"

cat >"$fake_omarchy/default/omarchy/omarchy-bangs.jsonc" <<'EOF'
{
  // Full-line comment that the parser must strip.
  "g":  {"icon": "G", "label": "Google",  "url": "https://www.google.com/search?q=%s"},
  "yt": {"icon": "Y", "label": "YouTube", "url": "https://www.youtube.com/results?search_query=%s"},
  "w":  {"icon": "W", "label": "Wikipedia", "url": "https://en.wikipedia.org/wiki/Special:Search?search=%s"},
}
EOF

run_bang_list() {
  HOME="$fake_home" OMARCHY_PATH="$fake_omarchy" bash "$ROOT/bin/omarchy-bang-list"
}

output=$(run_bang_list)
expected_first=$'g\tGoogle\thttps://www.google.com/search?q=%s\tdefault\tbrowser\tG\t'
if [[ $(head -1 <<<"$output") == $expected_first ]]; then
  pass "defaults come out as sorted TSV with intact urls"
else
  printf 'expected: %q\nactual:   %q\n' "$expected_first" "$(head -1 <<<"$output")" >&2
  fail "defaults come out as sorted TSV with intact urls"
fi
if [[ $(wc -l <<<"$output") == 3 ]]; then
  pass "defaults only: three rows"
else
  fail "defaults only: three rows"
fi

cat >"$fake_home/.config/omarchy/extensions/omarchy-bangs.jsonc" <<'EOF'
{
  // User file: adds one, overrides one, disables one.
  "gh": {"label": "GitHub", "url": "https://github.com/search?q=%s", "image": "bang-gh"},
  "g":  {"label": "Startpage", "url": "https://www.startpage.com/sp/search?query=%s"},
  "w":  false,
}
EOF

output=$(run_bang_list)
if grep -q $'^gh\tGitHub\thttps://github.com/search?q=%s\tcustom\tbrowser\t\tbang-gh$' <<<"$output"; then
  pass "custom entries are listed with their image"
else
  fail "custom entries are listed with their image" "$output"
fi
if grep -q $'^g\tStartpage' <<<"$output" && ! grep -q "Google" <<<"$output"; then
  pass "custom entry overrides a default on the same shortcut"
else
  fail "custom entry overrides a default on the same shortcut" "$output"
fi
if [[ $(grep -c $'^g\t' <<<"$output") == 1 ]]; then
  pass "an overridden shortcut appears exactly once"
else
  fail "an overridden shortcut appears exactly once" "$output"
fi
if ! grep -q $'^w\t' <<<"$output"; then
  pass "a false entry removes the default bang"
else
  fail "a false entry removes the default bang" "$output"
fi

cat >"$fake_home/.local/share/applications/YouTube.desktop" <<'EOF'
[Desktop Entry]
Name=YouTube
Exec=omarchy-launch-webapp https://youtube.com
Icon=youtube
X-Omarchy-Bang=v
X-Omarchy-Bang-Url=https://www.youtube.com/results?search_query=%s
EOF

output=$(run_bang_list)
if grep -q $'^v\tYouTube\thttps://www.youtube.com/results?search_query=%s\twebapp\twebapp\t\tyoutube$' <<<"$output"; then
  pass "webapp desktop keys register a webapp bang"
else
  fail "webapp desktop keys register a webapp bang" "$output"
fi

# A CRLF-terminated desktop file must not leak \r into any field: it would
# corrupt the shortcut so it can never match its bang.
printf '[Desktop Entry]\r\nName=Qwant\r\nExec=omarchy-launch-webapp https://qwant.com\r\nIcon=qwant\r\nX-Omarchy-Bang=q\r\nX-Omarchy-Bang-Url=https://www.qwant.com/?q=%%s\r\n' \
  >"$fake_home/.local/share/applications/Qwant.desktop"
output=$(run_bang_list)
if grep -q $'^q\tQwant\thttps://www.qwant.com/?q=%s\twebapp\twebapp\t\tqwant$' <<<"$output"; then
  pass "a CRLF-terminated desktop file parses without a stray carriage return"
else
  fail "a CRLF-terminated desktop file parses without a stray carriage return" "$output"
fi

cat >>"$fake_home/.config/omarchy/extensions/omarchy-bangs.jsonc" <<'EOF'
EOF
# Same shortcut in the user file must beat the webapp definition.
sed -i 's/"gh": {/"v": {"label": "Invidious", "url": "https:\/\/yewtu.be\/search?q=%s"},\n  "gh": {/' \
  "$fake_home/.config/omarchy/extensions/omarchy-bangs.jsonc"
output=$(run_bang_list)
if grep -q $'^v\tInvidious' <<<"$output" && ! grep -q $'^v\tYouTube' <<<"$output"; then
  pass "custom beats webapp on shortcut collision"
else
  fail "custom beats webapp on shortcut collision" "$output"
fi

rm "$fake_home/.config/omarchy/extensions/omarchy-bangs.jsonc"
output=$(run_bang_list)
if grep -q $'^g\tGoogle' <<<"$output"; then
  pass "a missing user file is fine"
else
  fail "a missing user file is fine" "$output"
fi

# The following cases read the REAL shipped defaults file, not the fixture
# above, so they stay independent of it and catch regressions in the shipped
# data itself.
real_home="$test_tmp/real-home"
mkdir -p "$real_home/.config/omarchy/extensions" "$real_home/.local/share/applications"

real_output=$(HOME="$real_home" OMARCHY_PATH="$ROOT" bash "$ROOT/bin/omarchy-bang-list")

if [[ -z $(awk -F'\t' '$6 == "" && $7 == ""' <<<"$real_output") ]]; then
  pass "every shipped default bang has an icon or an image"
else
  fail "every shipped default bang has an icon or an image" "$real_output"
fi

if [[ -z $(awk -F'\t' '$3 !~ /%s/' <<<"$real_output") ]]; then
  pass "every shipped default bang url contains %s"
else
  fail "every shipped default bang url contains %s" "$real_output"
fi

# A malformed entry in the user file (neither an object nor false) must not
# take the shipped defaults down with it.
cat >"$real_home/.config/omarchy/extensions/omarchy-bangs.jsonc" <<'EOF'
{
  "oops": "not an object and not false",
}
EOF

set +e
malformed_output=$(HOME="$real_home" OMARCHY_PATH="$ROOT" bash "$ROOT/bin/omarchy-bang-list" 2>/dev/null)
malformed_status=$?
set -e

if [[ $malformed_status == 0 && $(wc -l <<<"$malformed_output") == 10 ]]; then
  pass "a malformed user entry still yields the ten shipped defaults"
else
  printf 'exit status: %s\n' "$malformed_status" >&2
  fail "a malformed user entry still yields the ten shipped defaults" "$malformed_output"
fi
