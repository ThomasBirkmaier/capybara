#!/bin/bash
# Issue #620: run by the app target's "Pack Claude extension" build phase. Builds the Mac extension
# (build-mcpb.sh) and puts it, the planning guide and a stamp into the app bundle's
# ClaudeExtension/ folder; the app copies them into the exchange folder (`Claude Desktop/`), from
# where iCloud brings them to the Mac. Never fails the app build: without the folder the app simply
# copies nothing, and the warning shows in Xcode's build log.
set -uo pipefail

package_dir="$(cd "$(dirname "$0")/.." && pwd)"
docs="$(cd "$package_dir/../../docs/interchange" && pwd)"
bundle_dir="${TARGET_BUILD_DIR:?}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?}/ClaudeExtension"
rm -rf "$bundle_dir"

version="$(plutil -extract version raw -o - "$package_dir/Extension/manifest.json")"
# The stamp changes with the version and with any change to the packed docs, the manifest, the
# server's own sources or the domain package it links (whose validators and formats decide what a
# plan may hold, review M1), never with a rebuild of the same sources, so the app rewrites the
# folder only when something really changed.
training_sources="$package_dir/../CapybaraTraining/Sources"
hash="$( {
  cat "$docs/claude-desktop-anleitung.md" "$docs/plan-v1.md" "$docs/export-v2.md" "$docs/export-v1.md" \
    "$package_dir/Extension/manifest.json"
  find "$package_dir/Sources" "$training_sources" -name '*.swift' -print0 | sort -z | xargs -0 cat
} | shasum -a 256 | cut -c1-12)"
stamp="$version $hash"

# A clean environment: Xcode's iOS settings (SDKROOT, ARCHS, …) would make swift build target iOS.
# CAPYBARA_EXTENSION_STAMP makes build-mcpb.sh pack the same stamp into the extension, so the
# installed server can compare itself with the one waiting in the folder (review M2).
environment=(HOME="$HOME" PATH="/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="${TMPDIR:-/tmp}" CAPYBARA_EXTENSION_STAMP="$stamp")
[[ -n "${DEVELOPER_DIR:-}" ]] && environment+=(DEVELOPER_DIR="$DEVELOPER_DIR")
[[ -n "${CAPYBARA_MCP_SCRATCH:-}" ]] && environment+=(CAPYBARA_MCP_SCRATCH="$CAPYBARA_MCP_SCRATCH")
# The CI runner ends a cancelled job's processes by this variable (code review A16).
[[ -n "${RUNNER_TRACKING_ID:-}" ]] && environment+=(RUNNER_TRACKING_ID="$RUNNER_TRACKING_ID")
if ! output="$(env -i "${environment[@]}" "$package_dir/Extension/build-mcpb.sh" 2>&1)"; then
  echo "warning: Claude extension not packed into the app: $(printf '%s\n' "$output" | grep -m1 -E 'error' || printf '%s\n' "$output" | tail -n 1)"
  exit 0
fi
mcpb="$(printf '%s\n' "$output" | tail -n 1)"

mkdir -p "$bundle_dir"
cp "$mcpb" "$bundle_dir/capybara.mcpb"
cp "$docs/claude-desktop-anleitung.md" "$bundle_dir/claude-desktop-anleitung.md"
printf '%s\n' "$stamp" >"$bundle_dir/version.txt"
echo "Packed Claude extension $stamp into the app"
