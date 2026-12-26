# Margin Ask: Implementation Plan

**Goal:** Replace Disce's selection capsule and Ask card with one piece of glass that opens beside the selected words, changes shape from field to thinking to answer, then folds into a dot beside the passage.

**Architecture:** One persistent SwiftUI view, `AskGlass`, lives in the existing `PageLayer` and animates a single rectangle between states. The state is derived from `ReaderModel`; placement is a pure, tested type. The page script and the PDF view draw the dots and report where lines of text are. The Ask gateway, prompts and saved data formats don't change.

**Tech stack:** Swift 6, SwiftUI and AppKit, WebKit, PDFKit, Swift Testing, XcodeGen. Deployment target stays macOS 26.0. No new packages.

**Visual spec:** `index.html`, next to this file. Open it in a browser and use **Replay** and **Slow motion**. It is the approved design. Where this plan and the prototype differ, follow the plan: the differences are listed under "Changes from the prototype".

**Written against:** `0xDVC/disce`, `main` at `65edd10`, read but never built. Line numbers are from that commit. If `main` has moved, find the named symbol instead.

## Before starting

- [ ] Xcode's licence is accepted on this Mac (`sudo xcodebuild -license`, which the owner runs). Until then `git` and `xcodebuild` both exit 69.
- [ ] Work on a branch: `git switch -c margin-ask`. Don't push, merge or release unless asked.
- [ ] Copy this file and `index.html` into the repo as `docs/margin-ask/PLAN.md` and `docs/margin-ask/index.html`, and commit them.
- [ ] Get a baseline: `cd Disce && xcodegen generate && xcodebuild -scheme Disce -destination 'platform=macOS' test`. Write down any test that already fails.

Run `xcodegen generate` again whenever a file is added or removed. To run one suite, add `-only-testing:DisceTests/<SuiteName>`.

## Global constraints

- Follow the repo's `AGENTS.md`. Nothing here is a modal. Each commit that changes what a reader notices adds a line to `CHANGELOG.md` under Unreleased, in the same commit.
- Match the code around you: short doc comments that say why, `Corner`, `Pressed`, `.settling(_:)`, `Color.coral`, `Color.coralFill`, `Color.coralText`. Buttons use Title Case.
- **Selecting words saves nothing.** A highlight is saved when he picks a colour, adds a note, or sends a question.
- **Selecting words doesn't take keyboard focus.** ⌘C, ⇧ with arrows, ⌃⌘H, ⌃⌘N and the page-turning keys must work as they do now.
- Works in EPUB and PDF; Single Page, Two Pages and Scroll; Paper, Sepia and Night; light and dark.
- All motion can be interrupted. Animate state with springs so a new target starts from where the glass is now. Never disable input while something moves.
- With Reduce Motion, frames change at once and contents cross-fade in 0.16 s: no sweep, turning light, pulse or rise. With Reduce Transparency, the glass has a solid `model.paper` background.

## Changes from the prototype

1. **Two Pages uses the facing page as the margin.** Disce's text fills the window, so a 384 pt panel has no empty margin to open in. For words on the left page the glass opens over the right page, and the reverse. His passage stays visible and the book never moves or reflows.
2. **Single Page and Scroll open under the words** (or above) unless the window has 418 pt free beside the text.
3. **The field gains a ⋯ button.** The capsule's Note and More have to go somewhere. It opens today's `MoreMenu`, with Add Note first.
4. **The field isn't focused on selection.** Its caret glows, and the first letter he types goes into it.

## Files

| File | Change |
|---|---|
| `Disce/Reader/AskPlace.swift` | New. Where the glass goes. Pure. |
| `Disce/Reader/AskGlass.swift` | New. The surface, its states and motion. |
| `Disce/Reader/AskField.swift` | New. Text field with the glowing caret. |
| `Disce/Reader/AskAnswer.swift` | New. The exchange, moved out of `AskCard`. |
| `Disce/Reader/PageLight.swift` | New. Light drawn over the book's words. |
| `Disce/Reader/AskCard.swift` | Deleted in Task 6. |
| `Disce/Reader/SelectionCapsule.swift` | `SelectionCapsule` goes in Task 5; `MeaningDot` and `MoreMenu` stay. Rename the file `MarkControls.swift`. |
| `Disce/Reader/PageLayer.swift`, `ReaderModel.swift`, `ReaderScript.swift`, `ThemedPDF.swift`, `PageInput.swift`, `Disce/AI/Ask.swift` | Modified. |
| `DisceTests/AskPlaceTests.swift`, `DisceTests/MarginAskTests.swift` | New. |

(Paths are inside the repo's `Disce/` folder.)

## Review focus

The cases most likely to go wrong. Each has a test or a check in the task named.

1. He types a question while another passage's answer is still coming: his words stay in the field and nothing is saved (Task 2).
2. The new words overlap an older highlight, whose text is joined asynchronously in an EPUB: the question is asked about the joined words (Task 2).
3. He closes the glass while it's thinking: the answer is still saved and the dot opens it (Tasks 2 and 8).
4. The window or sidebar changes size with the glass open: it moves to where the words now are (Task 3).
5. A Japanese, Chinese or accented first letter reaches the field through the input method, not as a raw key (Task 4).

---

## Task 1: Placement

**Files:** create `AskPlace.swift`, `AskPlaceTests.swift`

**Produces:**

```swift
nonisolated struct AskPlace: Equatable {
    enum Side: Equatable { case right, left, below, above, foot }
    static let gap: CGFloat = 22, edge: CGFloat = 12, answerWidth: CGFloat = 384
    var size: CGSize                  // the page layer
    var top: CGFloat                  // height the title bar covers: 0 for a paged EPUB, else PageArea.bar
    var words: CGRect                 // the passage, in layer coordinates
    var column: ClosedRange<CGFloat>  // left and right edges of the text column holding it

    var side: Side { get }
    func frame(_ glass: CGSize, reserve: CGFloat) -> CGRect   // reserve: height kept for the pebbles below it
    func maxHeight(reserve: CGFloat) -> CGFloat
    static func bookColumn(words: CGRect, width: CGFloat, layout: ReaderSettings.Layout, type: Double) -> ClosedRange<CGFloat>
}
```

**Rules**

`side` always uses `answerWidth`, so it never changes as the glass grows. Take the first that fits:

| Side | When | x | y |
|---|---|---|---|
| right | `size.width - column.upperBound >= 418` | `column.upperBound + 22` | `words.minY - 7` |
| left | `column.lowerBound >= 418` | `column.lowerBound - 22 - width` | `words.minY - 7` |
| below | space below ≥ 270 | `words.minX` | `words.maxY + 12` |
| above | space above ≥ 270 | `words.minX` | `words.minY - 12 - reserve - height` |
| foot | neither | `words.minX` | `size.height - 12 - reserve - height` |

- Space below is `size.height - words.maxY - 24`. Space above is `words.minY - top - 24`.
- Clamp x to `12 ... size.width - width - 12`. Clamp y to `top + 8 ... size.height - reserve - height - 12`; the lower bound wins.
- `maxHeight` is 52% of `size.height`, limited to the free height on that side less `reserve`, and never under 110.

`bookColumn` mirrors the page script (`GAP` 64, `STRIP` 24):

- `.two` with width ≥ 700: column width `w = (width - 64) / 2`; the text runs from `0` or `w + 64` for `w - 24`. Choose by `words.midX`.
- `.one`, or `.two` when narrower: `0 ... width - 24`.
- `.scroll`: `body = min(width, 36 * type + 0.16 * width)`, right edge `(width + body) / 2 - 0.08 * width`, left edge mirrored.

- [ ] **Step 1: Write the failing tests**

```swift
import Testing
@testable import Disce

struct AskPlaceTests {
    private func two(_ x: CGFloat, y: CGFloat = 300) -> AskPlace {
        let words = CGRect(x: x, y: y, width: 200, height: 20)
        return AskPlace(size: CGSize(width: 900, height: 700), top: 0, words: words,
                        column: AskPlace.bookColumn(words: words, width: 900, layout: .two, type: 17))
    }

    @Test func theFacingPageIsTheMargin() {
        #expect(two(40).column == 0...394)
        #expect(two(40).side == .right)
        #expect(two(40).frame(CGSize(width: 300, height: 44), reserve: 119) == CGRect(x: 416, y: 293, width: 300, height: 44))
        #expect(two(500).column == 482...876)
        #expect(two(500).side == .left)
        #expect(two(500).frame(CGSize(width: 384, height: 200), reserve: 41).maxX == 460)
    }

    @Test func lowOnThePageItGrowsUpAndStaysInside() {
        #expect(two(40, y: 660).frame(CGSize(width: 384, height: 300), reserve: 41).maxY == 647)
    }

    @Test func singlePageOpensUnderTheWordsThenAboveThem() {
        func one(_ y: CGFloat) -> AskPlace {
            let words = CGRect(x: 700, y: y, width: 150, height: 20)
            return AskPlace(size: CGSize(width: 900, height: 700), top: 0, words: words,
                            column: AskPlace.bookColumn(words: words, width: 900, layout: .one, type: 17))
        }
        #expect(one(100).side == .below)
        #expect(one(100).frame(CGSize(width: 384, height: 200), reserve: 41) == CGRect(x: 504, y: 132, width: 384, height: 200))
        #expect(one(600).side == .above)
        #expect(one(600).frame(CGSize(width: 384, height: 200), reserve: 41).maxY == 547)
    }

    @Test func wordsFillingThePageStandItAtTheFoot() {
        let p = AskPlace(size: CGSize(width: 600, height: 500), top: 52, words: CGRect(x: 0, y: 60, width: 560, height: 420), column: 0...576)
        #expect(p.side == .foot)
        #expect(p.frame(CGSize(width: 384, height: 200), reserve: 41).maxY == 447)
    }

    @Test func aWideScrollHasAMarginOfItsOwn() {
        let c = AskPlace.bookColumn(words: .zero, width: 1500, layout: .scroll, type: 17)
        #expect(abs(c.lowerBound - 444) < 0.01 && abs(c.upperBound - 1056) < 0.01)
    }
}
```

- [ ] **Step 2:** Run `AskPlaceTests`. Expected: doesn't compile, `AskPlace` not found.
- [ ] **Step 3:** Implement `AskPlace` from the rules.
- [ ] **Step 4:** Run `AskPlaceTests`. Expected: all pass.
- [ ] **Step 5:** Commit: `Work out where the margin ask stands`.

## Task 2: Save on send, and one state to draw from

**Files:** modify `ReaderModel.swift` (`mark` near 1023, `ask` near 1089); create `MarginAskTests.swift`

**Produces, on `ReaderModel`:**

```swift
enum AskTarget: Equatable { case words(PageSelectionKey), mark(UUID) }
enum AskStage: Equatable { case hidden, field(AskTarget), thinking(UUID), answer(UUID) }

var askStage: AskStage { get }
@discardableResult func askSelected(_ depth: Depth, _ question: String) -> Bool
func putAwayAsk()
@ObservationIgnored var reply: ((Depth, String) async -> AskTurn?)?   // stands in for Gateway.shared.ask when set
```

**Behaviour**

- `askStage`:
  - With `asking` and an open mark: no turns is `.field(.mark(id))`. Exactly one turn, unanswered and not failed, is `.thinking(id)`. Anything else is `.answer(id)`.
  - Otherwise, with a selection: `.field(.words(key))`.
  - Otherwise `.hidden`. An open note card is `.hidden`.
- `askSelected` returns false and changes nothing when there's no selection, the trimmed question is empty, or `thinking != nil`. Otherwise it calls `mark(.question, ask: true, then:)` and asks in `then`.
- `mark` gains `then: (() -> Void)? = nil`. It runs after the highlight is in `marks` **and** `openMark` and `asking` are set. For words joined to an older highlight in an EPUB, that means inside the `disce.words` callback, after `lay(h)`. Otherwise it runs at the end of `mark`.
- `putAwayAsk` sets `openMark = nil` when `asking`; otherwise it clears the selection with the private `clearSelection()`.
- `ask` uses `reply` when it's set, in place of the gateway call only.
- In Debug builds, `DISCE_ASK_SAMPLE=1` sets `reply` to wait 1.9 s and return a fixed answer. It should quote the first eight words of the selected passage in curly quotes, with a matching `Cite`, so the design can be reviewed without a key.

- [ ] **Step 1: Write the failing tests.** Open a real book in a window as `BookScriptTests.opened` does (`EPUBTests.swift:88`); move that helper somewhere both suites can use. Select words by sending the model a `select` message whose `start` and `end` match the page's text.

```swift
@Test func selectingSavesNothing()
// after select: askStage == .field(.words(key)), marks.isEmpty
@Test func sendingSavesTheWordsAsAQuestionAndAsks()
// askSelected(.question, "Why?") == true; one mark, meaning .question; selection == nil;
// askStage == .thinking(id); once reply returns, .answer(id) and talks[id]?.last?.answer == the reply's
@Test func aSecondQuestionWaitsItsTurn()
// reply held open on passage A; select B; askSelected(...) == false; marks.count == 1; selection still B
@Test func anEmptyQuestionIsNotAsked()
// askSelected(.question, "  \n") == false; marks.isEmpty
@Test func overlappingWordsAreAskedAsOne()
// highlight "one two three", select "three four five", ask: one mark, its text spans both,
// and the question was asked after marks held the joined text
@Test func closingWhileThinkingKeepsTheAnswer()
// putAwayAsk() during thinking: askStage == .hidden; once reply returns, talks[id] holds the answer
@Test func puttingAwayTheFieldLeavesNoMark()
// select, putAwayAsk(): selection == nil, marks.isEmpty
```

- [ ] **Step 2:** Run `MarginAskTests`. Expected: doesn't compile.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run `MarginAskTests`, then the full suite. Expected: no failures beyond the baseline.
- [ ] **Step 5:** Commit: `Save a passage when its question is sent`. The capsule still calls the old path, so nothing visible changes yet.

## Task 3: Dots, and where the lines are

**Files:** modify `ReaderScript.swift` (`drawBands` near 506, notes near 536, click near 555, mouseup near 975), `ReaderModel.swift` (`marksJSON` 2502, `drawPDFMarks` 2075, `pdfMark` 2250, `pdfMouseUp` 2176, `receive` 583, `placed`), `ThemedPDF.swift` (`MarkAnnotation`); extend `ReaderScriptTests.swift` and `MarginAskTests.swift`

**Produces:**

```swift
// ReaderModel
func askPlace(in size: CGSize) -> AskPlace?          // for the selection or the open mark
func askDot(_ id: UUID, in size: CGSize) -> CGPoint?  // the dot's centre; nil if it isn't on this page
func askLines() async -> [CGRect]                     // lines of the open mark, else of the selection
func quoteLines(_ cite: Cite) async -> [CGRect]       // empty when the quote isn't on screen
```
```js
T.askLines(id | null)       // [[x, y, w, h], ...] on screen; null means the current selection
T.quoteLines(offset, text)  // the same, found with relocate() and rangeFor(), as T.spot does; never scrolls
T.askOpen(id | null)        // hides that passage's dot while its glass is open
```

**Behaviour**

- `marksJSON` items gain `"asked"`: true when `talks[id]` isn't empty. After `ask` appends a turn, redraw the marks so the dot exists before the glass can fold.
- **EPUB dot:** a `button.disce-ask`, title and label "Open Your Question", in the same 15 px box and place as `.disce-note`. Inside is an 11 px circle in `S.dots.question`, scaling to 1.35 on hover over 180 ms. If the passage also has a note, the dot goes 18 px lower. Extend the click area 4 px each way. Exclude `.disce-ask` in the mouseup handler, as `.disce-note` is.
- Clicking it posts `{type: 'tapAsk', id, rect}`. The model clears the selection, sets `markRect`, opens the mark and sets `asking = true`, in that order, because `openMark`'s observer resets `asking`.
- Clicking the highlighted words still opens the note card.
- **PDF dot:** a new `MarkAnnotation.Shape.asked`, a plain disc 11 pt wide in the question colour, placed as `noteMark` is and 16 pt lower if there's a note. Use the existing `waits` flag, plus a repaint, to hide it while its glass is open. `pdfMark(at:)` must also say which shape was hit, so `pdfMouseUp` can open Ask for `.asked`.
- Merge line rectangles whose tops are within 4 pt. Drop any outside the visible page.
- `askPlace`'s column: `AskPlace.bookColumn` for an EPUB. For a PDF, use the text bounds `noteMark` already works out, converted with `pdfRect(_:on:)`, on the page holding the end of the words.
- `askDot`: for an EPUB, `x = column.upperBound + 13.5` and `y = words.minY + min(words.height, type * 1.2) / 2`, plus 18 with a note. For a PDF, the annotation's centre.
- In `placed`, when the page number is unchanged and `askStage != .hidden`, ask for the lines again and update `markRect` or `selection.rect` to their union. Use only lines in the same column as the last one, as `box()` does.

- [ ] **Step 1: Write the failing tests**

```swift
// ReaderScriptTests
@Test func aPassageAskedAboutHasADotLevelWithItsFirstLine()  // one .disce-ask; |dot midY - first line midY| < 2
@Test func aNoteAndAQuestionDontOverlap()                    // both exist; their boxes don't intersect
@Test func openAskHidesItsDot()                              // askOpen(id) hides it; askOpen(null) shows it
@Test func quoteLinesDontMoveThePage()                       // same page and scrollX after; [] for a quote pages away
// MarginAskTests
@Test func theDotOpensTheConversation()                      // tapAsk message: askStage == .answer(id)
@Test func resizingMovesTheGlassWithItsWords()               // after a resize that keeps the page, markRect matches askLines()
```

- [ ] **Step 2:** Run them. Expected: fail.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run the full suite. Then open an EPUB and a PDF that each have a question, and check the dot appears and opens it (still in the old card).
- [ ] **Step 5:** Commit, with the changelog line: `A blue dot beside a passage opens the questions you asked there.`

## Task 4: The field, and typing without clicking

**Files:** create `AskField.swift`; modify `PageInput.swift`, `ReaderModel.swift`

**Produces:**

```swift
struct AskField: NSViewRepresentable {   // wraps an NSTextView
    @Binding var text: String
    let prompt: String
    var ghost: String? = nil             // shown after the words
    var maxLines = 4
    let focus: Int                       // a new value takes focus, caret at the end
    let onSend: () -> Void
    let onCancel: () -> Void
}
// ReaderModel
private(set) var askFocus: Int
func focusAsk()                          // closes an open figure, then bumps askFocus
nonisolated func startsQuestion(_ characters: String?, _ flags: NSEvent.ModifierFlags) -> Bool
```

**Behaviour**

- Text is 16 pt system. Return sends, ⇧Return adds a line, Esc cancels. It grows to `maxLines`, then scrolls. Pasted text becomes plain.
- The caret is 2×20 pt in `Color.coral`, corner 2, with two glows: `#FFB46B` at 75%, radius 5; coral at 42%, radius 13. It pulses every 1.15 s from full to 18% and back, and stays solid for 0.5 s after a key. It shows even without focus while the field is empty, because typing will land there.
- Hide the system caret so there is only one. If AppKit won't hide it reliably, set `insertionPointColor` to coral and put only the glow behind it.
- The ghost "— Ask the Book" sits 7 pt after the words in the secondary colour at 75%. It shows only when it fits on the line, and isn't read by VoiceOver.
- **Type to ask:** in `pageKeys`, after Esc is handled and before the `held.isEmpty` guard, if the stage is `.field` and `startsQuestion` is true, call `focusAsk()`, return nil, and send **the same event** to the window again once its first responder is the field's text view. Resending the event, rather than inserting its characters, lets input methods and dead keys work.
- `startsQuestion` is false for ⌘ or ⌃, nil or empty characters, Space, control characters, and function keys (U+F700 to U+F8FF).
- Esc in `pageKeys` with the stage not hidden calls `putAwayAsk()`, ahead of the existing `openMark` line.

- [ ] **Step 1: Write the failing test**

```swift
@Test func onlyLettersStartAQuestion() {
    #expect(startsQuestion("w", []))
    #expect(startsQuestion("W", .shift))
    #expect(startsQuestion("é", .option))
    #expect(startsQuestion("日", []))
    #expect(!startsQuestion("c", .command))
    #expect(!startsQuestion("h", [.control, .command]))
    #expect(!startsQuestion(" ", []))
    #expect(!startsQuestion("\u{F702}", []))   // ←
    #expect(!startsQuestion("\u{1B}", []))
    #expect(!startsQuestion(nil, []))
}
```

- [ ] **Step 2:** Run it. Expected: doesn't compile.
- [ ] **Step 3:** Implement `AskField`, `focusAsk`, `startsQuestion` and the key handling.
- [ ] **Step 4:** Run the full suite. Add an Xcode preview of `AskField` empty, typed and four lines long, in light and dark, and compare its caret with the prototype's.
- [ ] **Step 5:** Commit: `Add the margin ask's field`. Don't turn on type-to-ask in `pageKeys` until Task 5 mounts the field; include that hook in Task 5's commit.

## Task 5: One piece of glass

The task the design depends on. Compare every state with the prototype at 5× slow motion.

**Files:** create `AskGlass.swift`; modify `PageLayer.swift`, `PageInput.swift`, `ReaderModel.swift` (context menus near 2288, 2296, 2331; remove `capsuleX`); rename `SelectionCapsule.swift`

**Produces:** `struct AskGlass: View { let model: ReaderModel; let size: CGSize; let hits: HitFrames }`, always mounted in `PageLayer.layer`, replacing the capsule and the `AskCard` branch. `NoteCard` stays as it is.

**Structure**

- One `@State` rectangle, corner radius and opacity. **Never** use a separate view, `.id` or insertion transition per stage: that is what makes the current design look like two objects.
- Contents are layers aligned to the glass's top left, each laid out at its **final** width and clipped to the glass, so text never rewraps while the glass moves.
- Behind the contents: `.glassEffect(.regular, in:)` over a vertical gradient of `model.paper`, 97% at the top to 70% at the bottom. Shadow: black 12%, radius 20, y 10.
- Pebbles are separate glass capsules in one `GlassEffectContainer(spacing: 6)` with the panel. They rest 9 pt below it and 7 pt apart, so they part from it as they emerge and don't merge at rest. Never put glass on top of glass.

**Shapes**

| Stage | Width | Height | Corner | Contents |
|---|---|---|---|---|
| Field | 300 empty; with words, text + ghost + 90, from 300 to 384 | 44, plus extra lines | 22 | Field, then four colour dots and ⋯, or the send button |
| Thinking | question + 42, from 130 to 384 | 44 | 22 | The question, one line, truncated |
| Answer | 384 | Contents, up to `maxHeight` | 28 | Task 6 |

Never wider than `size.width - 24`.

- **Colour dots:** 15 pt dots in 25 pt slots. Hovering scales one to 1.25 and shows its `meaning.name` where the prompt was. Clicking calls `model.mark(m)`.
- **⋯:** `MoreMenu` with a new optional `note` action, shown first as Add Note, calling `model.mark(model.lastMeaning, openNote: true)`.
- **With words typed:** the dots and ⋯ fade, and a 30 pt send button in `coralFill` takes their place. While another answer is coming it's grey, with the tooltip "Your last question is still being answered".
- **Prompt:** "Ask about this", or "Ask about this figure" when the selection or mark has a figure.
- **A field on a saved highlight** (`.field(.mark)`) has no colour dots or ⋯, since the note card has them.
- **Pebbles under an empty field:** "Give me a simpler case", "Just a hint", "Explain it", sending `.simpler`, `.hint` and `.explain`. Change `Depth.asked` in `Ask.swift` to exactly these words, so the pebble and the question it becomes read the same. 32 pt high, 14 pt medium. Stacked beside the words (`reserve` 119); in one row when below or above them (`reserve` 41).
- **Sending:** a selection uses `askSelected`; an open mark uses `ask`. Clear the field only when they return true.

**Motion**

| Change | How |
|---|---|
| Any move or change of shape | `.spring(duration: 0.36, bounce: 0)` on the rectangle and corner |
| Opening from words | Starts 86% wide, 36 high, moved 22 pt towards the words and 4 pt down (or 12 pt towards them when below or above); opacity over 0.16 s |
| Opening from a dot | Starts as a 14 pt circle on the dot |
| Contents changing | Old and new cross-fade over 0.2 s, each blurring to or from 7 pt over 0.24 s |
| Thinking to answer | Holds the thinking shape 0.4 s after the answer arrives, then makes one expansion |
| Pebbles in | From 16 pt higher at 90% and 5 pt blur; `.settling(0.42)`, 45 ms apart |
| Pebbles out | 0.13 s, together |
| Selecting other words with the field open | The same glass travels there |
| Closing a conversation | Shrinks to a 12 pt circle at `askDot`, fading over the last 0.1 s; the dot appears as it lands |
| Closing without asking | Back towards the words, fading over 0.16 s |
| Page turned, or a link followed | Fades where it is. It never folds towards words that have gone |

Hold the 0.4 s in the view, not the model, so the answer is saved at once. Cancel it if the stage changes. Keep the last dot position in the view, since the model has forgotten the mark by the time the glass folds.

In Debug builds, `DISCE_ASK_SLOW=5` multiplies every duration here.

**Wiring**

- `HitFrames.Control`: replace `.capsule` with `.glass` and `.pebbles`. In `LayerHost.frames` both count only when `askStage != .hidden`. Treat them like `.card` in `scrollWheel`, so scrolling on them never moves the page.
- In both context menus, Ask on selected words calls `focusAsk()`. Ask About Figure sets the selection, then calls `focusAsk()`. Neither saves a highlight.
- Turn on Task 4's type-to-ask hook.
- Until Task 6, the answer layer shows the answer as plain serif text with a close button.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func askingFromTheMenuSavesNothing()      // focusAsk() with a selection: marks.isEmpty, askFocus grew
@Test func aDotStillMarksWithoutAsking()        // mark(.example): one mark, .example; askStage == .hidden
@Test func aHiddenGlassTakesNoClicks()          // after putAwayAsk(), LayerHost.hitTest is nil where the glass was
```

- [ ] **Step 2:** Run them. Expected: fail.
- [ ] **Step 3:** Implement the shapes, then the motion, then the wiring.
- [ ] **Step 4:** Run the full suite.
- [ ] **Step 5:** Run with `DISCE_ASK_SAMPLE=1`, at normal speed and with `DISCE_ASK_SLOW=5`, beside the prototype. Check:
  - The glass is one object throughout; nothing blinks, jumps or rewraps.
  - Esc at any moment reverses it smoothly from where it is.
  - After selecting, without clicking: ⌘C copies, ⇧→ extends the words, → turns the page.
  - Typing "why" straight after selecting puts all three letters in the field.
- [ ] **Step 6:** Commit, with the changelog line: `Select words and one piece of glass opens beside them: type to ask, or pick a colour. Asking no longer opens a separate card, and the words are only highlighted once you send a question.`

**Stop here and show the owner a screen recording at normal speed.** Continue when the motion is approved.

## Task 6: The answer

**Files:** create `AskAnswer.swift`; modify `AskGlass.swift`; delete `AskCard.swift`

**Produces:**

```swift
struct AskAnswer: View                       // the exchange and the follow-up field
enum AskPebble: Equatable { case explain, simpler, deeper, beyond, keep, foldAway }
nonisolated func askPebbles(after turn: AskTurn) -> [AskPebble]
```

**Behaviour**

- Each question is 14 pt secondary text, with no bubble. The answer sits straight on the glass in 17 pt serif, line spacing 5, using the existing `Rising`. 26 pt between turns. Padding 22 at the sides and 18 at the top.
- Don't repeat the passage: it's on the page beside the glass.
- A 30 pt round close button is at the top right, label "Fold into the Margin".
- Move these over from `AskCard` with their behaviour and wording unchanged: the missing-key, `why`, `trouble` and Try Again messages; the `answer(_:)` highlighting; one link per page; the "Comes back in" link; the "Beyond the book" section; the Show Me row; "Reading the section…" for follow-ups; opening an old conversation at its last question; settling each new question at the top. Raise the top and bottom fades to 16 and 18 pt.
- The follow-up field is an `AskField` in a soft fill (`.primary` at 5.5%), corner 18, inset 10 pt. Prompt: "Ask, or say it your way". It takes focus once the answer has settled.
- `askPebbles`, in order:
  1. `.explain` after `.simpler` or `.hint`; otherwise `.simpler`
  2. `.deeper`
  3. `.beyond` if `beyond` isn't empty and the depth isn't `.deeper`
  4. `.keep` if the depth is `.check`
  5. `.foldAway` if there are fewer than three so far
- A failed turn has only `.foldAway`. No pebbles show while an answer is coming.
- Labels: Explain It, A Simpler Case, Go Deeper, Beyond the Book, Keep as Note (In Your Note once kept), Fold Away. They sit in a row that wraps; `reserve` is the row's measured height plus 9.
- When the answer arrives, post an accessibility announcement with its text.

- [ ] **Step 1: Write the failing test**

```swift
@Test func whatFollowsAnAnswer() {
    func after(_ d: Depth, beyond: String = "", failed: Bool = false) -> [AskPebble] {
        askPebbles(after: AskTurn(depth: d, question: "q", answer: failed ? "" : "a", beyond: beyond, failed: failed))
    }
    #expect(after(.hint) == [.explain, .deeper, .foldAway])
    #expect(after(.explain) == [.simpler, .deeper, .foldAway])
    #expect(after(.question, beyond: "x") == [.simpler, .deeper, .beyond])
    #expect(after(.deeper, beyond: "x") == [.simpler, .deeper, .foldAway])
    #expect(after(.check, beyond: "x") == [.simpler, .deeper, .beyond, .keep])
    #expect(after(.explain, failed: true) == [.foldAway])
}
```

- [ ] **Step 2:** Run it. Expected: doesn't compile.
- [ ] **Step 3:** Implement, then delete `AskCard.swift`. `grep -rn AskCard Disce` should find nothing.
- [ ] **Step 4:** Run the full suite. With sample answers, check a first answer, three follow-ups (it scrolls and stays in the window), Try Again, and reopening from the dot.
- [ ] **Step 5:** Commit, with the changelog line: `Answers in Ask are set in the book's type beside the page, without chat bubbles or the passage repeated.`

## Task 7: The book lights up

**Files:** create `PageLight.swift`; modify `PageLayer.swift`, `AskGlass.swift`, `AskAnswer.swift`

**Produces:** `struct PageLight: View { let lines: [CGRect]; let kind: Kind }`, where `Kind` is `.reading` or `.quote`. It is drawn in `PageLayer` under the glass, takes no clicks, and works for EPUB and PDF.

- **Reading:** while the stage is `.thinking`, a coral band at 28% sweeps left to right along each line from `askLines()`. The band is 45% of the line's width, takes 1.25 s, repeats, and starts 0.12 s later on each line. Rectangles grow 3 pt at the sides, corner 5.
- **Glass edge:** at the same time, a 1.6 pt light turns round the glass every 1.7 s: clear to 52%, `#FFD9A8` at 66%, coral at 78%, `#FF9BB4` at 88%, clear at 97%. Fades in and out over 0.35 s. It also shows for follow-ups, when the glass is already open.
- **Quote:** hovering or focusing a page link washes its `quoteLines` in `Meaning.key.color` at 38%, fading over 0.25 s. If the quote isn't on screen nothing happens. Clicking still goes there. Ignore a reply that arrives after the pointer has left.
- Clear all light when the page turns, scrolls or is laid out again.

- [ ] **Step 1: Write the failing test**

```swift
@Test func aQuoteOnThePageIsLitWhereItStands()
// quoteLines for words on screen: one or more rects, each inside the web view and within 2 pt of the
// words' own client rects; for words in another spine file: empty
```

- [ ] **Step 2:** Run it. Expected: fails if Task 3 didn't check the spine file; fix `quoteLines` there.
- [ ] **Step 3:** Implement `PageLight`, the edge light and the hover.
- [ ] **Step 4:** Run the full suite. Check in an EPUB and a PDF that the light sits on the words, and that Reduce Motion replaces the sweep and turning light with a steady 14% coral wash.
- [ ] **Step 5:** Commit, with the changelog line: `While Ask thinks, light passes over the words you asked about; point at a page link under an answer and the words it rests on light up.`

## Task 8: Check it all in the app

**Files:** only what the checks turn up

- [ ] **Step 1: Every combination.** With sample answers, ask, read, fold and reopen in each: EPUB in Two Pages (words on the left page, then the right), Single Page and Scroll; PDF in the same three. Do Two Pages in Paper light, Paper dark, Sepia and Night. Screenshot each, and look at every one.
- [ ] **Step 2: Edges.** Fix whatever fails:
  - words on the first line and the last line of a page
  - a triple-clicked paragraph, and words running from the left page to the right
  - a figure, and a code listing
  - the sidebar opened and closed, and the window at its smallest, with the glass open
  - a page turned, or the glass closed, while thinking
  - the first letter typed with a Japanese input method, and as ⌥E then E
  - a 600-word pasted question, and an answer taller than the window
  - no API key, and no network
  - Reduce Motion, Reduce Transparency, Increase Contrast
  - VoiceOver: field, pebbles, send, close and dot all have names, and the answer is announced
- [ ] **Step 3: Nothing lost.** Note, all four colours, Show Me, Save for Later, Look Up, Copy, Copy with Citation, Keep as Note, Beyond the Book, Remove Highlight and its Undo all still work. Conversations saved before this change open from their dots.
- [ ] **Step 4:** Run the full suite once more. Expected: no failures beyond the baseline.
- [ ] **Step 5:** Commit any fixes. Report what was checked, what wasn't and why, with the screenshots. Leave the branch for the owner to try.

## Out of scope

The Ask prompts, model or gateway; streaming answers; the practice and Look Into It screens; the note card's design; sliding or reflowing the page to make room.
