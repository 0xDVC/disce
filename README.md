# Disce

> The goal isn’t to make learning effortless. It’s to make the effort worthwhile.

*Disce* is Latin for "learn!".

A personal reading and learning app for the Mac (iPad and iPhone later). Layer 1 is the reader: open an EPUB or PDF, read it in pages or scroll, and highlight passages with a meaning and a note. Practice and the AI disce come in later layers.

## Build

Needs Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
cd Disce
xcodegen generate
open Disce.xcodeproj
```

Run the `Disce` scheme. Run the tests with `xcodebuild -scheme Disce test`.

To make a DMG others can download, run `scripts/release.sh <version> <build number>`. It builds without an Anthropic key, so readers add their own in Disce › Settings, and it notarises the DMG when `DEVELOPER_ID` is set.

Books are copied into the app's sandboxed library (`~/Library/Containers/com.neilohene.disce`) and never leave the Mac.

## License

Disce is free software under the [GNU General Public License, version 3](LICENSE). You may use, study, change and
share it; anyone who ships a changed Disce must share its source under the same license.

Copyright © 2026 Neil Ohene.

The tutor follows the rules of Jane Street's [socratic-tutor skill](https://github.com/janestreet/agent_skills/tree/master/socratic-tutor)
(MIT, © Jane Street). Updates use [Sparkle](https://github.com/sparkle-project/Sparkle) (MIT).
