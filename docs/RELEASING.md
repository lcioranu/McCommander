# Versions and releases

McCommander has one version, in Semantic Versioning (MAJOR.MINOR.PATCH). It is stored only in
`App/Info.plist`:

- `CFBundleShortVersionString`: the version, for example `0.1.0`
- `CFBundleVersion`: the build number, which only goes up

Nobody edits these by hand. The About box shows version, build number and git commit.

## Making a release

1. Describe the changes under `## [Unreleased]` in `CHANGELOG.md` and commit everything.
2. Run `./release.sh patch` (or `minor`, `major`, or an exact `X.Y.Z`).

The script refuses to run with uncommitted changes or failing tests. It raises the version and the
build number, moves the Unreleased notes under the new version and date, commits `Release vX.Y.Z`,
creates the tag `vX.Y.Z`, and builds `build/McCommander-X.Y.Z.zip` from that commit. When the
repository has a GitHub remote it also pushes the tag and creates a GitHub Release with the notes and the zip.

## Signing and notarisation

Without these, macOS refuses to open a downloaded build until the user allows it by hand. Both need a paid
Apple Developer account and are set up once per Mac:

1. A **Developer ID Application** certificate in the keychain: Xcode › Settings › Accounts › Manage
   Certificates › + › Developer ID Application. `./build.sh` signs with it when it is there.
2. Credentials for the notary service, saved in the keychain under the name `McCommander`:

       xcrun notarytool store-credentials McCommander --apple-id <apple id> --team-id <team id>

   It asks for an app-specific password, made at account.apple.com › Sign-In and Security.

   The password is used only on this Mac, to sign in to the notary service. It is not part of the app and
   people who download the app never need it. `xcrun notarytool history --keychain-profile McCommander`
   prints a list, perhaps empty, when the credentials are saved.

`./release.sh` sends the build to Apple, waits for the answer, attaches the ticket to the app, makes the zip
and checks the unpacked copy before it publishes anything. When the certificate or the credentials are missing
it stops before it changes anything.

When Apple refuses the build, or the check fails, nothing is published, but the release commit and its tag
exist on this Mac. Undo them, fix the cause and run the script again:

    git tag -d vX.Y.Z
    git reset --hard HEAD~1     # only when the last commit is "Release vX.Y.Z"

To notarise a build without making a release:

    ./build.sh
    ditto -c -k --norsrc --noextattr --keepParent build/McCommander.app /tmp/McCommander.zip
    xcrun notarytool submit /tmp/McCommander.zip --keychain-profile McCommander --wait
    xcrun stapler staple build/McCommander.app
    spctl -a -vv build/McCommander.app      # says "source=Notarized Developer ID" when it worked

When Apple refuses a build, `xcrun notarytool log <submission id> --keychain-profile McCommander` gives
the reason.

## Going back

Check out the previous tag and build it: `git checkout vX.Y.Z && ./build.sh --install`.
