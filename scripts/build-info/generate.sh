#!/bin/bash
# Writes BuildInfo.swift for Settings › About: version, branch (or the tag of a detached commit),
# commit and build date. Run by the app target's "Generate BuildInfo.swift" build phase
# (issue #888); `BuildInfoScriptTests` in the CapybaraTraining package runs it against throwaway
# Git repositories.
#
#   scripts/build-info/generate.sh <source root> <output file> <version> [<build number>]
#
# About shows the version alone ("2.6") and the build date as local "2026-12-07 18:10:32";
# backups and exports keep the version with its build number ("2.6 (2)") in `fullVersion`.
#
# Asks Git instead of reading .git/HEAD: in a Git worktree .git is a file, not a folder, and the
# file reading gave "unknown" for the App Store build archived from one. Never fails the build:
# without Git or outside a checkout it writes "unknown".
set -uo pipefail

src="$1"
out="$2"
version="$3"
build="${4:-}"
full_version="$version${build:+ ($build)}"

branch=unknown
commit=unknown
# Stop Git from climbing above the source root, so a copy without .git inside some other
# repository doesn't report that repository's branch.
export GIT_CEILING_DIRECTORIES
GIT_CEILING_DIRECTORIES="$(dirname "$src")"
if command -v git >/dev/null 2>&1 && git -C "$src" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  if sha="$(git -C "$src" rev-parse --verify -q HEAD)"; then
    commit="${sha:0:7}"
    if name="$(git -C "$src" symbolic-ref --short -q HEAD)"; then
      branch="$name"
    elif tag="$(git -C "$src" describe --tags --exact-match HEAD 2>/dev/null)"; then
      branch="$tag"
    else
      branch=detached
    fi
  fi
fi

# Escape backslashes and double quotes so the values stay valid inside Swift string literals
# (Git permits " in ref names).
esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }
build_date="$(date '+%Y-%m-%d %H:%M:%S')"

mkdir -p "$(dirname "$out")"
tmp="$out.tmp.$$"
cat >"$tmp" <<SWIFT
// Generated at build time by scripts/build-info/generate.sh. Do not edit.
enum BuildInfo {
    static let version = "$(esc "$version")"
    static let fullVersion = "$(esc "$full_version")"
    static let branch = "$(esc "$branch")"
    static let commit = "$(esc "$commit")"
    static let buildDate = "$(esc "$build_date")"
}
SWIFT
mv "$tmp" "$out"
