#!/bin/bash
# Issue #524: builds the Capybara MCP server and packs it as a Claude Desktop extension.
#
#   Packages/CapybaraMCP/Extension/build-mcpb.sh
#
# Writes Packages/CapybaraMCP/.build/capybara.mcpb; double-click it to install it in Claude Desktop.
# The app build runs it through pack-into-app.sh, and the app drops the result into the exchange
# folder (issue #620). The planning guide and the format docs from docs/interchange/ go into docs/
# next to server/, where the server reads them.
# Needs Xcode (set DEVELOPER_DIR=/Applications/Xcode.app if xcode-select points at the Command Line Tools).
set -euo pipefail

package_dir="$(cd "$(dirname "$0")/.." && pwd)"
docs_source="$(cd "$package_dir/../../docs/interchange" && pwd)"
cd "$package_dir"

# CAPYBARA_MCP_SCRATCH: a build folder outside the checkout. "Mac checks" sets it so the build stays
# incremental between runs (the checkout's .build is wiped each run, issue #1085); a hand build
# and the App Store archive leave it unset and build in .build.
scratch=()
[[ -n "${CAPYBARA_MCP_SCRATCH:-}" ]] && scratch=(--scratch-path "$CAPYBARA_MCP_SCRATCH")
swift build -c release --product capybara-mcp ${scratch[@]+"${scratch[@]}"}
binary="$(swift build -c release --show-bin-path ${scratch[@]+"${scratch[@]}"})/capybara-mcp"

stage=".build/mcpb"
output=".build/capybara.mcpb"
rm -rf "$stage" "$output"
mkdir -p "$stage/server" "$stage/docs"
cp Extension/manifest.json "$stage/manifest.json"
cp "$binary" "$stage/server/capybara-mcp"
chmod 755 "$stage/server/capybara-mcp"
# Keep this list in step with GuideLibrary.fileNames.
for doc in claude-desktop-anleitung.md plan-v1.md export-v2.md export-v1.md; do
  cp "$docs_source/$doc" "$stage/docs/$doc"
done
# Review M2: the app build passes its stamp ("<version> <hash>", pack-into-app.sh); the server
# compares it with the stamp the app left in the exchange folder. A hand build carries none.
if [[ -n "${CAPYBARA_EXTENSION_STAMP:-}" ]]; then
  printf '%s\n' "$CAPYBARA_EXTENSION_STAMP" >"$stage/docs/version.txt"
fi

# Smoke test: the packed binary answers initialize and finds its packed guide.
reply="$(printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"planning_guide","arguments":{}}}' \
  | "$stage/server/capybara-mcp" --folder "$package_dir" 2>/dev/null)"
case "$reply" in
  *'"serverInfo"'*) ;;
  *) echo "capybara-mcp did not answer initialize: $reply" >&2; exit 1 ;;
esac
case "$reply" in
  *'Planungsanleitung'*'"isError":false'* | *'"isError":false'*'Planungsanleitung'*) ;;
  *) echo "capybara-mcp did not find its packed guide: $reply" >&2; exit 1 ;;
esac

(cd "$stage" && zip -qrX "../capybara.mcpb" manifest.json server docs)
echo "$package_dir/$output"
