# Disce

- Every commit that changes what a reader notices (a feature, a fix, a change in behaviour) adds a line to
  `CHANGELOG.md` under **Unreleased**, in the right group (Added, Changed, Fixed, Removed, Security), in the same
  commit. Write it as the reader notices it. Commits that change nothing visible, such as tests, need no entry.
- On a release, rename Unreleased to the version and date (`## [0.3] - 2026-12-14`), start a new empty Unreleased,
  and update the compare links at the bottom.
- A test build (a new bundle to try) isn't a release, and leaves `CHANGELOG.md` as it is. Make it on a Mac from a
  pushed commit with `scripts/release.sh <version> <build>`, where the build is `git rev-list --count HEAD`, then
  publish the DMG as a GitHub pre-release with `scripts/publish-test-build.sh <dmg> <version> <build>` from a git
  checkout of that commit with `gh` signed in and `DISCE_SPARKLE_KEY` set, as the orb has it: the signature is what
  lets testers' Disce offer the build as an update, through the tester server in `updates/`.
