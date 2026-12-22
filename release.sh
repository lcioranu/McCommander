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

# Checked before anything is changed: a release that is not notarised is refused by macOS on other Macs.
NOTARY_PROFILE=${NOTARY_PROFILE:-McCommander}
security find-identity -v -p codesigning | grep "Developer ID Application" >/dev/null \
    || { echo "No Developer ID Application certificate in the keychain. See docs/RELEASING.md."; exit 1; }
xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
    || { echo "Cannot sign in to Apple's notary service with the saved credentials '$NOTARY_PROFILE'. See docs/RELEASING.md."; exit 1; }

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
# Without extended attributes: other unzip tools turn them into "._" files, which break the signature.
make_zip() { rm -f "$ZIP"; ditto -c -k --norsrc --noextattr --keepParent build/McCommander.app "$ZIP"; }

not_published() {
    echo "Nothing was published. The commit and tag v$NEW exist only on this Mac; docs/RELEASING.md says how to undo them."
}
trap not_published ERR
make_zip
echo "Notarising (this takes a few minutes)..."
xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple build/McCommander.app
make_zip

# The zip is unpacked and checked as a user would get it.
CHECK=$(mktemp -d)
unzip -q "$ZIP" -d "$CHECK"
codesign --verify --deep --strict "$CHECK/McCommander.app"
xcrun stapler validate -q "$CHECK/McCommander.app"
spctl -a "$CHECK/McCommander.app"
rm -rf "$CHECK"
trap - ERR
echo "Notarised."

if git remote get-url origin >/dev/null 2>&1; then
    git push -q origin HEAD "v$NEW"
    gh release create "v$NEW" "$ZIP" --title "McCommander $NEW" --notes "${NOTES:-Release $NEW}"
fi
echo "Released v$NEW (build $BUILD): $ZIP"
