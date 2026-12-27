<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/icon-dark.png">
    <img src=".github/icon.png" width="128" height="128" alt="Disce's icon, a coral delta">
  </picture>
</p>

<h1 align="center">Disce</h1>

<p align="center">A book reader for your Mac that helps you learn what you read.</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/screenshot-dark.webp">
    <img src=".github/screenshot.webp" width="930" alt="Disce open at Tree Recursion in a book, with its contents beside the page. “Tree recursion” is selected, and glass under it answers “Why is it called a tree?”, quoting the book in yellow, with A Simpler Case, Go Deeper and Fold Away below">
  </picture>
</p>

Disce is for people who read hard books on purpose: textbooks, technical books and papers they want to still understand a month later. It keeps you in the book and has you do the thinking. It answers your questions from the book’s own words, draws ideas as models you can run, questions you until you can explain an idea yourself, and brings each idea back just before you’d forget it.

Your books stay on your Mac, the AI runs on your own Claude key, and the code is open. *Disce* is Latin for “learn!”.

## What it does

**Read.** Open an EPUB or PDF and read it in pages or as one long scroll. Highlight a key idea, a question, an example or something you disagree with, and add a note to any of them.

**Ask.** Select a passage and ask about it. Disce answers from the book first and shows you the words it relied on.

<p align="center"><img src=".github/ask.webp" width="930" alt="A phrase about Fibonacci numbers is selected, “Why does that make a tree?” is typed under it, and the answer appears beside the words with A Simpler Case, Go Deeper and Fold Away under it"></p>

**See.** Show Me draws an idea beside the page as a small working model. You predict what it will do, then run it and see.

<p align="center"><img src=".github/show-me.webp" width="930" alt="The play button after a paragraph opens a pane beside the page. It asks whether (fib 2) is worked out once, and after an answer is picked, the tree of calls builds up one level at a time"></p>

**Practise.** Disce asks you about what you’ve read, and brings each idea back on a schedule that spaces it out as you get it right. When you miss one, a tutor asks questions that help you reason your way to it, instead of handing you the answer.

## Your Claude API key

Disce has no account and no subscription. Ask, Show Me and the tutor run on Claude, through an API key you bring yourself. **We recommend adding one:** paste an [Anthropic](https://console.anthropic.com) key in Disce › Settings, or an [OpenRouter](https://openrouter.ai) key if you'd rather pay there. You pay the provider directly for what you use. Without a key you can still read, highlight and take notes, and practice asks you to rate your own answers instead.

By default, questions and Ask use Claude Sonnet, and the heavier jobs, such as finding a book's key ideas and drawing ahead for Show Me, use Claude Opus. This is what we measured reading one 260-page book over 20 days:

| What you use | About |
| --- | --- |
| A figure you ask Show Me for (Sonnet) | 14¢ and a minute |
| A figure Show Me draws ahead (Opus) | 45¢ and 2½ minutes |
| A month of reading, daily practice and Ask, Show Me off | $8 |
| The same, plus 20 figures you ask for | $11 |
| The same, with Show Me drawing ahead for the whole book | $17 to $29 |

So keeping Show Me off and asking for a figure when you're stuck costs the least. Claude Max, Ultra and Team plans include monthly API credit you can link to a key in claude.ai's billing settings. Disce can't use a Claude subscription's sign-in token instead of an API key, as Anthropic's terms don't allow it.

## Status

Disce is in beta on macOS 26 or later, and test builds go out by invitation. iPad and iPhone come later. [What’s new](CHANGELOG.md) lists every change.

## Privacy

Your books, highlights and notes stay on your Mac. When you add a key, Disce sends the model one section of the book at a time. [Privacy](PRIVACY.md) lists exactly what leaves your Mac, and when.

## Build

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
cd Disce
xcodegen generate
open Disce.xcodeproj
```

Run the `Disce` scheme, and run the tests with `xcodebuild -scheme Disce test`.

The code that reads and searches EPUBs and PDFs is its own Swift package, [`Disce/BookKit`](Disce/BookKit). It doesn’t depend on the rest of the app, and `swift build` builds it on its own.

To make a DMG, run `scripts/release.sh <version> <build number>`, with a version such as `0.5~preview.12` for a test build. The script refuses to build if an API key is inside the app, and notarises the DMG when `DEVELOPER_ID` is set.

## License

Disce is free software under the [GNU Affero General Public License, version 3](LICENSE). You may use, study, change and share it. If you ship a changed Disce, or run one for others over a network, you must share its source under the same license.

Copyright © 2026 Neil Ohene.

The tutor follows the rules of Jane Street’s [socratic-tutor skill](https://github.com/janestreet/agent_skills/tree/master/socratic-tutor) (MIT, © Jane Street). Updates use [Sparkle](https://github.com/sparkle-project/Sparkle) (MIT). The library shelf, reading calendar, recall cards, text rise and sounds are built from [Bencho](https://bencho.dev) blocks (MIT, © 2026 Lorenzo Cabra).

The book in the screenshot and clips is [*Structure and Interpretation of Computer Programs*](https://github.com/sarabander/sicp) by Harold Abelson and Gerald Jay Sussman with Julie Sussman, in Andres Raba’s edition ([CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/)).
