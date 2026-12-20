#!/bin/bash
# Makes a release. Usage: ./release.sh patch|minor|major|X.Y.Z
set -euo pipefail
cd "$(dirname "$0")"
PLIST=App/Info.plist
PB=/usr/libexec/PlistBuddy

[ $# -eq 1 ] || { echo "Usage: ./release.sh patch|minor|major|X.Y.Z"; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "There are uncommitted changes. Commit them first."; exit 1; }

CURRENT=$($PB -c "Print :CFBundleShortVersionString" $PLIST)
IFS=. read -r MAJOR MINOR PATCH <<<"$CURRENT"
case "$1" in
    patch) NEW="$MAJOR.$MINOR.$((PATCH + 1))" ;;
    minor) NEW="$MAJOR.$((MINOR + 1)).0" ;;
    major) NEW="$((MAJOR + 1)).0.0" ;;
    *) [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Not a version: $1"; exit 1; }; NEW="$1" ;;
esac
git rev-parse "v$NEW" >/dev/null 2>&1 && { echo "Tag v$NEW already exists."; exit 1; }

swift test >/dev/null 2>&1 || { echo "Tests fail. Run 'swift test'."; exit 1; }

BUILD=$(( $($PB -c "Print :CFBundleVersion" $PLIST) + 1 ))
$PB -c "Set :CFBundleShortVersionString $NEW" $PLIST
$PB -c "Set :CFBundleVersion $BUILD" $PLIST

# Move the Unreleased notes under the new version.
NOTES=$(awk '/^## \[Unreleased\]/{on=1;next} /^## \[/{on=0} on' CHANGELOG.md)
TODAY=$(date +%Y-%m-%d)
awk -v v="$NEW" -v d="$TODAY" '{print} /^## \[Unreleased\]/{print ""; print "## [" v "] - " d}' CHANGELOG.md > CHANGELOG.tmp
mv CHANGELOG.tmp CHANGELOG.md

git add $PLIST CHANGELOG.md
git commit -q -m "Release v$NEW"
git tag -a "v$NEW" -m "McCommander $NEW"

# The app is built from the tagged commit, so its About box shows that commit.
./build.sh >/dev/null
ZIP="build/McCommander-$NEW.zip"
rm -f "$ZIP"
ditto -c -k --keepParent build/McCommander.app "$ZIP"

# Notarisation: only with a Developer ID signature and saved credentials (see docs/RELEASING.md).
NOTARY_PROFILE=${NOTARY_PROFILE:-McCommander}
if codesign -dvv build/McCommander.app 2>&1 | grep -q "Authority=Developer ID Application" \
    && xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
    echo "Notarising (this takes a few minutes)..."
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple build/McCommander.app
    rm -f "$ZIP"
    ditto -c -k --keepParent build/McCommander.app "$ZIP"
    echo "Notarised."
else
    echo "Not notarised: no Developer ID certificate or no saved notary credentials."
fi

if git remote get-url origin >/dev/null 2>&1; then
    git push -q origin HEAD "v$NEW"
    gh release create "v$NEW" "$ZIP" --title "McCommander $NEW" --notes "${NOTES:-Release $NEW}"
fi
echo "Released v$NEW (build $BUILD): $ZIP"
