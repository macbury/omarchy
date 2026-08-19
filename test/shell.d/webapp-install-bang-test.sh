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

cat >"$mock_bin/gtk-update-icon-cache" <<'SH'
#!/bin/bash
exit 0
SH
chmod +x "$mock_bin"/*

icon_fixture="$test_tmp/icon.png"
base64 -d >"$icon_fixture" <<'B64'
iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==
B64

run_install() {
  HOME="$fake_home" OMARCHY_PATH="$fake_omarchy" PATH="$ROOT/bin:$mock_bin:$PATH" \
    bash "$ROOT/bin/omarchy-webapp-install" "$@"
}

run_install "YouTube" "https://youtube.com" "$icon_fixture" "" "" "v" "https://www.youtube.com/results?search_query=%s"
desktop="$fake_home/.local/share/applications/YouTube.desktop"
if grep -q '^X-Omarchy-Bang=v$' "$desktop" && grep -q '^X-Omarchy-Bang-Url=https://www.youtube.com/results?search_query=%s$' "$desktop"; then
  pass "webapp install writes bang desktop keys"
else
  fail "webapp install writes bang desktop keys" "$(cat "$desktop")"
fi

listing=$(HOME="$fake_home" OMARCHY_PATH="$fake_omarchy" bash "$ROOT/bin/omarchy-bang-list")
if grep -q $'^v\tYouTube\thttps://www.youtube.com/results?search_query=%s\twebapp\twebapp\t\tyoutube$' <<<"$listing"; then
  pass "the installed webapp bang shows up in the registry"
else
  fail "the installed webapp bang shows up in the registry" "$listing"
fi

run_install "Plain" "https://example.com" "$icon_fixture"
if ! grep -q 'X-Omarchy-Bang' "$fake_home/.local/share/applications/Plain.desktop"; then
  pass "no bang arguments means no bang keys"
else
  fail "no bang arguments means no bang keys"
fi

# Reinstalling the same app must not trip over the bang it already owns: it
# is otherwise fully idempotent, and a bang should not be the one field the
# installer can never update without hand-editing the .desktop file.
run_install "YouTube" "https://youtube.com" "$icon_fixture" "" "" "v" "https://www.youtube.com/results?search_query=%s&hl=en"
if grep -q '^X-Omarchy-Bang-Url=https://www.youtube.com/results?search_query=%s&hl=en$' "$desktop"; then
  pass "reinstalling the same app with a changed bang url succeeds and updates the url"
else
  fail "reinstalling the same app with a changed bang url succeeds and updates the url" "$(cat "$desktop")"
fi

# A different app has no claim on a shortcut owned by YouTube's .desktop file.
if run_install "AnotherApp" "https://example.com" "$icon_fixture" "" "" "v" "https://another.example/?q=%s" 2>/dev/null; then
  fail "a shortcut owned by a different web app is still rejected"
else
  pass "a shortcut owned by a different web app is still rejected"
fi

# A failing registry read must not read as "no collision found". Stub
# omarchy-bang-list to fail in a controlled way (rather than unsetting
# OMARCHY_PATH) and put it ahead of the real bin/ on PATH so it shadows it.
broken_bin="$test_tmp/broken-bin"
mkdir -p "$broken_bin"
cat >"$broken_bin/omarchy-bang-list" <<'SH'
#!/bin/bash
exit 1
SH
chmod +x "$broken_bin/omarchy-bang-list"

broken_registry_desktop="$fake_home/.local/share/applications/BrokenRegistry.desktop"
if HOME="$fake_home" OMARCHY_PATH="$fake_omarchy" PATH="$broken_bin:$ROOT/bin:$mock_bin:$PATH" \
  bash "$ROOT/bin/omarchy-webapp-install" "BrokenRegistry" "https://example.com" "$icon_fixture" "" "" "br" "https://example.com/?q=%s" 2>/dev/null; then
  fail "a failing registry read aborts argument mode instead of writing the bang unchecked"
else
  pass "a failing registry read aborts argument mode instead of writing the bang unchecked"
fi
if [[ ! -e $broken_registry_desktop ]]; then
  pass "a failing registry read leaves no desktop file behind"
else
  fail "a failing registry read leaves no desktop file behind" "$(cat "$broken_registry_desktop")"
fi

if run_install "Clash" "https://example.org" "$icon_fixture" "" "" "g" "https://example.org/?q=%s" 2>/dev/null; then
  fail "a taken bang shortcut aborts the install"
else
  pass "a taken bang shortcut aborts the install"
fi
if [[ ! -e "$fake_home/.local/share/applications/Clash.desktop" && ! -e "$fake_home/.local/share/icons/hicolor/256x256/apps/clash.png" ]]; then
  pass "a taken bang shortcut leaves no desktop file or icon behind"
else
  fail "a taken bang shortcut leaves no desktop file or icon behind"
fi

if run_install "NoSlot" "https://example.net" "$icon_fixture" "" "" "ns" "https://example.net/search" 2>/dev/null; then
  fail "a bang url without %s aborts the install"
else
  pass "a bang url without %s aborts the install"
fi
if [[ ! -e "$fake_home/.local/share/applications/NoSlot.desktop" && ! -e "$fake_home/.local/share/icons/hicolor/256x256/apps/noslot.png" ]]; then
  pass "a bang url without %s leaves no desktop file or icon behind"
else
  fail "a bang url without %s leaves no desktop file or icon behind"
fi

if run_install "NonHttp" "https://example.io" "$icon_fixture" "" "" "nh" "ftp://example.com/%s" 2>/dev/null; then
  fail "a non-http bang url aborts the install"
else
  pass "a non-http bang url aborts the install"
fi
if [[ ! -e "$fake_home/.local/share/applications/NonHttp.desktop" && ! -e "$fake_home/.local/share/icons/hicolor/256x256/apps/nonhttp.png" ]]; then
  pass "a non-http bang url leaves no desktop file or icon behind"
else
  fail "a non-http bang url leaves no desktop file or icon behind"
fi

if run_install "LoneUrl" "https://example.dev" "$icon_fixture" "" "" "" "https://example.dev/?q=%s" 2>/dev/null; then
  fail "a bang url without a shortcut aborts the install"
else
  pass "a bang url without a shortcut aborts the install"
fi

# A custom JSONC entry that has since claimed the same shortcut always wins
# the registry over a webapp's own .desktop file, even on reinstall.
mkdir -p "$fake_home/.config/omarchy/extensions"
cat >"$fake_home/.config/omarchy/extensions/omarchy-bangs.jsonc" <<'EOF'
{
  "v": {"label": "Custom V", "url": "https://custom.example/?q=%s"}
}
EOF
if run_install "YouTube" "https://youtube.com" "$icon_fixture" "" "" "v" "https://www.youtube.com/results?search_query=%s&hl=es" 2>/dev/null; then
  fail "a shortcut owned by a custom entry is still rejected even when our own file also carries it"
else
  pass "a shortcut owned by a custom entry is still rejected even when our own file also carries it"
fi

# Finding 3 (final review): in interactive mode, a rejected bang must warn and
# drop the bang (BANG_SHORTCUT/BANG_URL cleared) instead of aborting the whole
# install -- by the time a bang is validated there, the icon has already been
# fetched and the user has already answered name, url, and icon. gum is not
# installed in this environment, so the wizard cannot be driven end to end;
# instead, source the script (its BASH_SOURCE guard keeps main() from running)
# to call apply_bang_validation directly, the same function the interactive
# and argument branches both call.
HOME="$fake_home" OMARCHY_PATH="$fake_omarchy" PATH="$ROOT/bin:$mock_bin:$PATH"
export HOME OMARCHY_PATH PATH
source "$ROOT/bin/omarchy-webapp-install"

no_such_desktop_file="$fake_home/.local/share/applications/NoSuchApp.desktop"
bang_err_log="$test_tmp/bang-validation.log"

# apply_bang_validation must be called directly (not through `$(...)`): a
# command substitution forks a subshell, and BANG_SHORTCUT/BANG_URL are
# cleared as a side effect on the real (non-subshell) globals, so capturing
# its warning via command substitution would silently discard that side
# effect and pass for the wrong reason. Redirecting stderr to a file instead
# keeps the call in the current shell.

BANG_SHORTCUT="Bad Shortcut"
BANG_URL="https://example.com/?q=%s"
if apply_bang_validation "true" "$no_such_desktop_file" 2>"$bang_err_log"; then
  bang_err=$(cat "$bang_err_log")
fi
if [[ -z $BANG_SHORTCUT && -z $BANG_URL && $bang_err == *"Warning:"*"lowercase letters"* ]]; then
  pass "interactive mode warns and drops an invalid bang shortcut instead of aborting"
else
  fail "interactive mode warns and drops an invalid bang shortcut instead of aborting" \
    "shortcut=[$BANG_SHORTCUT] url=[$BANG_URL] output=[$bang_err]"
fi

BANG_SHORTCUT="g"
BANG_URL="https://example.com/?q=%s"
if apply_bang_validation "true" "$no_such_desktop_file" 2>"$bang_err_log"; then
  bang_err=$(cat "$bang_err_log")
fi
if [[ -z $BANG_SHORTCUT && -z $BANG_URL && $bang_err == *"already taken"* ]]; then
  pass "interactive mode warns and drops a taken bang shortcut instead of aborting"
else
  fail "interactive mode warns and drops a taken bang shortcut instead of aborting" \
    "shortcut=[$BANG_SHORTCUT] url=[$BANG_URL] output=[$bang_err]"
fi

BANG_SHORTCUT="ns"
BANG_URL="https://example.com/search"
if apply_bang_validation "true" "$no_such_desktop_file" 2>"$bang_err_log"; then
  bang_err=$(cat "$bang_err_log")
fi
if [[ -z $BANG_SHORTCUT && -z $BANG_URL && $bang_err == *"%s"* ]]; then
  pass "interactive mode warns and drops a bang url without %s instead of aborting"
else
  fail "interactive mode warns and drops a bang url without %s instead of aborting" \
    "shortcut=[$BANG_SHORTCUT] url=[$BANG_URL] output=[$bang_err]"
fi

# Argument mode keeps its original contract untouched: apply_bang_validation
# returns non-zero and leaves BANG_SHORTCUT/BANG_URL alone, so the real call
# site's `|| exit 1` still aborts before any icon fetch or file write.
BANG_SHORTCUT="g"
BANG_URL="https://example.com/?q=%s"
if apply_bang_validation "false" "$no_such_desktop_file" 2>"$bang_err_log"; then
  fail "argument mode still rejects a taken bang shortcut instead of dropping it"
else
  bang_err=$(cat "$bang_err_log")
  if [[ -n $BANG_SHORTCUT && -n $BANG_URL && $bang_err == *"Error:"*"already taken"* ]]; then
    pass "argument mode still rejects a taken bang shortcut instead of dropping it"
  else
    fail "argument mode still rejects a taken bang shortcut instead of dropping it" \
      "shortcut=[$BANG_SHORTCUT] url=[$BANG_URL] output=[$bang_err]"
  fi
fi

# No shortcut and no url given at all must stay a no-op either way.
BANG_SHORTCUT=""
BANG_URL=""
if apply_bang_validation "true" "$no_such_desktop_file"; then
  pass "no bang given is a no-op for apply_bang_validation"
else
  fail "no bang given is a no-op for apply_bang_validation"
fi
