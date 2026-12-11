# Disce

- Every commit that changes what a reader notices (a feature, a fix, a change in behaviour) adds a line to
  `CHANGELOG.md` under **Unreleased**, in the right group (Added, Changed, Fixed, Removed, Security), in the same
  commit. Write it as the reader notices it. Commits that change nothing visible, such as tests, need no entry.
- On a release, rename Unreleased to the version and date (`## [0.3] - 2026-12-14`), start a new empty Unreleased,
  and update the compare links at the bottom.
