# Disce

- Before adding a sheet, alert or other modal, ask why it has to be one. Prefer a card or
  row inline, a popover or side pane, or acting at once with Undo instead of asking "Are you sure?". Never open one
  the reader didn't ask for, and never one from another or one with steps. A modal that remains does one thing, is
  short, and closes with Escape and a labelled button.
- Every commit that changes what a reader notices (a feature, a fix, a change in behaviour) adds a line to
  `CHANGELOG.md` under **Unreleased**, in the right group (Added, Changed, Fixed, Removed, Security), in the same
  commit. Write it as the reader notices it. Commits that change nothing visible, such as tests, need no entry.
- Commit messages follow [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/):
  `type(scope): summary`, such as `fix(reader): keep a Show Me figure still when scroll bars take room`. Types: `feat`
  (something new a reader can do), `fix`, `perf`, `refactor`, `docs`, `test`, `build`, `ci`, `chore` and `revert`.
  The scope is optional and names the area: `reader`, `ask`, `practice`, `show-me`, `library`, `settings`, `bookkit`,
  `updates`, `release`. Write the summary in lower case, in the imperative, without a final period, and as the reader
  notices the change. Add `!` after the type, and a `BREAKING CHANGE:` footer, when a change drops something readers
  or the update server relied on. Earlier commits keep their old messages.
- Versions read `v0.5~preview.12+273`: the twelfth preview (test build) of 0.5, built from the 273rd commit. The part
  before the `~` is the next release in `CHANGELOG.md`, never one already out. Previews count up by one and start again
  at 1 for each release; 0.5's start at 12, after the eleven `v0.4-build…` ones since 0.4. A release is plain `v0.5`.
  Git allows no `~` in a tag, so tags read `v0.5-preview.12+273` and `v0.5+300`; people see the `~` everywhere else.
- On a release, rename Unreleased to the version and date (`## [0.3] - 2026-12-14`), start a new empty Unreleased,
  and update the compare links at the bottom.
- A test build (a new bundle to try) isn't a release, and leaves `CHANGELOG.md` as it is. Make it on a Mac from a
  pushed commit with `scripts/release.sh <version> <build>`, where the version is like `0.5~preview.12` and the
  build is `git rev-list --count HEAD`, then publish the DMG as a GitHub pre-release with
  `scripts/publish-test-build.sh <dmg> <version> <build>` from a git checkout of that commit with `gh` signed in and
  `DISCE_SPARKLE_KEY` set, as the orb has it: the signature is what lets testers' Disce offer the build as an update,
  through the tester server in the private repo 0xDVC/disce-server.
