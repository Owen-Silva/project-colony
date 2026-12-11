#!/usr/bin/env bash
# Lane dev-channel: publish a "Project Colony Dev" build to the rolling GitHub prerelease tagged `dev` (the dev builds'
# updater reads releases/tags/dev; release builds read releases/latest, which never returns a prerelease).
# Run by the lead, from the repo root, on the artifacts of a tools/cloud_export_dev.sh run:
#   bash tools/publish_dev.sh <dir with ProjectColony-dev.exe, ProjectColony-dev.exe.sha256, dev_stamp.txt> [--dry-run]
# Refuses unless the exe's sha256 matches its .sha256 file and dev_stamp.txt holds a "<x.y.z>-dev.<sha>" version.
# Touches ONLY the `dev` tag/release: creates it as a prerelease (never "latest") or re-uploads both assets with
# --clobber, rewrites its title + notes (build version and date: the updater reads the version from them) and points
# the `dev` tag at the build commit. Never touches releases/latest or any other tag. Needs gh logged in (no tokens here).
set -euo pipefail
REPO=Owen-Silva/project-colony
TAG=dev
DIR=${1:-}
DRY=0
[ "${2:-}" = "--dry-run" ] && DRY=1
[ -n "$DIR" ] && [ -d "$DIR" ] || { echo "usage: bash tools/publish_dev.sh <artifacts dir> [--dry-run]"; exit 2; }
EXE="$DIR/ProjectColony-dev.exe"
SHAF="$DIR/ProjectColony-dev.exe.sha256"
[ -s "$EXE" ] && [ -s "$SHAF" ] || { echo "REFUSED: $EXE or $SHAF missing"; exit 1; }
WANT=$(head -c 200 "$SHAF" | tr -d '\r' | awk '{print tolower($1); exit}')
HAVE=$(sha256sum "$EXE" | cut -d' ' -f1)
if [ "${#WANT}" != "64" ] || [ "$WANT" != "$HAVE" ]; then
	echo "REFUSED: sha256 mismatch: file says '$WANT', exe is '$HAVE'"
	exit 1
fi
VER=$(grep -aoE "[0-9]+\.[0-9]+(\.[0-9]+)?-dev\.[0-9a-f]{7}" "$DIR/dev_stamp.txt" 2>/dev/null | head -1 || true)
DATE=$(grep -aoE "[0-9]{4}-[0-9]{2}-[0-9]{2}" "$DIR/dev_stamp.txt" 2>/dev/null | head -1 || true)
[ -n "$VER" ] || { echo "REFUSED: no <x.y.z>-dev.<sha> version in $DIR/dev_stamp.txt"; exit 1; }
[ -n "$DATE" ] || DATE=$(date -u +%Y-%m-%d)
SHORT=${VER##*-dev.}
FULL=$(git rev-parse --verify --quiet "$SHORT^{commit}" || true)
[ -n "$FULL" ] || { echo "REFUSED: build commit $SHORT is not in this clone (git fetch origin lane/dev-channel first)"; exit 1; }
git ls-remote --exit-code origin >/dev/null || { echo "REFUSED: origin unreachable"; exit 1; }
git branch -r --contains "$FULL" | grep -q . || { echo "REFUSED: $FULL is on no pushed branch"; exit 1; }
TITLE="Project Colony Dev $VER"
NOTES=$(printf 'Dev build %s (%s), commit %s.\n\nThe newest reviewed, tested integration code: not a release, may break. Installs as "Project Colony Dev" with its own saves (%%APPDATA%%\\Godot\\app_userdata\\Project Colony Dev) and updates itself from this prerelease. Release builds never see it.\n\nsha256 %s  ProjectColony-dev.exe' "$VER" "$DATE" "$FULL" "$HAVE")
run() { echo "+ $*"; [ "$DRY" = "1" ] || "$@"; }
echo "publishing $VER ($DATE) from $DIR, exe sha256 $HAVE"
if gh release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
	PRE=$(gh release view "$TAG" -R "$REPO" --json isPrerelease -q .isPrerelease)
	[ "$PRE" = "true" ] || { echo "REFUSED: release '$TAG' exists and is not a prerelease; fix it by hand"; exit 1; }
	run gh release upload "$TAG" "$EXE" "$SHAF" --clobber -R "$REPO"
	run gh api -X PATCH "repos/$REPO/git/refs/tags/$TAG" -f sha="$FULL" -F force=true --silent
	run gh release edit "$TAG" -R "$REPO" --prerelease --latest=false --title "$TITLE" --notes "$NOTES"
else
	run gh release create "$TAG" "$EXE" "$SHAF" -R "$REPO" --prerelease --latest=false --target "$FULL" --title "$TITLE" --notes "$NOTES"
fi
if [ "$DRY" = "0" ]; then
	gh release view "$TAG" -R "$REPO" --json tagName,name,isPrerelease,assets -q '"\(.tagName) | \(.name) | prerelease=\(.isPrerelease) | \([.assets[].name] | join(", "))"'
	gh api "repos/$REPO/releases/latest" -q '"releases/latest is still: \(.tag_name)"'
fi
echo "PUBLISH DEV OK $VER"
