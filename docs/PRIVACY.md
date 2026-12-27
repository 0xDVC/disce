# Privacy

Disce keeps your books, highlights, notes and answers on your Mac. Three things ever leave it, and only when you turn
them on.

## Model requests

With an API key in Settings, Disce sends one section of the book at a time to Anthropic, or to OpenRouter asking for an
endpoint that keeps nothing, to write practice questions, including one for each highlight practice asks about, with what you asked and noted on it, answer Ask and write Show Me figures. Nothing is sent without
a key.

Between Show Me figures, Claude may keep Disce's own drawing instructions in memory for about an hour after each use, so they cost
less to send again. They hold none of your book or your words.

Disce counts each request's tokens and cost for the Usage page in Settings. The counts hold none of your book or your
words, and stay on your Mac.

## Problem reports

The first time Disce opens, a card at the foot of the library asks whether to send problem reports. Nothing is sent
until you choose **Send**, and you can turn them off in Settings at any time.

A report is sent when something goes wrong, including problems Disce notices that you might not: a crash or a freeze,
a highlight it can't find on its page, an error in the page's script, a Show Me figure that fails its check, or a
model request that fails. Each report holds:

- what went wrong, in Disce's own words, such as "highlight not found";
- whether the book is an EPUB or a PDF, the page or chapter number, the layout and the theme;
- the version of Disce and of macOS;
- the kinds of the last 20 things you did in that book, such as "read" or "highlighted", with their page numbers and
  times;
- for a crash or a freeze, the call stack macOS records.

These reports never hold a book's title or words, your highlights, notes, questions or answers, or your API key.

## Flags

In practice, a flag beside each question and each of the tutor's messages lets you say it's off. The first time you flag
something, Disce asks whether flags may be sent. This is a separate choice from problem reports: until you choose
**Send**, every flag stays on your Mac, and you can turn it off in Settings at any time. Each flag holds:

- the words you flagged, up to 600 characters, which can quote the book, your highlight or your answer. When Disce only
  showed you your highlight, with no question of its own, the words are left out;
- the reason you picked and what you wrote about it;
- how it was made: the kind of highlight or idea, the kind of question, the tutor's moves so far by name, such as
  "narrower", and the model set for practice;
- whether the book is an EPUB or a PDF, the page or chapter number, the layout and theme, the time, and the version of
  Disce and of macOS.

A flag adds no book title, no other words of yours, no list of what you did before, and not how your answers were
rated. They're used only to fix Disce's questions and tutor.

## Where they go

Reports and flags go to the server that sends your test builds, under the key in your invite link, so they can be fixed. Without
an invite link, they stay on your Mac. Disce keeps at most 50 waiting to be sent.

The server files each report as an issue on a private GitHub repository kept for reports, apart from Disce's public
code: only the people who work on Disce can read it. The issue holds everything above, and also your name as your
invite gave it. The same problem met again, by you or another tester, adds a line to its issue with your name, the
version of Disce and of macOS, the time and the page, instead of opening a new one.

Flags are deleted 90 days after their issue is closed, from GitHub and from the server. To have your reports or flags
deleted sooner, ask whoever sent your invite.
