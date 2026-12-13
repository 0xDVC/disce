#!/bin/bash
# Puts a test build on the repo's Releases page as a pre-release, to download from GitHub:
#
#   scripts/publish-test-build.sh build/Disce-0.1.dmg 0.1 112
#
# Run it where gh is signed in, after scripts/release.sh made the DMG from this checkout's HEAD. HEAD must be pushed,
# and the build number must be its commit count (git rev-list --count HEAD), as release.sh was given.
# The release is tagged v<version>-build<build>, and its notes list the CHANGELOG entries added since the last test
# build. A test build isn't a release: CHANGELOG.md keeps its Unreleased, and Check for Updates doesn't offer it.
set -euo pipefail

usage='usage: scripts/publish-test-build.sh <dmg> <version> <build number>'
dmg=${1:?$usage}
version=${2:?$usage}
build=${3:?$usage}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
asset=$work/Disce-$version-build$build.dmg
cp "$dmg" "$asset"
cd "$(dirname "$0")/.."

git fetch --quiet --tags origin
commit=$(git rev-parse HEAD)
count=$(git rev-list --count HEAD)
[ "$count" = "$build" ] || { echo "Stopped: HEAD is build $count, not $build." >&2; exit 1; }
[ -n "$(git branch -r --contains HEAD)" ] || { echo "Stopped: push HEAD first, so GitHub can tag it." >&2; exit 1; }

# Each CHANGELOG entry on one line after its group, such as "Added<TAB>- Ask reads back through…".
entries() {
  git show "$1:CHANGELOG.md" | awk '
    function flush() { if (entry != "") print group "\t" entry; entry = "" }
    /^### / { flush(); group = substr($0, 5); next }
    /^- / { flush(); entry = $0; next }
    /^ +[^ ]/ && entry != "" { line = $0; sub(/^ +/, "", line); entry = entry " " line; next }
    { flush() }
    END { flush() }'
}

prev=$(git describe --tags --abbrev=0 --match 'v*-build*' HEAD^ 2>/dev/null || true)
{
  echo "A test build of Disce $version, made from ${commit:0:7}. Test builds don't come through Check for Updates: download each one here."
  echo
  echo "## Install"
  echo
  echo "1. Download **Disce-$version-build$build.dmg** below, open it, and drag Disce to Applications, replacing the old copy."
  echo "2. Open Disce. If macOS blocks it, go to System Settings › Privacy & Security and click **Open Anyway**."
  echo "3. If Open Anyway doesn't appear, run \`xattr -dr com.apple.quarantine /Applications/Disce.app\` in Terminal."
  if [ -n "$prev" ]; then
    entries "$prev" | cut -f2 > "$work/old"
    new=$(entries "$commit" | awk -F'\t' -v old="$work/old" '
      BEGIN { while ((getline line < old) > 0) seen[line] }
      !($2 in seen) { if ($1 != group) { group = $1; print "\n### " group } print $2 }')
    echo
    echo "## New since build ${prev##*-build}"
    echo "${new:-Nothing a reader would notice.}"
  fi
  echo
  echo "SHA-256: \`$(shasum -a 256 "$asset" | cut -d' ' -f1)\`"
} > "$work/notes.md"

gh release create "v$version-build$build" "$asset" --target "$commit" --prerelease \
  --title "Disce $version, test build $build" --notes-file "$work/notes.md"
