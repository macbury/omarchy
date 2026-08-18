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
