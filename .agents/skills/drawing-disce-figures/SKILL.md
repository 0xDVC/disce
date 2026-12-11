---
name: drawing-disce-figures
description: "Draws Disce's Show Me figures: interactive explainers that turn one mechanism from a book into a small working model the reader predicts, runs or steps through, and changes, such as Kurose's caravan or a Diffie-Hellman key exchange. Use when building, redrawing, critiquing or prototyping a figure, explainer, visual, simulation or chapter map for a book in Disce. Not for the app's own screens, practice UI or icon."
---

# Drawing Disce figures

A Show Me figure is one mechanism from the section the reader just finished, built as a small machine they can work. The reader sees the setting, predicts what happens in a case the book didn't work through (with a hint and one more try if the first answer is wrong), then watches the model play it out or steps through it, reads why their answer was right or wrong with the book's own sentence, and changes one value to see what moves. Seeing a mechanism work is the point, so the drawing has to read as the real thing at a glance, and everything around it has to stay quiet.

The first Kurose figures were rejected as vibecoded: labelled boxes, coral on everything, text all over the drawing, and a different quiz form under each one. A second pass was still too noisy: two readouts, a big verdict heading, answers left on screen after they stopped mattering, and a say-back box nobody would read. This skill and its kit exist so neither happens again. Use the kit; don't write a figure's page from scratch.

## What gets a figure

Build a figure where the text describes something that changes: a mechanism, a protocol, a process, or a result that depends on a value. Pick from the text, not from the book's figures. Kurose has no figure for Diffie-Hellman, only two sentences and homework problem P9, and it makes one of the best figures in the book. Definitions, history and lists stay as reading.

Choose the shape from the mechanism:

- **Timed** (`holds`), when the idea is continuous change over time: cars on a road, a queue filling. The model runs at its own speed and pauses on the two or three moments that matter. Reference: `examples/caravan.html`.
- **Stepped** (`steps`), when the idea is a sequence of discrete moves: a key exchange, a handshake, a packet gaining headers. The reader moves through it with Next and Back or the arrow keys, at their own pace, and each step eases in. A mechanism the reader paces beats one that plays by itself. References: `examples/diffie-hellman.html`, and `examples/two-d-parity.html`, which opens on the flaw (one parity bit can't say which bit flipped).

**Never do the book's exercises for the reader.** When the book sets a problem on the mechanism, the figure uses other numbers: P9 asks for p = 11 and g = 2 by hand, so the Diffie-Hellman figure uses p = 23 and g = 5.

**Open on the flaw the mechanism fixes.** Most mechanisms exist because a simpler one fails: one parity bit says a bit flipped but not which, and a key sent in the clear goes straight to Trudy. When the book names that simpler way, the figure's first state or step shows it failing, so the reader knows what the mechanism is for before it arrives.

**Play with the model before writing the question.** Build `draw` and `try` first, move the value through its whole range, and ask about the case that surprised you. The best question comes from what the model does, not from the section's summary.

## The kit

- `assets/figure.css` is the panel: Disce's type (New York serif for the title, the question and the book's sentence; SF for the rest), the reader's five themes (`paper`, `sepia`, `paper-dark`, `sepia-dark`, `night` on `<html data-theme>`, with the values of `ReaderSettings.Theme`), soft-fill choices with a radio dot, capsule buttons, and the drawing's tones. Every colour a figure uses is one of its tokens.
- `assets/figure.js` is the runtime. `DisceFigure.mount(element, figure)` builds the whole panel and runs ask, then run, then done. A figure supplies its model, its drawing and its words; it never builds controls.
- `assets/parts.js` is the parts library, `DisceParts`. Elevation parts, seen from the front and a little above: `laptop`, `router` (the book's puck with crossing arrows), `server`, `linkSwitch`, `box`, `cylinder`, `cable`, `halo`. Plan parts, seen from above: `roadPath`, `carTop`, `kioskTop`, `stopLine`, with `fadeMask` for anything that runs off the stage. `chip` is a value the mechanism carries, such as a key or a header, written in the book's notation (`'SA'` draws S with a subscript A). `bit` is one bit as a tile, which turns over like a card as its `flip` goes from 0 to 1. Each takes a tone: `struct` for the setting, `body` for the subject, `lit` for the one part to watch.
- `examples/parts.html` shows every part in every tone; open it with `?theme=night` for the dark side.

When a figure needs an object the library lacks, add it to `parts.js` in the same style (tokens only, a top lighter than the face, a soft shadow, 0.6 to 0.75 px edges) and add it to `parts.html`, so the next figure can use it.

## The figure object

`mount` reads these fields. The examples set every one between them.

- `source` (`'Kurose and Ross · Section 1.4.1 · Figure 1.17'`), `title`, and `width`, the design width in drawing units. Below it the drawing scales down whole instead of rearranging.
- `ask: { t, say }`: the model time to show with the question, and the caption naming the setting. **The drawing shows everything the question names**, because the reader can't reason about a value they can't see: the Diffie-Hellman figure asks at the end of step 3, with the four values Trudy copied on screen, and the parity figure asks over the finished grid. The run then starts from the beginning, and the stage fades back to it.
- `prompt`: one question about a case the book didn't work through. `choices`: three answers, where the wrong ones are the mistakes readers really make. `right`: the index of the right one.
- `hint`: one per choice, `null` for the right one. A wrong first answer gets its hint after **Not quite.**, before anything runs, and one more pick. The hint is a question that points at the part of the drawing, or the step of the reasoning, that the wrong answer misses, and never names the right answer: "Alice makes the key without ever learning S<sub>B</sub>. How many secret numbers does it take to make it, then?"
- `why`: one explanation per choice, in terms of the model, without the verdict word (the runtime writes **Right.** or **Not quite.**). `lesson`: the sentence that names the book's terms.
- `quote` and `page`: the book's own sentence and its printed page number.
- Timed: `runSay`, `speed` (model units per second), `holds` (`[{ at, ms, say }]`), `t1()` (when the run ends) and an optional `onRun()`. `speed` and `holds` may be getters when they depend on the slider.
- Stepped: `steps` (`[{ say, ms }]`, step k eases model time from k − 1 to k over `ms`, or `stepMs` for all), so `draw` shows step k's state at `t = k`.
- `doneT()` and `doneSay()`: the final frame and its caption, recomputed whenever the slider moves.
- `try: { label, min, max, step, value, out(v), set(v) }`: the one value the reader changes afterwards. Each run resets it to `value`.
- `meter(t, phase, moving)` and `meterAt(w)`: the one live number, such as the clock, placed in an empty part of the drawing. Show tenths while `moving` and a whole value when stopped. Leave both out when the captions carry the numbers, as in a stepped figure.
- `marks(w, t, phase)`: at most three short names beside parts, such as "First booth" or "Alice", as `{ x, y, text, align, v, a }` in drawing units. `a`, from 0 to 1, fades a mark in and out with its part, as the parity figure's "Parity bit" goes when the line folds into a grid.
- `draw(w, t, phase)` returns `{ h, svg }`: the whole drawing for model time `t`, as SVG markup built from `DisceParts`.

## Drawing rules

- **Draw the book's own objects and cast.** Kurose draws tollbooths, cars, routers as pucks and Alice, Bob and Trudy at laptops. A part the reader can name at a glance does the explaining. A labelled rectangle explains nothing.
- **One lit part.** Exactly one thing in the drawing is coral: the part the question is about, such as the caravan's last car or the shared key S. When two linked views show that same quantity, such as a queue in the drawing and its point on the delay curve beside it, it is coral in both, because the shared colour is what tells the reader they're one thing. The only other coral on the panel is the primary button and the page link.
- **No words in the drawing except values.** No labels, leader lines, legends, dimension lines or gauges in the SVG. A chip may carry a value in the book's notation, because the value is the part. A graph names its two axes in small text at their ends, since an unnamed axis can't be read. Names go in `marks`, one number goes in the meter, and what is happening goes in the caption.
- **Position says who has what.** A value sits beside whoever holds it: secrets over their owner, received values beside the receiver, public values in the open away from both. A row of chips with no owner reads as noise.
- **Parts stay readable at 400 px wide.** When many parts must fit, fold the path instead of shrinking them: the caravan's road is a U, so ten cars queue at each booth.
- **Lines land on something.** A road or cable that leaves the stage fades out with `fadeMask`; it never stops in mid-air.
- **Every colour is a token.** Never type a hex value in a figure. Anything that must stay darker than paint in every theme, such as glass and screens, uses `--deep`.

## Keep the panel quiet

The runtime already does each of these; don't undo them in a figure.

- One readout. The caption says what the meter would say twice, so the meter carries one number and nothing else.
- Four type styles: the serif title, serif reading text (the question and the book's sentence), body text, and small text for names and numbers.
- A wrong first answer greys out in place, its hint eases in under the choices, and the other two stay open. Only one more pick, because with three choices a third would be forced, not reasoned.
- Once the question is settled, only the final answer stays, with a filled radio dot. The other choices go, and no choice is ever filled black. Nothing offers to answer again after the verdict, since the answer is on screen; practice asks it again days later, when answering it means remembering it.
- The verdict is the bold first words of the explanation, not a heading.
- The slider sits right under the drawing and its caption, because that's what it changes.
- No say-back box or second question. The figure's one question is its check; saying it back happens in practice, where the answer is kept.
- One coral button per state: Check, Next, or Continue. Everything else is a quiet capsule or plain text.

## Motion and numbers

- **Everything drawn is a function of model time.** `draw` takes `t` and nothing else changes the picture. The runtime moves `t`, so the motion is the model's.
- Timed: pick `speed` so a run takes 5 to 12 seconds, hold 1.3 to 2.6 seconds on each moment that matters, and give each hold a caption that states the number. Stepped: 3 to 6 steps, each with one caption sentence that states what happened in numbers.
- **Every number on screen comes from the model.** Compute captions and `doneSay` from the same functions `draw` uses, as the caravan's `where()` and the key exchange's `vals()` do. Never type a result into a sentence.
- **Verify the quote and page against the book file** before using them, and give the printed page, not the PDF's page index. Kurose's 8th edition PDF runs 28 pages ahead of its printed numbers.
- UI motion belongs to the kit (120 to 260 ms on its ease curve, with a caption crossfade); reduced motion jumps straight to each state.

## Check it

1. Run `scripts/check.sh FIGURE.html OUTDIR PICK MID_S DONE_S`. It shoots the ask, mid-run (or every step) and done states at 680 and 400 px wide, then the done state and the ask state in Night, and prints any page errors.
2. Look at every shot with `view_media` and fix what is wrong: marks overlapping parts, a part too small at 400 px, a second coral thing, chips with no clear owner, unreadable parts in Night, a caption that disagrees with the drawing. Shoot again after each fix.
3. Move the slider to both ends, as the reader will, and check that the drawing, the meter and the caption still agree.
4. Run `python3 -I scripts/inline.py FIGURE.html OUT.html` for one self-contained page to publish as an artifact.

Off Apple, `ui-serif` and `system-ui` fall back to DejaVu, so `check.sh` swaps in Source Serif 4 and Inter as stand-ins for New York and SF. If the shots still show DejaVu, put both fonts in `~/.local/share/fonts`, run `fc-cache -f`, and run `agent-browser close` so the browser restarts and sees them.
