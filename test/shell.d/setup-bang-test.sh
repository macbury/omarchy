#!/bin/bash

set -euo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/base-test.sh"

test_tmp=$(mktemp -d)
trap 'rm -rf "$test_tmp"' EXIT

fake_omarchy="$test_tmp/omarchy"
fake_home="$test_tmp/home"
mock_bin="$test_tmp/bin"
mkdir -p "$fake_omarchy/default/omarchy" "$fake_home" "$mock_bin"

cat >"$fake_omarchy/default/omarchy/omarchy-bangs.jsonc" <<'EOF'
{
  "g": {"label": "Google", "url": "https://www.google.com/search?q=%s"}
}
EOF

# Icon fetches must not hit the network: pretend every fetch succeeds.
cat >"$mock_bin/omarchy-fetch-site-icon" <<'SH'
#!/bin/bash
mkdir -p "$(dirname "${@: -1}")"
printf 'png' >"${@: -1}"
SH
cat >"$mock_bin/gtk-update-icon-cache" <<'SH'
#!/bin/bash
exit 0
SH
chmod +x "$mock_bin"/*

run_setup() {
  # mock_bin first: the icon-fetch mock must shadow the real bin/ command so
  # the test never talks to the network.
  HOME="$fake_home" OMARCHY_PATH="$fake_omarchy" PATH="$mock_bin:$ROOT/bin:$PATH" \
    bash "$ROOT/bin/omarchy-setup-bang" "$@"
}
run_list() {
  HOME="$fake_home" OMARCHY_PATH="$fake_omarchy" bash "$ROOT/bin/omarchy-bang-list"
}

run_setup so "Stack Overflow" "https://stackoverflow.com/search?q=%s"
bangs_file="$fake_home/.config/omarchy/extensions/omarchy-bangs.jsonc"
if [[ -f $bangs_file ]] && run_list | grep -q $'^so\tStack Overflow\thttps://stackoverflow.com/search?q=%s\tcustom\tbrowser\t\tbang-so$'; then
  pass "argument mode adds a custom bang with a fetched icon"
else
  fail "argument mode adds a custom bang with a fetched icon" "$(run_list)"
fi

echo '// keep me' >>"$bangs_file"
if run_setup imdb "IMDb" "https://www.imdb.com/find/?q=%s" 2>/dev/null; then
  fail "appending requires the file to end with a closing brace"
else
  pass "appending requires the file to end with a closing brace"
fi
sed -i '$ d' "$bangs_file"

run_setup imdb "IMDb" "https://www.imdb.com/find/?q=%s"
if run_list | grep -q $'^imdb\t' && run_list | grep -q $'^so\t'; then
  pass "a second bang appends without clobbering the first"
else
  fail "a second bang appends without clobbering the first" "$(cat "$bangs_file")"
fi

if run_setup g "Google Again" "https://example.com/?q=%s" 2>"$test_tmp/err.log"; then
  fail "a taken shortcut is rejected"
else
  err_output=$(cat "$test_tmp/err.log")
  if [[ $err_output == *"already taken"* ]]; then
    pass "a taken shortcut is rejected"
  else
    fail "a taken shortcut is rejected" "$err_output"
  fi
fi

if run_setup xy "No Slot" "https://example.com/search" 2>/dev/null; then
  fail "a url without %s is rejected"
else
  pass "a url without %s is rejected"
fi

if run_setup xy "Bad Url" "ftp://example.com/%s" 2>/dev/null; then
  fail "a non-http url is rejected"
else
  pass "a non-http url is rejected"
fi

if run_setup "Bad Shortcut" "Name" "https://example.com/?q=%s" 2>/dev/null; then
  fail "shortcuts are limited to lowercase, digits, and dashes"
else
  pass "shortcuts are limited to lowercase, digits, and dashes"
fi

# A hand-written file is normal, not exotic: the docs tell users to hand-edit
# this file, and idiomatic JSON has no trailing comma on the last property.
cat >"$bangs_file" <<'EOF'
// My bangs
{
  "so": {"label": "Stack Overflow", "url": "https://stackoverflow.com/search?q=%s"}
}
EOF
run_setup imdb "IMDb" "https://www.imdb.com/find/?q=%s"
if run_list | grep -q $'^so\t' && run_list | grep -q $'^imdb\t'; then
  pass "appending after an entry with no trailing comma still lists both bangs"
else
  fail "appending after an entry with no trailing comma still lists both bangs" "$(cat "$bangs_file")"
fi

# A comment or blank line can sit between the last entry and the closing
# brace; the inserted comma must land on the entry line, not on either of
# those, and the comment must survive untouched.
cat >"$bangs_file" <<'EOF'
// My bangs
{
  "so": {"label": "Stack Overflow", "url": "https://stackoverflow.com/search?q=%s"}

  // trailing note
}
EOF
if run_list | grep -q $'^so\t' &&
  run_setup imdb "IMDb" "https://www.imdb.com/find/?q=%s" &&
  run_list | grep -q $'^so\t' && run_list | grep -q $'^imdb\t' &&
  grep -q '// trailing note' "$bangs_file"; then
  pass "a comment and blank line before the closing brace do not stop the comma fix"
else
  fail "a comment and blank line before the closing brace do not stop the comma fix" "$(cat "$bangs_file")"
fi

# A last entry that already ends with a comma must not gain a second one.
cat >"$bangs_file" <<'EOF'
// My bangs
{
  "so": {"label": "Stack Overflow", "url": "https://stackoverflow.com/search?q=%s"},
}
EOF
run_setup imdb "IMDb" "https://www.imdb.com/find/?q=%s"
if run_list | grep -q $'^so\t' && run_list | grep -q $'^imdb\t' && ! grep -q ',,' "$bangs_file"; then
  pass "a last entry that already ends with a comma is not doubled"
else
  fail "a last entry that already ends with a comma is not doubled" "$(cat "$bangs_file")"
fi

# awk -v C-style-decodes backslash escapes in the value it's given. jq's
# --arg already escaped these labels correctly for JSON; routing that text
# through `awk -v` re-decodes `\"` into a bare `"` and `\\` into a bare `\`,
# corrupting the JSON delimiters (or the escape itself) and typically
# knocking the whole custom file out of the registry. Assert the label comes
# back out of omarchy-bang-list intact, not merely that the command exited 0.
run_setup dq 'My "Favorite" Site' "https://example.com/?q=%s"
label=$(run_list | awk -F'\t' '$1 == "dq" { print $2 }')
expected='My "Favorite" Site'
if [[ $label == "$expected" ]]; then
  pass "a label with a double quote survives appending intact"
else
  fail "a label with a double quote survives appending intact" "label: [$label]"$'\n'"$(cat "$bangs_file")"
fi

# jq's @tsv doubles a literal backslash when it writes the TSV field, so the
# expected value below carries two backslashes for the label's one -- that
# doubling is @tsv's own correct, unrelated escaping, not the bug.
run_setup bs 'Back\Slash' "https://example.com/?q=%s"
label=$(run_list | awk -F'\t' '$1 == "bs" { print $2 }')
expected='Back\\Slash'
if [[ $label == "$expected" ]]; then
  pass "a label with a backslash survives appending intact"
else
  fail "a label with a backslash survives appending intact" "label: [$label]"$'\n'"$(cat "$bangs_file")"
fi

# append_entry has its own file-shape validation (must end with a closing
# `}`), but the icon fetch used to run before that check was reachable, so a
# rejected append could still leave a bang-<shortcut>.png behind for a bang
# that was never added. Reuse the same broken-closing-brace scenario the
# earlier "requires a closing brace" test already exercises.
echo '// keep me' >>"$bangs_file"
icon_file="$fake_home/.local/share/icons/hicolor/256x256/apps/bang-leak.png"
rm -f "$icon_file"
if run_setup leak "Leak Test" "https://example.com/?q=%s" 2>/dev/null; then
  fail "a rejected append leaves no icon file behind"
else
  if [[ ! -f $icon_file ]]; then
    pass "a rejected append leaves no icon file behind"
  else
    fail "a rejected append leaves no icon file behind" "icon file exists: $icon_file"
  fi
fi
sed -i '$ d' "$bangs_file"

# The merged registry drops `false` tombstones, so a shortcut the user
# already tombstoned in their own file looks free there. Appending past it
# would leave two "g" keys in the same file -- jq's last-wins currently hides
# that only because the append lands after the tombstone; reordering the
# file would resurrect the tombstone and silently kill the new bang. Refuse
# instead.
cat >"$bangs_file" <<'EOF'
// My bangs
{
  "g": false
}
EOF
if run_setup g "Google Again" "https://example.com/?q=%s" 2>"$test_tmp/err.log"; then
  fail "a previously tombstoned shortcut is refused, not appended past"
else
  err_output=$(cat "$test_tmp/err.log")
  if [[ $err_output == *"tombstone"* && $(grep -c '"g"' "$bangs_file") == 1 ]]; then
    pass "a previously tombstoned shortcut is refused, not appended past"
  else
    fail "a previously tombstoned shortcut is refused, not appended past" "$err_output"$'\n'"$(cat "$bangs_file")"
  fi
fi
if ! run_list | grep -q $'^g\t'; then
  pass "the tombstoned shortcut stays disabled after the refused attempt"
else
  fail "the tombstoned shortcut stays disabled after the refused attempt" "$(run_list)"
fi
