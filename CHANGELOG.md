# Changelog

Every change worth noticing in Disce goes here, newest first. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html): until 1.0, a minor version (0.3) can change anything.
Test builds are previews of the next version: `v0.5~preview.12+273` is the twelfth preview of 0.5, from the 273rd commit.

Add each change under **Unreleased** in the same commit that makes it, under one of: Added, Changed, Deprecated,
Removed, Fixed, Security. Write it as a reader would notice it, not as the code changed. On release, rename
Unreleased to the version and date, and copy that section into the update's notes, `Disce-<version>.md`.

## [Unreleased]

### Added
- A blue dot beside a passage opens the questions you asked there.
- While Ask thinks, light passes over the words you asked about; point at a page link under an answer and the words it
  rests on light up.
- When an answer in Ask turns on something easier to see than to read, a line under it offers to show you, such as
  "Show me how the queue grows when requests outpace the server". Nothing is drawn unless you click it, and later the
  same line opens the figure.
- A flag beside every practice question and tutor's message. Say what's off, in a click or in your own words. The first
  time, Disce asks whether flags may go to its makers or stay on your Mac; Settings › Privacy changes it. A flagged
  question isn't asked again. A flag you send is deleted 90 days after its issue is closed.
- Drawings a book embeds, such as every figure in *Structure and Interpretation of Computer Programs*, act like its
  other figures: click one to see it large, or right-click to ask about it, highlight it, add a note or copy it.
- Edit › Undo (⌘Z) puts back a bookmark you removed, from the ribbon, ⌘D or the sidebar, as it does a highlight.
- Copy from the ⋯ menu says it worked: the dots turn to a tick for a moment. Copy with Citation says which page went
  with the words, and Copy in a highlight's right-click menu says Copied at the foot of the page.
- When a round of practice ends and ideas you've read haven't come up yet, Practice says how many and has Keep Going.
- A greyed Show Me button marks where each figure being drawn will appear, on the page itself, and turns coral when
  the figure is ready. One being drawn for a section waits at that section's end.
- In Settings, Show Me says about how many minutes each figure has left. One nobody is making, such as an idea in a
  section you've read past, says Not drawn and has Draw It, where it used to say Waiting for good. Show More lists
  every idea.

### Changed
- When you answer a practice question right but unsure ("I guess", "not sure", a question mark), or weigh two
  possibilities, the tutor asks you once to settle it yourself, on the book's own case, before it names the idea or
  moves to an everyday example.
- Disce is now licensed under the GNU Affero General Public License, version 3, instead of the GNU GPL.
- Practice schedules with FSRS-6, the scheduler Anki offers, and works it out exactly as its reference version does. A
  question you missed a long while after learning it no longer keeps nearly all its strength, and questions learned in
  one sitting come back over a few days rather than all on one morning. Ideas you've already practised get new dates
  from your answers so far.
- Answers in Ask are set in the book's type beside the page, without chat bubbles or the passage repeated.
- Clicking a highlight opens your note on the same glass as Ask, with the colours and ⋯ under it and “Ask about this”
  resting below. The passage is no longer repeated in it. Point at a colour and an empty note asks its question. It
  saves as you type, so Done is gone; Esc, ⌘↩ or a click away puts it away.
- Select words and one piece of glass opens beside them: type to ask, or pick a colour. Asking no longer opens a
  separate card, and the words are only highlighted once you send a question.
- Test builds are named after the version they lead to: `v0.5~preview.12+273` is the twelfth preview of 0.5. Before, they
  kept the last version's number and a build number, as in 0.4 (267).
- Books open in about half the time, or a third for the first one after starting Disce, as it gets a page ready while
  you're in the library. The words no longer blink out and come back as the window opens.
- Turning a page in an EPUB takes Disce about half the work it did. The page starts moving a little sooner and slides
  more evenly.
- Widening the Show Me pane makes everything in it larger: the words, the drawing and the buttons grow together, up to
  60% at its widest, and what you're reading stays in place as you drag. At its usual width it looks as it did.
- Ask answers a plain question about twice as fast, as the model thinks less for it. Go Deeper keeps its longer
  thinking, which its answers need.
- Practice writes the next question while you answer this one, and opens on one that's ready when it can, so you seldom
  wait for “Thinking of a question…”. Close Practice before answering and the same question is there when you return.
- Practice opens your highlights, and a book's boxed ideas, with a real question that aims at what you asked or noted
  there, and keeps the book's words back until you've answered. Before, it showed the highlight itself, even a figure's
  caption, over the same line each time. Without a key it still does.
- Those questions come in three kinds: find what's wrong with a claim, say what would happen and why, or see what one
  change does to the last question's situation. New cases sometimes ask what a mistaken claim misses, too, and an idea
  about cause and effect asks what happens, and why.
- A note's mark grows into the margin as you type the note's first letter, instead of snapping in.
- In Ask, the ribbon fills when you choose Keep as Note, and the card's buttons give a little as you press them.
- Show Me on one of the book's own figures walks you through the idea it's there to teach, step by step with real
  values, instead of redrawing the figure; its question can't be answered by looking at the book's picture.
- A figure you ask for with Show Me comes in about a minute, not three: the quick model draws it. Figures drawn ahead
  of your reading still come from the careful one.
- With Claude, Show Me costs a little less when it draws several figures: Claude keeps Disce's drawing instructions, for an
  hour while drawing ahead of you and five minutes for figures you ask for, instead of charging full price for them each
  time. Usage counts the saving.
- Show Me tries again by itself when the connection drops, and goes on when you come back to the book. Before, one
  drop stopped it until you reached another section. Settings says what went wrong and has Try Again.

### Removed
- Show Me no longer draws figures on its own as you read, and its switch in Settings is gone. Figures are drawn only
  when you ask: select words, right-click a figure, take up Ask's offer, or choose Show Me for a section. That is what
  keeps a month of reading to about $11 instead of $17 to $29. Figures it already drew stay where they are.

### Fixed
- Settings says a refused or spent API key plainly ("This key wasn't accepted…") instead of Anthropic's
  "invalid x-api-key".
- A drag that caught only the space under a chapter heading no longer leaves a blue bar there.
- Rows in the sidebar's Contents, Highlights and search results light up under the pointer, so you can see which
  one a click will open.
- A Show Me figure no longer shakes in its pane when your Mac shows full scroll bars, as it does with a mouse attached.
- A PDF's contents no longer show a blank row for an outline entry with no title.
- Search finds the word you typed, not every word that starts like it: "going" found "good" and "gopher". A word
  half typed, such as "goi", finds the words it starts, where it found nothing.
- Back (⌘[) after a link in a PDF, such as a section number or a citation, returns to the page the link was on. It
  went back past it, to wherever you were before your last jump.
- Switching to Scroll on a chapter's first page shows the chapter from its top. Its heading sat cut off under the
  toolbar.
- A note's marker that an EPUB 3 book tags but doesn't raise, such as a bare "4" after a word, shows in the link
  colour, as other markers do, and takes a click a little around it. It read as part of the word and was hard to hit.
- After a link to another place in the same chapter, the page turns again and Back returns. The page seemed stuck:
  arrows and Back did nothing until you went to another chapter.
- Closing a book's window gives back the memory it used. The last book closed stayed in memory, a PDF's pages and
  all, until you opened another: over 100 MB for a long PDF.
- ⌘V over words you selected starts a question with what you copied, as typing does. It did nothing.
- Ask speaks to you. Asked something again, it could answer about you instead ("He asked this before, so…"); it now
  just answers from another side.
- In a PDF, a drag that starts on a figure no longer selects the rest of the page and opens Ask over it. A press on a
  figure is the figure's, as in a book: a click opens it large, and a drag selects nothing.
- The buttons under Ask and its empty field are easier to read: the book's line beneath them no longer shows through
  the field or peeks out between the buttons, plainest on a dark page.
- Show Me on a whole paragraph, picked by clicking it three times, puts its play button after the paragraph's last
  word. The button went into the gap after the paragraph, where it often didn't show at all.
- A click on the page away from the Ask box beside words you selected puts the box and the selection away. The box
  stayed, and while it showed no click on the page did anything.
- A Project Gutenberg book ends where its story does: turning past its last page, or scrolling to its last words,
  says it's the end and can finish it, and the next turn goes on into Project Gutenberg's license. The book's end was
  the license's last page, which few readers reach.
- A Show Me button in a PDF's margin opens its figure wherever on the page it sits. On a zoomed page, a click on its
  middle did nothing until the page was scrolled to some other height.
- In Scroll, the book's last chapter no longer ends with a Next Chapter button that the end of the book notice covered.
  Scrolling down to its last words shows that notice.
- A highlight over an equation in a PDF covers all of it as one even block. A fraction's highlight was thinner than the
  selection and left its bottom part out, and in some papers shrank to a hairline.
- Formulas in a web page saved as a PDF from Chrome are part of what you select, highlight, copy or ask about, and of
  what Practice, Show Me and search read. "The weights w that make the loss L(w) small" lost both its formulas.
- Skimming or jumping to a book's last page no longer marks it finished. Disce marks it when you get to the end having
  really read at least three quarters of it, not counting notes, references and the index. Otherwise the end offers
  Mark as Finished, and the book stays with those you're reading.
- Exponents and subscripts in a PDF keep their raise: words you select, quote or ask about read "10^{−5}" and "β_1",
  where they read "10−5" and "β1", and Ask took them for ten minus five.
- After Remove Highlight in a highlight's card, words where the card had been can be selected again. The menu over them
  never came up.
- With the Aa menu open over a Show Me figure, Esc closes the menu first, not the figure behind it.
- A Show Me mark beside a PDF's text moves with the page as it scrolls. Before, it trailed a line or more behind and
  caught up when the page stopped.
- A bookmark made on a spread whose right-hand page starts the chapter you went to marks that chapter, with its first
  words in the sidebar. Before, it marked the facing page and showed the words of the section before.
- A chapter that starts on the right-hand page of a spread stays the place once you go to it: Contents marks it, and the
  book reopens on it. Before, the facing page was saved, so switching to Single showed the end of the section before.
- Changing theme or layout, or turning on the Mac's Dark Mode, fades the whole window to the new look in one motion,
  sidebar included, as Books does. Before, the sidebar and margins changed first and a PDF's pages a moment later, so
  a sepia page could sit in a black window.
- Words highlighted over a formula, such as SICP's "n²", are saved on their line as "n^2", not a letter or digit
  a line, in the card, the sidebar, Ask and Practice.
- The "Answer what you missed" offer steps aside while a highlight's card is open, and comes back when it closes. It
  sat over Ask's question field.
- Practise This Chapter opens at once on a chapter whose questions are written. It waited until the questions being
  written for the chapters ahead were done, which in SICP took minutes.
- Chapters a book numbers with a space alone, such as SICP's "1 Building Abstractions with Procedures", count as
  chapters: Contents shows their numbers, and reading one to its end brings its check. None of SICP's ever did.
- A link to a figure, such as one in SICP's List of Figures, shows the picture, not only its caption with the picture
  above the screen. In Scroll, a change of theme or size, or a picture loading, no longer moves the page.
- Opening a book no longer counts the section before as read to its end. In SICP, each reopen at the top of a file did,
  which could bring up a check on a section you hadn't just finished.
- A highlight's row in the sidebar keeps to its paragraph. One in a section's first sentence began with the section's
  heading run into it, as "1.1.1Expressions One easy way".
- A book in Scroll reopens on the first line of the page you left, when that was the top of a chapter. SICP reopened
  on the line below.
- Contents marks the section you're reading when a file opens on it, as each of SICP's does. It marked the section
  before, such as List of Exercises while you read the List of Figures.
- At the end of Practice, each idea counts toward the chapter it's in. In a book that keeps several chapters in one
  file, such as SICP, they all went to the file's last one, as "1.1.8" for an idea from 1.1.
- A table too wide for its page, such as SICP's list of figures, is drawn smaller to fit instead of being cut off at the
  page's edge with an empty page after it, and a long table no longer leaves its heading alone at a page's foot.
- A highlight on a drawing in books like SICP no longer starts its sidebar row with "SVG", the drawing's fallback text.
- Practice no longer counts an answer that says what happens without why as having the idea. Its questions about an idea
  now read your answer against the book's whole paragraph, not only the sentence it shows you, which often names the
  idea without its reason. Ideas Disce found before this get their paragraph the next time you read their chapter.
- In Practice, Simpler Case and Explain It step aside while the tutor reads your answer. Clicking one then brought up
  two replies at once.
- When Show Me stops, the page's foot says why for its full few seconds each time. The notice often vanished as soon
  as it appeared.
- When Practice's tutor names the idea in your answer and the book's words come up, the book's sentence shows once
  instead of twice.
- A follow-up question in Ask now rises to the top of the card with its answer under it. Before, it stayed near the
  foot, and only the answer's first lines showed until you scrolled.
- Asking about words no longer changes the colour your next highlight or note gets. Before, after one Ask every new
  note came out a blue Question, and Practice left it out until the next day.
- Contents opens a section on its own page in books that mark it just before its heading, such as *Structure and
  Interpretation of Computer Programs*. It opened the start of the chapter's file instead.
- Search works in a book as soon as you add it. In a book opened as it was added, it could find nothing until you
  opened the book again.
- A drawing wider than its column shrinks to fit. In Two Pages it ran on over the next page's words.
- A book's drawings show on a dark page. Their black lines were almost lost against it.
- In a PDF whose text runs words together, such as Llama 2's, Ask no longer turns down its own answer as not from the
  book and says "Couldn't answer this from the book just now". Practice's questions and grades on such books pass the
  same check.
- A long name in a Show Me answer, such as a function's, breaks onto the next line instead of running off the pane.
- When Ask can't reach Anthropic, it says so, such as "Disce couldn't reach the model's provider", where it said it
  couldn't answer from the book. A connection that drops or won't open is tried once more by itself before Ask gives up.
- Double-clicking a book's cover in the Library no longer selects a word in the book as it opens. The cover opens on
  one click, and the second click landed on the page.
- Ask's offer to show an idea keeps a name or acronym it starts with as written, such as TCP, where it lowercased its
  first letter.
- When Practice can't write more questions because the API key is missing or refused, it offers Open Settings beside
  Back to the Book, as Ask and Show Me do, instead of leaving you to find Settings yourself.
- Practice says Done for today once you've flagged every question a book had. It said Nothing to practise yet, as if
  you hadn't read the book.
- ⌘− on a PDF that already fits the window leaves it there. It shrank the pages to a small square in the middle of
  the window, and ⌘+ and ⌘− after that zoomed from the wrong size.
- A chapter heading no longer sits alone at the foot of a page with its chapter starting over the page; it moves over
  with the chapter's first lines.
- A highlight over a paragraph break, such as a chapter's last line and the next one's heading, lists a paragraph a
  line in the sidebar and its card, without the empty lines that pushed its words out of the card.
- A chapter heading no longer breaks over two pages, so its Contents row opens on the chapter's first page, not
  the end of the one before.
- Contents in Project Gutenberg's illustrated books names each chapter, such as CHAPTER III., not the caption of the
  picture before it.
- A PDF highlight that runs on over a page leaves out the page's number. The number at the page's foot was marked and
  quoted with the words.
- A bookmark on a page that opens with its chapter's heading lists the words after it in the sidebar, not the heading
  twice.
- View › Contents and Highlights & Bookmarks open the sidebar when it is hidden, as in a narrow window. They switched it
  out of sight and seemed to do nothing.
- A highlight over tightly set lines in a PDF stays on its own words. Its first line reached up over the line above,
  and a brighter stripe showed where its lines met.
- The Library scrolls its last row of books clear of the cards at its foot. Under them, those books couldn't be reached.
- In Scroll, Space and Page Up/Down scroll the book after a click in Contents, instead of doing nothing.
- In a book, View › Show Sidebar says Hide Sidebar while the sidebar is open, in a window and in full screen. It said
  Show Sidebar either way.
- Two highlights of the same colour made close together each get their full notice at the foot of the page. The second
  one's used to vanish with the first's, or not show at all.
- Ask's send button stays grey while an answer is on its way. It used to light up as you typed and then do nothing.
- In a PDF whose contents leave out the section numbers its pages print, a section that starts partway down a page
  has its own text again. Show Me This Section on one said it couldn't draw it, and its ideas were filed under the
  next section.
- Ask or a note on words that run across both pages of a spread opens whole at the foot of the page, with room to
  type. Before, it ran off the bottom of the window, its question field out of reach.
- A book renamed with a name pasted across lines keeps all of it on one line, instead of showing only the first line.
- A PDF with no table of contents says so in the sidebar, with ⌘F to find a page or passage, instead of leaving it blank.
- A PDF locked with a password says so when you add it, instead of claiming it's scanned pages with no text.
- Opening several files Disce can't read names every one of them, on a card at the foot of the library. Before, an
  alert named only the first, and its OK cleared the others unseen.
- In a PDF, Shift-Down no longer quits Disce, and Shift-Right grows the selection a word at a time. Shift-Up and
  Shift-Down move a line every time, through short lines, gaps and headings, where they used to stop or skip lines. In
  Scroll they carry on to the next page, and the page follows; they also work after you've scrolled away from the bar.
- The bar over selected words stays put while Shift and the arrow keys change the selection, instead of flickering at
  every key.
- Practice no longer says Done for today after two or three questions while ideas you've read are still unasked, which
  happened most on days you missed a few. Each time you start it, up to six new ideas come up.
- Shift and an arrow key grow or shrink the words you've selected, in books and PDFs, instead of turning the page.
- A chapter chosen from Contents that starts partway down a page no longer says "Last page in chapter" at the foot; it counts its own pages.
- What you saved for later is offered when you read past a chapter, even when the next page opens in the following chapter's subsections, and names the chapter you finished.
- Back (⌘[) over Practice or what you saved now takes you back to the page, instead of moving the hidden page underneath; Add Bookmark (⌘D) waits until the page is showing.

### Security
- A book can no longer run code of its own. A script inside an EPUB ran as its page opened and could reach the
  internet; now only Disce's own code runs on the page. A book's interactive parts stay still.
- Opening a book's page no longer contacts any website. A book could load pictures, fonts and media from a server, which
  told it when you were reading, or swap the page for a website. A picture a book keeps online now stays blank; links
  you click still open in your browser.
- A damaged or hostile EPUB can no longer make Disce set aside gigabytes of memory by lying about the size of a file
  in it.
- A link in a book or PDF opens only a web page or an email. A link of another kind could open System Settings, an
  app or a file on your Mac, or connect to someone's server, with one click.
- A Show Me figure can no longer leave its own page or reach a server at all. Its script could open a website, or
  have your Mac look up one by name, telling it what you were reading and when.

## [0.4] - 2026-12-22

### Added
- Save for Later, when you right-click words or open their More menu, keeps something you'd like to look into without
  opening anything or marking the page. When you finish a section, Disce offers what you saved: pick one, say your
  guess, then dig for ten minutes with your page kept. What you found becomes a note on those words.
- Show Me on what you choose: right-click selected words, a highlight or one of the book's own figures, and Disce
  draws it in motion while you read on, whether or not Show Me is on in Settings. It uses the section around a few
  words to make sense of them, and says so when there is nothing to draw.
- Show Me This Section, on a section in Contents, draws that section's figures and no others.
- Practise This Chapter, on a chapter or section in Contents, asks about what you've read there whenever you like,
  and Ask Me More goes on when the day's practice is done. Ideas you've had before come back as new cases, aimed at
  what you asked and noted while reading.
- A highlight can sit inside another of a different colour, such as the key ideas inside a question. Each keeps its
  own colour and note, and the sidebar lists the inner ones under the outer.
- Say what you understood in Ask, in your own words, and it tells you what you have right and what you missed, with
  the book's words. Keep as Note adds your words to the highlight's note.
- A new test build waits in a card at the foot of the library, with Update and Later, instead of a window in
  front of what you're reading.
- Books on the turning shelf look like books: as one turns away it shows its page edges or its spine, light
  slides across its cover, and its shadow falls the way it turns.
- Show Answer on a question you haven't tried is held for a moment, not clicked, so seeing the answer is a choice
  made after trying. The button fills as you hold it; a click says why, and ⌘Return pressed twice still shows it.
- Read It Again says what to read for under each missed question: what your answer left out, or the claim of yours
  the book says otherwise.
- The tutor's explanations and answers link the page they rest on. Resting the pointer on it shows the book's words;
  clicking opens the page.
- Settings says where Show Me stands in each book, one line under its switch. Clicking a book shows its planned ideas
  in reading order, ready, waiting, being written (with how long) or failed, and what its requests cost.
- Usage, a page in Settings, shows what the models have cost today, this week, this month or in all: the requests,
  the tokens sent and received, and which jobs and models they went on, dearest first.
- The Settings window stays within the screen's height and scrolls when there is more.
- Remove from Library can be undone, with ⌘Z or the Undo card that shows for a few seconds, until Disce quits.
- A tester page's Open in Disce link fills in the invite, so there's no link to paste.
- Problem reports. The first time Disce opens, it asks whether it may send a report when something goes
  wrong, including problems you might not notice, such as a highlight it can't find on its page. Reports say what
  went wrong and where, never your books, highlights, notes or answers. Change it any time in Settings, and see
  PRIVACY.md for exactly what's sent.

### Fixed
- Web addresses and code in a book are no longer hyphenated at a line's end, which changed what they said.
- Books and the library no longer merge into tabs, where the tab bar covered the top of the page and the title sat over the tabs.
- A PDF in Sepia or Night no longer sits between grey bands above and below its pages; the theme's paper runs to the window's edges.
- Go Deeper in Ask goes under the last answer, to why it is so, instead of saying the passage again. What the book
  leaves out is given beside it, marked as general knowledge.
- An Ask answer that fails has Try Again.
- A Settings search that finds nothing says No Results instead of leaving the sidebar blank.
- Turning a page in some PDFs, such as Inference Engineering, no longer slides the words in too low and to the left,
  then jumps them into place.
- Ask never stops taking questions. After three answers its field turned into a note, so the next thing you sent
  closed the card and went to the highlight's note. Now everything you send stays in the conversation.
- Scrolling over an Ask or note card in Scroll no longer moves the page and closes the card.
- An Ask card that opens above its words stops below the title bar, instead of losing its first lines under it.
- A clicked row in Contents, Highlights & Bookmarks or search results stays grey, with its words readable, instead
  of filling with coral.
- Switching a book from pages to Scroll no longer marks it finished and puts it under Finished in the library.
- Words chosen from the end of one line into the next get their menu above them, not on top of their first line.
- A book in Scroll reopens where you left it, instead of a line further back each time.
- A click on a note card's blank space, such as the gap above its buttons, no longer closes the card.
- Switching a PDF to Scroll keeps you on the page you were on, instead of a screen back at the foot of the page
  before.
- A PDF in a dark theme no longer flashes white pages as you scroll, open it, change the layout, resize or zoom.
- A PDF read in Scroll opens at the top of the page you were on, instead of a screen back at the foot of the page
  before.
- Rename Book's Rename button waits for a name, instead of closing on a blank one and keeping the old name.
- Ask says why it can't answer when the API key is the trouble, such as a key for another account, and links to
  Settings, instead of "Couldn't answer this from the book just now."
- On the pages before a file's first chapter, such as a book's title page, Contents no longer marks the last
  chapter of that file.
- Adding a book again just after removing it brings it back where you were reading. Undo then put a second copy
  of it on the shelf.
- Opening practice no longer lays the book out again behind it, so its lines break where they did when you come
  back.
- A book reopens on the page you left it at, and stays on it when its window is resized or practice opens over
  it. It slipped back a page each time.
- Removing a highlight while you practise takes its card out of the session. Practice still asked about it.
- Closing a search brings Contents back at the chapter you're reading. It came back at the top of the book.
- A PDF zoomed in fades out under the window's title and buttons as it scrolls, as a book in Scroll does. Its words
  ran on behind them.
- A book's long title in the window's title bar stops short of the search, bookmark and Aa buttons. Its end ran
  under them.
- Adding several files that can't be opened at once lists each by name with its reason. Only one reason showed,
  for one of them, without saying which.
- A right first answer in practice gets its "Are you sure?" every time it's due, instead of now and then going
  straight to the book's words.
- Practice no longer quits Disce after you've paged backwards in a PDF, as "Recall where you left off" could.
- Check for Updates… finds a new test build the first time you ask. It could say Disce was up to date until you
  asked again.
- Right-click any figure to ask about it, highlight it or add a note: one with no caption, one that is a link, and
  one opened large too. Many offered only Copy Image, or no menu. A figure with no caption is framed in its
  highlight's colour.

### Changed
- Settings has a sidebar of pages (Models, Practice, Show Me, Usage, Privacy) with a search field at its top. It floats the
  full height of the window, around the window buttons, as in System Settings, and Back and Forward go through the
  pages you've looked at.
- Cards, buttons and rows share one set of corners: buttons and labels are fully rounded, and what sits inside a
  card follows its curve.
- Disce looks for a new test build every hour instead of once a day, so it offers one soon after it's out.
- Settings says less: a short line under each setting, for what it costs or what it sends.
- On first launch, the invite and problem reports questions wait in cards at the foot of the library instead of
  sheets that block it, so the shelf stays usable until you answer.

## [0.3] - 2026-12-20

### Added
- Right-click a highlight in the sidebar's list to remove it, as bookmarks there already could be.
- Rename… in a book's menu (⋯ or right-click) changes the title the library and the reader show.
- Moving the pointer over a page brings out arrows at its sides that turn it, as in Books, and its foot adds the
  book's length ("12 of 213") and how many pages are left in the chapter. Two pages side by side each show their
  own printed page number.
- A magnifier in the toolbar opens Find in Book, which only ⌘F opened before.
- A slider along the foot of a book's page moves through the whole book, as in Books. It comes out with the arrows
  while the pointer moves; dragging it names the chapter and page you'd land on, and letting go opens it. Back
  returns to where you were.
- Disce updates itself: it checks for a new version once a day, shows what changed, and installs it on request.
  Disce › Check for Updates… asks now. Updates are signed, and only the changed parts are downloaded.
- Ask reads back through what you've read: a question about this page can draw on an earlier chapter, and the
  answer says which one and links to it. When a later chapter takes the question up, the answer points there
  ("Comes back in…") without saying what it says.
- Read It Again: missing two questions in a row in a chapter sends you back to the book with the questions you
  missed. Once you've reread their passages, the page's foot offers them again, and the rest of the chapter opens.
- Show Me, in any book: turn it on in Settings (⌘,), and as you read, Disce writes a figure you can
  work for the mechanism each section is about, about a quarter of an hour of reading ahead of you and pitched at
  how your answers have gone.
  A coral mark eases in beside the passage, and opens the figure in a pane on the right that folds the sidebar away.
  Each figure asks what happens, never for a sum, in a few plain words, and its names stay clear of what they name.
- Disce can use models through OpenRouter as well as Anthropic: in Settings, pick OpenRouter, add its key, and
  choose a quick model (Ask, the tutor, the grader) and a careful one (Show Me and questions written ahead) from
  OpenRouter's own list, searchable and priced, or keep the Claude models it starts with. The list holds only
  models that keep nothing you send and can fill in Disce's forms. Both keys stay saved, so switching back to
  Anthropic is one choice.
- Settings takes effect as you change it, with no Save button, and checks each change at once: a key with both
  models, a model as you pick it. A row that fails says why, such as a spent usage limit.
- Show Me says when it stops: a note at the page's foot gives the reason, such as a key out of credit, with a
  link to Settings, and Settings keeps the time and reason under the Show Me switch. Fixing the key starts it again.
- Testers get each new test build as an update: on first launch Disce asks for the link from their invite, and
  from then on offers every build with what's new in it. Disce › Check for Updates… asks for the link until it has
  one.
- Right-click a figure to highlight it, add a note, ask about it, or copy its picture, in EPUBs and PDFs. The
  highlight lies on the figure's caption and is listed with your others; Ask looks at the figure itself.
- Right-click inside a code listing to take the whole listing: highlight it, ask about it or copy it in one go.
  Ask reads code with its lines and indents as the book prints them.
- Code selected in a PDF keeps its lines and indents, so copying it or asking about it gets the code as printed,
  not one run-on line.
- After the tutor explains an idea, it asks about one new case where that idea decides what happens, so you use it
  straight away. It used to ask you to say the explanation back. Your answer there shows whether the explanation
  landed, and doesn't count toward how well you know the idea: only your first answer does.
- Once you use a cause-and-effect idea rightly on new cases, practice asks what-ifs about it: a situation, what
  happened, and whether it would still have happened had one thing been different. Only an answer with its why
  counts. The what-ifs take turns: one changes something the idea depends on, the next something it seems to depend
  on but doesn't. Answering one of each on different days means you know the idea well enough to teach it.
- A chapter's check ends on a case the chapter doesn't give, where two of its ideas are at work together. Say what
  happens and why; the answer is read for both ideas and how one bears on the other, and then the two are shown in the
  book's words. Skip passes it by, and it doesn't count toward how well you know either idea.
- Done for today lists your chapters' connecting cases under Two ideas together, newest first: each chapter, the two
  ideas its case took, and how your answer went, with a count like After a miss. Click one to see the case, what
  you wrote, and what was missing.
- One miss in five, chosen by chance, goes straight to the book's words with no tutor, and the card says why. After a
  miss, on the practice screen, lists these apart as "No tutor, by chance", so you can see whether the ideas the tutor
  worked through with you come back more often than ideas you only read.

### Changed
- A highlight with a note shows a mark in the margin beside its first line, as in Books, where it's easy to spot;
  clicking the mark opens the note. It used to be a small dot on the first word, in the highlight's own colour.
- Turning the pages of a PDF takes a tenth of the work it did, and a book open for a while holds about half the
  memory. macOS was reading every page you reached as if it were a scan, for text and form fields Disce never uses.
- A book's window is titled with the book, not the chapter, so the Window menu and Mission Control name the books
  you have open.
- After a jump, Back sits at the page's foot with the page it returns to ("↺ 35"), always in view, as in Books.
  It was in the toolbar, out of sight while you read.
- The highlights list reads as Books' does: each highlight sits in its sentence, with only the highlighted words
  coloured, and a long passage runs to ten lines instead of stopping at three. Your note is in bold beneath it.
- The themes in Aa are named tiles, as in Books: each shows "Aa" in its own page and ink, in the font you've chosen,
  with its name under it.
- Highlighting looks and works more like Books. Each meaning has one soft colour in menus, notes and practice,
  and highlights on the page have rounded lines. A highlight with a note gets a small round
  mark where it starts, and clicking the mark opens the note. The list shows each passage as it looks on the page,
  with its page number, its note and its meaning. The right-click menu starts with the four colours: the current one
  is checked, and pointing at one shows its name. Edit › Highlight names each meaning, and ⌃⌘H repeats the last one
  you used. The bar over selected words is smaller, with plain colour dots, and it no longer covers the title bar
  above a PDF page's first line. Esc closes an open note.
- An idea fills its chapter's bar only once you've shown it on your own on two different days, one answer after
  the other. A single right answer, often minutes after reading the passage, no longer counts. Two answers in the
  book's terms bring the new cases, and two new cases worked rightly count the idea as applied. An answer that falls
  short in between starts the count again.
- Explain It is there at every tutor question, not only after two answers that fell short. Being told doesn't count
  toward how well you know the idea.
- A cause-and-effect idea is first asked as a prediction: if one thing changes, what happens? It is no longer asked
  why something happened, which the book's words answer from memory. A definition or a convention is asked how it
  works or what it is for, and doesn't go on to what-ifs. Ideas written before this keep their questions.
- The check at a chapter's end comes for any chapter Disce has questions on, not only chapters with boxed principles
  or your Key Ideas, once you've really read most of it.
- An empty Highlights & Bookmarks list is quieter: a faint highlighter, one line on how to highlight, and ⌘D shown
  as a key for bookmarking the page, in place of the large title.
- Time spent in practice no longer counts as reading the page beneath it.
- Show Me figures look like an Apple app's. The drawing sits on a rounded card with its caption and slider, and
  its parts are drawn in soft tones without dark outlines. The live number is large with its unit small beside
  it, the answers are one grouped list with Mac radio buttons, and a green tick or a light bulb leads the verdict.
- Show Me figures that Disce writes say the value a question starts from before asking about a change to it, draw
  only the connections the book describes, keep a caption and the drawing on the same moment, write small counts
  as words, and name the book's idea in their lesson without its formulas.
- Show Me leaves out sections that tour several things side by side, or only name an idea another section
  explains. When a section builds through several demonstrations to one point, its figure shows that point.
- Practice no longer asks about PDF pages you went through faster than anyone reads. It says which pages wait
  until you've read them, and Read Them takes you to the first.
- A Show Me mark sits where the book finishes explaining what its figure shows, so you meet it once you've read
  what the figure asks about. It used to sit beside the sentence that starts the explanation, where it seemed to
  be about what you had just read. A figure written before moves to the end of its section as you read near it.
- The Show Me pane slides in with its figure already drawn, in one motion with the sidebar folding away, and
  leaves the same way as the sidebar comes back. It used to slide in blank and fill a second later.
- Disce sends nothing to a model while you only read unless you turn it on in Settings: practice questions written
  as you read now have a switch of their own, off at first, beside Show Me's. They used to be written for every
  book you opened once a key was saved, one request to the careful model per section. Questions already written
  stay in practice.
- An X at the top right closes the Show Me pane, in place of a sidebar button that looked as if it opened one. It
  stays in view while the pane is open, with the window's other buttons, instead of fading until the pointer
  reaches the top.
- A Show Me figure's question and the book's sentence it quotes are a size smaller, 16 points beside 14-point words
  and a 22-point title, so the pane reads quieter than the page beside it.
- The library's turning shelf holds the ten books you read last. The rest of what you're reading stands on a Still
  Reading shelf below it, and one you open from there comes round to the front. The shelf used to take every book
  you were reading and grow its front cover with each one, until at sixty it filled the window.
- A highlight's note shows whole, in as many lines as there's room for beside the passage, where it used to stop
  after six lines with no sign of the rest.
- The end of practice gives a best day of two hours or more in hours, such as "14 h", not "840 min".

### Fixed
- ⌘+ and ⌘− make a book's type bigger and smaller (or zoom a PDF) whenever you're reading, from View › Bigger and
  Smaller. They only worked while Aa was open, and ⌘= did nothing.
- Words highlighted from inside a quotation show in practice with one closing quotation mark, not two or three.
- A practice card from a book that keeps many chapters in one file, as Project Gutenberg's do, names the chapter
  its words are in. It named the file's last chapter, such as CHAPTER X. for a line from Chapter I.
- Edit › Undo (⌘Z) brings back a highlight you removed, also after the Highlight Removed notice has gone.
- A PDF's cover in the library is the page as the reader shows it, without what its crop box leaves out, such as
  arXiv's stamp down the side.
- Selecting or clicking a highlight that runs from the foot of one page onto the next, side by side, puts its bar
  and card beside the words you clicked. They opened below the window, where the bar took no clicks and the card's
  note and buttons were out of sight.
- A picture an EPUB sizes for a wide screen, such as the illustrations in Project Gutenberg's books, fits its page
  with its whole caption. It ran on over the next page's words.
- Note on words you hadn't highlighted, then closing it without writing anything, leaves the words as they were.
  Before, it kept a highlight with no note, which you hadn't asked for.
- Highlights in some PDFs, such as Inference Engineering, sit on their words. On pages that don't start at the
  page's corner they were drawn up and to the right, often over blank space, where clicking them did nothing.
- A PDF highlight appears as soon as you make it and goes as soon as you remove it. Before, it could stay
  invisible, or stay drawn after removing, until the page was drawn again.
- Closing a book's window gives back the memory it used. Before, every book you had closed stayed in memory
  until you quit Disce, about 60 MB each.
- A PDF added before Disce set aside meaningless titles, such as "true", takes its file's name, as in Books, when
  you add the file again.
- Justified text no longer opens wide gaps between words. Disce now tells each page the book's language, so long
  words break at line ends as they do in Books.
- The bar over selected words no longer shows the line beneath it, bent by the glass, behind its labels.
- In full screen, the bar that slides down from the top names the book, on a frosted background, as in Books;
  it had no title, and the page's words showed through behind its buttons. Scrolling in full screen uses the
  whole screen, without a blank band across the top.
- A note opens ready to type: the cursor waits at the end of what you've written, as in Books. Typing used to
  reach the page instead, where it could turn to another chapter.
- Turning a page no longer slows down the longer you use Disce. Once a chapter in a book had been set aside for
  Read It Again, every page turn there read back all your reading of the book and every practice answer you'd
  given, from then on. Disce now keeps what Read It Again needs as you read, and checks it without going back.
- "Answer what you missed" at the page's foot always opens on the questions it offers. Reread a passage, page on
  quickly, then take the offer, and practice used to count the whole stretch as skimmed and send you back again.
- A question asked again after rereading no longer sends you back to the book a second time when Disce can't read
  your answers, with no key, offline, or with a key out of credit, and you miss it twice in one practice.
- Two books with a question at the same place no longer share how well you know it. Answering one counted for the
  other, and could take a question you'd missed off the list to ask again.
- Picking a quick model on OpenRouter that thinks at length, such as Gemini 4 Neon, no longer leaves practice
  without a tutor. Its thinking used up the room for each reply, so grades came back cut off and you only got the
  book's words. Disce now asks such a model to think briefly while you wait. A model picked earlier is set right
  the next time Settings opens.
- In a two-column PDF, a Show Me mark beside the right column sits in the right margin, not on the left column's
  words.
- Show Me starts writing as soon as a book opens on its cover, not only after the first page turn.
- A name or number on a Show Me figure moves off the curves and axes it used to sit across, and Disce sends a
  figure back to be rewritten when there's no clear spot for one.
- A Show Me figure for a long section is no longer thrown away when it needs its one rewrite: the rewrite used to
  be refused as too long.
- A book that keeps several chapters in one file, as Project Gutenberg's do, is read chapter by chapter: search
  groups its results under the right chapter, and Ask, practice and Show Me work on one chapter at a time, where
  everything used to fall under its first heading.
- A paper from a conference's proceedings shows the page numbers printed on it (Firecracker's run from 419) in
  Contents, search and Show Me, including a PDF that leaves its own page labels empty.
- Closing a book now gives back the memory it used, and Show Me stops requesting more figures for it.
- Turning a page, by swipe, key or click, moves the Contents marker while the new page slides in, not a moment
  after it has stopped.
- Swiping the library's shelf reaches every book you're reading, including one that joined the shelf after the
  library opened.
- When a book on the library's shelf is finished or removed, the others close up at once on the shelf's own
  spring, in place of a gap; the book you just opened turns to the front. The shelf no longer stalls while it
  redraws its covers.
- The library's shelf turns round its band at every speed instead of sliding covers across it, leaves your fingers
  at the speed you threw it, and stops where it is when you catch it mid-turn, with a swipe, a drag, or just
  fingers set on the trackpad. A book's window opened over the shelf no longer has its swipes turn the shelf.
- After the Mac switches to Dark Mode or the theme changes, turning a PDF page slides in the page in the new
  colours, in place of a light page that turned dark once it landed. This holds in every open PDF, not only the
  first to notice the change, and two PDFs open in different themes, such as one on Paper and one on Night, each
  keep their own: a page turn in one used to draw its pages in the other's colours.
- Turning onto the last page of a PDF with an odd number of pages, in the two-page layout, no longer quits Disce.
- In Dark Mode, a book's shaded boxes, such as Thinking in Systems' "Think About This", lose their light fill
  and keep a faint outline, so their words are readable. Light themes keep the book's own shading.
- In a running Show Me figure, a caption shows only while the run pauses on its moment and clears when the
  figure moves on, so it never names a number the drawing has already passed.
- A PDF section starts at its own heading, not at the top of its page, so Ask, practice and Show Me see what it
  says. In Inference Engineering, 1.4.1 Latency Percentiles held one sentence and its explanation fell under 1.4.2.
- Show Me no longer drops an idea because the PDF splits a word, such as "fi ne-tune" for "fine-tune".
- Read It Again sends you back to a chapter only after two misses in that chapter. A miss in one chapter and then
  one in another used to send you back to the second after its first miss.
- With the sidebar hidden, a long section title stops short of the window's buttons instead of running under
  them. Opening Show Me, which hides the sidebar, always showed it.
- A bookmark whose page opens on the second half of a hyphenated word lists the page's first words from the next
  whole word, not "ence as the service…".
- Holding the pointer over a book's title in the library shows it in full when the shelf cuts it short.
- With ten books in progress, the library's shelf no longer shows the last of them to the left of the first,
  where the shelf doesn't turn.
- A reply to the tutor that reasons and then ends on "idk" or "not sure" is read as your answer. The tutor used
  to take any such reply as being lost and turn to a familiar case without reading the guess in it.
- The tutor's questions no longer hand you the step they ask for. It used to slip the answer in as a "what if…"
  ("what if she took longer?"), write it into a familiar case ("you want it back down"), or ask you to explain a
  fact that was the answer itself. Now it asks what happens, or why, about what you said.
- After a familiar case, the tutor works from your answer to it. A question you ask there, such as how the case
  bears on the book, gets answered before anything is explained, and an explanation starts from what you said in
  the case, where it used to start from your first answer and leave the case unused.
- The tutor no longer asks you what the book says, which you don't have in front of you in practice: after
  answering your question it asks what happens, or why, in your own words.
- When you have the idea but ask something, doubt it, or wonder about another possibility, the tutor settles that
  before giving the book's word: from your own words when they already answer it, otherwise from the book, or it
  says the book doesn't say. It used to skip a possibility you raised, or answer with what the book never said.
- The tutor sees when you've got the idea in your own words and gives you the book's word, where it used to ask
  again. It now reads your replies together, so a reason in your second reply joins what you said in the first.
  It no longer holds you to repeating what the question already said, or to tying a familiar case back to the
  book. A passing doubt such as "only when it's way off?" no longer counts against you.

## [0.2] - 2026-12-11

### Added
- Disce › Settings (⌘,) takes your own Anthropic key and keeps it in the Mac's Keychain. Asking without a key
  says so, and opens Settings.
- `scripts/release.sh` builds a DMG to share, with no key inside; with a Developer ID it also notarises it.
- Ask conversations are kept with each highlight and are there when you come back.
- The Aa menu themes PDFs (Paper, Sepia, Night) and its size buttons zoom them; font choices are greyed out for PDFs.
- Highlight (⌃⌘H) and Add Note (⌃⌘N) in the Edit menu, using the colour you used last.
- A PDF's figures and drawings open large on a click, with their caption, as an EPUB's do.
- Mark a book finished from the ⋯ menu under its cover, or by turning past its last page.
- Flag a tutor message for what it did wrong: gave the idea away, ignored you, helped too soon, or kept asking.
- "Kept in the note" shows at the page's foot when an Ask answer is saved to the note.

### Changed
- Highlights take Apple Books' colours for each theme, and appear, change and disappear instantly.
- Highlights that overlap merge into one, keeping the older one's notes and conversation.
- The tutor goes by your progress, answers only what you still claim, and explains a familiar case you got wrong.
- The reading grid and buttons use the icon's coral; the streak is gone from the reading figures.
- Disce builds in Swift 6.

### Fixed
- In scroll layout, a click no longer makes a highlight, and tapping a highlight opens its card instead of scrolling.
- Clicking beside the page no longer selects a whole line.
- The selection capsule and highlight card follow Dark Mode.
- Scrolling closes an open highlight card in scroll layout.
- A two-page PDF spread keeps its paper; a PDF page starts under the title.
- Page-foot notices float clear of the window's edge.

### Security
- Shared builds no longer carry the Anthropic key inside the app.

## [0.1] - 2026-12-10

### Added
- The reader: open an EPUB or PDF, read in one page, two pages or scroll, with search, bookmarks, footnotes and
  figures opening in place, and printed page numbers for PDFs.
- Highlights with a meaning and a note, anchored by their words, in EPUBs and PDFs alike.
- Ask the book about a highlighted passage, answered from the book's own words with the pages they come from.
- Practice from what you read: concept cards written a chapter ahead, spaced with FSRS, read by a model,
  with a tutor, "Are you sure?" pushback, new cases, and chapter and section checks.
- A library with named shelves, covers drawn as books, and how far into each book you are.
- A reading calendar, a local event log of reading, and sounds.
- A light and dark app icon, and Dark Mode.

[Unreleased]: https://github.com/0xDVC/disce/compare/v0.4-build210...HEAD
[0.4]: https://github.com/0xDVC/disce/compare/v0.3-build145...v0.4-build210
[0.3]: https://github.com/0xDVC/disce/compare/fc9bf53...v0.3-build145
[0.2]: https://github.com/0xDVC/disce/compare/ea74c57...fc9bf53
[0.1]: https://github.com/0xDVC/disce/commits/ea74c57
