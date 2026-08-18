#!/bin/bash

set -euo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/base-test.sh"

require_command file

test_tmp=$(mktemp -d)
trap 'rm -rf "$test_tmp"' EXIT

mock_bin="$test_tmp/bin"
mkdir -p "$mock_bin"

# A valid 1x1 PNG so the mime-type check in the fetcher passes.
png_fixture="$test_tmp/fixture.png"
base64 -d >"$png_fixture" <<'B64'
iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==
B64

# curl mock: `-o <dest>` writes the PNG fixture; a bare page fetch prints HTML
# advertising an apple-touch-icon so the scrape path has something to find.
cat >"$mock_bin/curl" <<SH
#!/bin/bash
dest=""
args=("\$@")
for ((i = 0; i < \${#args[@]}; i++)); do
  if [[ \${args[i]} == "-o" ]]; then
    dest=\${args[i + 1]}
  fi
done
if [[ -n \$dest ]]; then
  cp "$png_fixture" "\$dest"
else
  echo '<html><head><link rel="apple-touch-icon" href="/icon.png"></head></html>'
fi
SH
chmod +x "$mock_bin/curl"

dest="$test_tmp/out.png"
PATH="$mock_bin:$PATH" bash "$ROOT/bin/omarchy-fetch-site-icon" "https://example.com" "$dest"
if [[ -s $dest && $(file -b --mime-type "$dest") == image/png ]]; then
  pass "fetches a site icon by scraping the page"
else
  fail "fetches a site icon by scraping the page"
fi

dest_direct="$test_tmp/direct.png"
PATH="$mock_bin:$PATH" bash "$ROOT/bin/omarchy-fetch-site-icon" --direct "https://example.com/logo.png" "$dest_direct"
if [[ -s $dest_direct ]]; then
  pass "downloads a direct image url with --direct"
else
  fail "downloads a direct image url with --direct"
fi

# curl mock: page fetch prints HTML with no apple-touch-icon link, so the
# scrape path must fall back to a direct download attempt (which succeeds).
cat >"$mock_bin/curl" <<SH
#!/bin/bash
dest=""
args=("\$@")
for ((i = 0; i < \${#args[@]}; i++)); do
  if [[ \${args[i]} == "-o" ]]; then
    dest=\${args[i + 1]}
  fi
done
if [[ -n \$dest ]]; then
  cp "$png_fixture" "\$dest"
else
  echo '<html><head><title>No icon here</title></head></html>'
fi
SH
chmod +x "$mock_bin/curl"

dest_fallback="$test_tmp/fallback.png"
PATH="$mock_bin:$PATH" bash "$ROOT/bin/omarchy-fetch-site-icon" "https://example.com" "$dest_fallback"
if [[ -s $dest_fallback && $(file -b --mime-type "$dest_fallback") == image/png ]]; then
  pass "falls back to a direct download when the page has no apple-touch-icon"
else
  fail "falls back to a direct download when the page has no apple-touch-icon"
fi

# A curl that always fails must produce a non-zero exit and no file.
cat >"$mock_bin/curl" <<'SH'
#!/bin/bash
exit 22
SH
chmod +x "$mock_bin/curl"

dest_fail="$test_tmp/fail.png"
if PATH="$mock_bin:$PATH" bash "$ROOT/bin/omarchy-fetch-site-icon" "https://example.com" "$dest_fail" 2>/dev/null; then
  fail "fails when no icon can be downloaded"
else
  pass "fails when no icon can be downloaded"
fi
