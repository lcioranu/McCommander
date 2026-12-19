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

## Going back

Check out the previous tag and build it: `git checkout vX.Y.Z && ./build.sh --install`.
