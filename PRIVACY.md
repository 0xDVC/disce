# Privacy

Disce keeps your books, highlights, notes and answers on your Mac. Two things ever leave it, and only when you turn
them on.

## Model requests

With an API key in Settings, Disce sends one section of the book at a time to Anthropic, or to OpenRouter asking for an
endpoint that keeps nothing, to write practice questions, answer Ask and write Show Me figures. Nothing is sent without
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

A report never holds a book's title or words, your highlights, notes, questions or answers, or your API key.

Reports go to the server that sends your test builds, under the key in your invite link, so they can be fixed. Without
an invite link, they stay on your Mac. Disce keeps at most 50 waiting to be sent.

The server files each report as an issue on Disce's GitHub repository, which is private: the people who work on Disce
can read it. The issue holds everything above, and also your name as your invite gave it. The same problem met again,
by you or another tester, adds a line to its issue with your name, the version of Disce and of macOS, the time and the
page, instead of opening a new one.
