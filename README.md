<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/icon-dark.png">
    <img src=".github/icon.png" width="128" height="128" alt="Disce's icon, a coral delta">
  </picture>
</p>

<h1 align="center">Disce</h1>

<p align="center">Read books on your Mac, and understand them.</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/screenshot-dark.webp">
    <img src=".github/screenshot.webp" width="930" alt="Disce open at Tree Recursion in a book, with its contents beside the page. “Tree recursion” is selected, and glass under it answers “Why is it called a tree?”, quoting the book in yellow, with A Simpler Case, Go Deeper and Fold Away below">
  </picture>
</p>

> The goal isn’t to make learning effortless. It’s to make the effort worthwhile.

*Disce* is Latin for “learn!”.

## What it does

**Read.** Open an EPUB or PDF, in pages or as one long scroll. Highlight a key idea, a question, an example or something you disagree with, and add a note.

**Ask.** Select a passage and ask about it. Disce looks for the answer in the book first.

<p align="center"><img src=".github/ask.webp" width="930" alt="A phrase about Fibonacci numbers is selected, “Why does that make a tree?” is typed under it, and the answer appears beside the words with A Simpler Case, Go Deeper and Fold Away under it"></p>

**See.** Show Me draws an idea beside the page. You predict what happens, then watch it happen.

<p align="center"><img src=".github/show-me.webp" width="930" alt="The play button after a paragraph opens a pane beside the page. It asks whether (fib 2) is worked out once, and after an answer is picked, the tree of calls builds up one level at a time"></p>

**Practise.** Disce asks about what you’ve read. When you miss an idea, a tutor helps you reason your way to it.

Reading and highlighting work on their own. Ask, Show Me and practice’s questions need your own API key, from Anthropic or OpenRouter.

## Status

Disce is in beta, by invitation, for macOS 26 or later. [What’s new](CHANGELOG.md) lists every change. iPad and iPhone come later.

## Privacy

Your books, highlights and notes are kept on your Mac. With a key, Disce sends the model a section of the book at a time. [Privacy](PRIVACY.md) says exactly what leaves your Mac, and when.

## Build

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
cd Disce
xcodegen generate
open Disce.xcodeproj
```

Run the `Disce` scheme. To run the tests, use `xcodebuild -scheme Disce test`.

Reading and searching EPUBs and PDFs is a Swift package of its own, [`Disce/BookKit`](Disce/BookKit). It knows nothing of the rest of the app, and builds alone with `swift build`.

`scripts/release.sh <version> <build number>` makes a DMG, without an API key in it. A test build's version is like `0.5~preview.12`. It notarises the DMG when `DEVELOPER_ID` is set.

## License

Disce is free software under the [GNU Affero General Public License, version 3](LICENSE). You may use, study, change and share it. Anyone who ships a changed Disce, or runs a changed version for others over a network, must share its source under the same license.

Copyright © 2026 Neil Ohene.

The tutor follows the rules of Jane Street’s [socratic-tutor skill](https://github.com/janestreet/agent_skills/tree/master/socratic-tutor) (MIT, © Jane Street). Updates use [Sparkle](https://github.com/sparkle-project/Sparkle) (MIT).

The book in the screenshot and clips is [*Structure and Interpretation of Computer Programs*](https://github.com/sarabander/sicp) by Harold Abelson and Gerald Jay Sussman with Julie Sussman, in Andres Raba’s edition ([CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/)).
