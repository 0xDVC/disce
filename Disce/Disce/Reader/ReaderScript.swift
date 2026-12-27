/// Injected into every book page. It lays the chapter out (pages with CSS columns, or one long scroll), keeps the
/// reader's place as a character offset across font, size, layout and window changes, draws highlights in a layer of
/// its own over the page (never touching the book's own markup), and reports to Swift through `disce` messages.
nonisolated let readerScript = #"""
(() => {
if (window.disce) return;
const T = window.disce = {};
const post = m => window.webkit.messageHandlers.disce.postMessage(m);
/* A script error on the page is a bug the reader may never see: Swift reports it, by its message and line, never
   the page's words. */
addEventListener('error', e => post({type: 'error', message: String(e.message).slice(0, 200), line: e.lineno || 0}));
addEventListener('unhandledrejection', e => post({type: 'error', message: String(e.reason).slice(0, 200), line: 0}));
const root = document.documentElement;
const css = document.createElementNS('http://www.w3.org/1999/xhtml', 'style');
(document.head || root).appendChild(css);
const GAP = 64;
/* A paged book's margins lie outside the web view, so each column keeps a strip at its right for note marks; Swift
   moves the page right by half of it (in `PageArea`'s padding) to keep the margins even. */
const STRIP = 24;
let S = {layout: 'two', size: 17, serif: true, lh: 1.45, bg: '#fff', fg: '#111', link: '#c64f3c', sel: 'rgba(10,132,255,.26)',
  marks: {key: '#ffdc00', question: '#8db9ff', example: '#83df76', disagree: '#ff94b4'},
  dots: {key: '#efd039', question: '#95b9ff', example: '#99dc82', disagree: '#ff9bb4'}};
let page = 0, pages = 1, started = false, lastOffset = 0, pin = null;
/* The word the page was last sent to or kept at. While it's on screen it stays the place, not the page's first word,
   which comes before it: a page laid out again (fonts arriving, a resize, practice over it) then goes back to it. */
let aim = -1;
let anchorOffs = [], breaks = [], hlRanges = [];
/* How far across the laid-out chapter reaches, in points from its first page's left edge. */
let extent = 0;
/* `sliding` while the page springs to rest: where it is, and how to stop it. */
let sliding = null, sx = 0, raw = 0, told = -1;
/* Where the scrolled page was last put by the page itself or let go by the mouse: a scroll that ends anywhere else
   is the reader's. */
let still = -1, scrolling = false;
const paged = () => S.layout !== 'scroll';
const step = () => window.innerWidth + GAP;

/* Pages side by side on one screen: two in the two-page layout, when the window has room for them. */
const columns = () => S.layout === 'two' && window.innerWidth >= 700 ? 2 : 1;

function sheet() {
  const font = S.serif ? 'ui-serif, "New York", Georgia, serif' : '-apple-system, BlinkMacSystemFont, system-ui, sans-serif';
  const cols = columns();
  css.textContent = `@namespace epub "http://www.idpf.org/2007/ops";
  html{background:${S.bg}!important;color:${S.fg}!important;font-size:${S.size}px!important;-webkit-text-size-adjust:none}
  body{margin:0!important;color:${S.fg}!important;background:transparent!important;font-size:${S.size}px!important;line-height:${S.lh}!important;
    font-family:${font}!important;text-align:justify;-webkit-hyphens:auto;hyphens:auto;widows:2;orphans:2;-webkit-font-smoothing:antialiased}
  body :is(p,li,dd,dt,blockquote,td,th,span,div,em,i,b,strong,samp,cite,small,sup,sub,h1,h2,h3,h4,h5,h6,figcaption){font-family:inherit!important;color:inherit!important}
  body p{line-height:inherit!important}
  /* Headings set ragged and whole, broken evenly: justified, a short line of big words opens rivers. A book that
     centres its headings still does; this only stands in for the body's justify. */
  :where(h1,h2,h3,h4,h5,h6){text-align:start}
  body :is(h1,h2,h3,h4,h5,h6){-webkit-hyphens:manual!important;hyphens:manual!important;text-wrap:balance}
  /* Links and code keep their letters as written: a hyphen put into a web address makes another address. One too
     long for the line breaks without one. */
  body :is(a,code,pre,kbd,samp,tt){-webkit-hyphens:manual!important;hyphens:manual!important;overflow-wrap:break-word}
  /* A footnote kept beside its marker opens in place, as in Books, so the page doesn't read it a second time. */
  aside:is([epub|type~="footnote"],[epub|type~="endnote"],[epub|type~="rearnote"],[epub\\:type~="footnote"],
    [epub\\:type~="endnote"],[role~="doc-footnote"],[role~="doc-endnote"]){display:none!important}
  ${S.dark ? `/* A book's boxes are drawn for a white page. On a dark one their light fill would sit under light words and
     their black rules would vanish, so the fill goes and the rules take the words' colour, faintly. */
  body :not(img,svg,video,object,.disce-show,.disce-next){background-color:transparent!important;
    border-color:color-mix(in srgb,${S.fg} 30%,transparent)!important}
  /* A drawing's black ink on no ground of its own vanishes on a dark page. One that is only lines and shapes is turned
     light, keeping its hues; one with a photograph in it, or that can't be looked into, sits on a light ground. */
  object[type="image/svg+xml"],img[src$=".svg" i]{background:#f2f2f2!important;box-shadow:0 0 0 6px #f2f2f2;border-radius:2px}
  object.disce-lines{background:none!important;box-shadow:none;filter:invert(.88) hue-rotate(180deg)}` : ''}
  body a,body a *{color:inherit!important;text-decoration:none}
  body :is(sup,.en-ref,[role~="doc-noteref"]) a,body a[role~="doc-noteref"],body sup a *{color:${S.link}!important}
  /* EPUB 3 marks a note's marker with epub:type alone, often a bare "4" after a word: in the text's colour it read as
     part of the word, and a digit is a few points wide to click. Coloured, and given room around it to take a click. */
  body a:is([*|type~="noteref"],[epub\\:type~="noteref"]){color:${S.link}!important;padding:.15em .25em;margin:-.15em -.25em;position:relative}
  /* A drawing is a page of its own, which would keep a click on it to itself. */
  object.disce-drawing{pointer-events:none}
  img,svg,video,object{max-width:100%!important;height:auto;max-height:${paged() ? 'calc(100vh - 2em)' : '80vh'}!important;object-fit:contain;break-inside:avoid}
  /* A heading stays on one page, and on the page its words start on: one holding a picture's caption above the
     chapter's number split, and its contents row opened on the end of the chapter before; one at a page's foot
     stood alone there, its chapter beginning over the page. WebKit's columns ignore break-after, so the heading
     carries an empty tail as tall as three lines, which it keeps whole with it and which takes no room. A table
     keeps each row whole and flows on over the page, so its heading keeps its first rows: kept whole, SICP's list
     of figures left "Chapter 3" alone at a page's foot. */
  figure,tr,h1,h2,h3,h4,h5,h6{break-inside:avoid}
  :is(h1,h2,h3,h4,h5,h6)::after{content:'';display:block;height:4.5em;margin-bottom:-4.5em}
  /* A box the book sizes in pixels for a wide screen, such as a figure 550px wide, stays within its column instead
     of running on over the next one's words. */
  body :is(div,figure,section,aside,blockquote,p){max-width:100%!important}
  ::selection{background:${S.sel}}
  ::highlight(hl-lit){background-color:${S.sel}}
  .disce-holding ::selection{background:transparent}
  .disce-bands,.disce-notes{position:absolute!important;left:0;top:0;width:0;height:0;margin:0;padding:0;pointer-events:none}
  .disce-bands{z-index:-1}
  .disce-bands>div{position:absolute!important;margin:0;padding:0;border-radius:3px}
  .disce-frame{position:absolute!important;box-sizing:border-box;margin:0;padding:0;border:3px solid;border-radius:4px}
  ::highlight(hl-key){background-color:${S.marks.key}}
  ::highlight(hl-question){background-color:${S.marks.question}}
  ::highlight(hl-example){background-color:${S.marks.example}}
  ::highlight(hl-disagree){background-color:${S.marks.disagree}}
  .disce-note{all:unset;position:absolute!important;box-sizing:border-box;display:grid;place-items:center;width:15px;height:15px;
    border-radius:50%;pointer-events:auto;cursor:default;box-shadow:0 0 0 1.5px ${S.bg},0 1px 3px rgba(0,0,0,.25)}
  .disce-note.new{animation:disce-note-in 180ms cubic-bezier(.23,1,.32,1)}
  @keyframes disce-note-in{from{opacity:0;transform:scale(.6)}}
  @media (prefers-reduced-motion:reduce){@keyframes disce-note-in{from{opacity:0}}}
  .disce-note::after{content:'';width:5px;height:5px;border-radius:1.5px;background:#fff}
  .disce-ask{all:unset;position:absolute!important;box-sizing:border-box;display:grid;place-items:center;width:15px;height:15px;
    pointer-events:auto;cursor:default}
  .disce-ask::before{content:'';position:absolute;inset:-4px}
  .disce-ask::after{content:'';width:11px;height:11px;border-radius:50%;background:${S.dots.question};
    box-shadow:0 0 0 1.5px ${S.bg},0 1px 3px rgba(0,0,0,.25);transition:transform 180ms cubic-bezier(.23,1,.32,1)}
  .disce-ask:hover::after{transform:scale(1.35)}
  .disce-ask.open{visibility:hidden}
  ::highlight(hl-find){background-color:rgba(255,149,0,.38)}
  html.paged{height:100vh!important;overflow:hidden!important}
  /* Layers of their own, so a page turned or followed under the fingers is moved, not painted again. */
  html.paged :is(body,.disce-bands,.disce-notes){will-change:transform}
  html.paged body{height:100vh!important;overflow:visible!important;box-sizing:border-box;padding:0!important;
    column-count:${cols};column-gap:${GAP}px;column-fill:auto}
  html.paged body>*{margin-right:${STRIP}px!important;max-width:calc(100% - ${STRIP}px)!important}
  html.scroll body{box-sizing:border-box;max-width:calc(36em + 16%);padding:76px 8% 48px!important;margin:0 auto!important}
  .disce-show{all:unset;box-sizing:border-box;display:inline-block;position:relative;width:.92em;height:.92em;margin-left:.25em;
    vertical-align:middle;border-radius:50%;background:${S.link};cursor:default;opacity:0;transform:scale(.5);
    transition:transform 320ms cubic-bezier(.32,.72,0,1),opacity 200ms cubic-bezier(.32,.72,0,1)}
  .disce-show::after{content:'';position:absolute;inset:0;background:${S.bg};-webkit-mask:url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'%3E%3Cpath d='M6.2 4.7v6.6c0 .5.5.8.9.5l5-3.3a.6.6 0 0 0 0-1l-5-3.3c-.4-.3-.9 0-.9.5z'/%3E%3C/svg%3E") center/100% no-repeat}
  .disce-show.in{opacity:1;transform:none}
  .disce-show.in::before{content:'';position:absolute;inset:0;border-radius:50%;box-shadow:0 0 0 1.5px ${S.link};
    animation:disce-ring 1.1s cubic-bezier(.23,1,.32,1) 260ms both}
  @keyframes disce-ring{from{opacity:.7;transform:scale(1)}to{opacity:0;transform:scale(2.2)}}
  .disce-show.coming{background:${S.fg};cursor:default}
  .disce-show.coming.in{opacity:.4}
  .disce-show.coming.in::before{content:none}
  @media (hover:hover){.disce-show.in:not(.coming):hover{transform:scale(1.12)}}
  .disce-show.in:not(.coming):active{transform:scale(.92)}
  @media (prefers-reduced-motion:reduce){.disce-show{transform:none;transition:opacity 160ms}.disce-show.in::before{animation:none;opacity:0}}
  .disce-next{display:none}
  html.scroll .disce-next{display:block;margin:48px auto 0;padding:8px 16px;border:0;border-radius:999px;background:rgba(118,118,128,.12);
    color:inherit;font:500 13px -apple-system,system-ui;opacity:.7;cursor:default}`;
}

const textsIn = e => { const w = document.createTreeWalker(e, NodeFilter.SHOW_TEXT), a = []; let n; while ((n = w.nextNode())) a.push(n); return a; };
let held = null;
/* The book's words, piece by piece. The few that aren't its own are found first: asking each piece what it sits in
   took most of the time a page turn spends on finding the reader's place. */
function texts() {
  if (held) return held;
  const not = new Set([...document.body.querySelectorAll('.disce-next,style,script,object')].flatMap(textsIn));
  return textsIn(document.body).filter(n => !not.has(n));
}
function nodeAt(o) {
  let t = 0; const a = texts();
  for (const n of a) { if (t + n.length > o) return [n, o - t]; t += n.length; }
  const l = a[a.length - 1]; return l ? [l, l.length] : null;
}
/* Where words end: at the end of the text they end in, never the start of the next. A paragraph's end is also the
   start of whatever follows it, and a figure there would otherwise be taken into the highlight and painted. */
function nodeEnd(o) {
  let t = 0; const a = texts();
  for (const n of a) { if (n.length && t + n.length >= o) return [n, o - t]; t += n.length; }
  const l = a[a.length - 1]; return l ? [l, l.length] : null;
}
function offsetOf(node, off) {
  const r = document.createRange(); r.setStart(node, off); let t = 0;
  for (const n of texts()) { if (n === node) return t + off; if (r.comparePoint(n, 0) >= 0) return t; t += n.length; }
  return t;
}
function textAfter(el) {
  let t = 0;
  for (const n of texts()) { if (el.compareDocumentPosition(n) & Node.DOCUMENT_POSITION_FOLLOWING) return t; t += n.length; }
  return t;
}
/* Where a section's words start. Its place is often an empty anchor before the heading, and what follows that is only
   the line break between them, which is nowhere on the page. */
function wordsAt(el) {
  let t = 0;
  for (const n of texts()) {
    if (/\S/.test(n.data) && el.compareDocumentPosition(n) & Node.DOCUMENT_POSITION_FOLLOWING) return t + n.data.search(/\S/);
    t += n.length;
  }
  return textAfter(el);
}
function rectOf(n, a, b) { const r = document.createRange(); r.setStart(n, a); r.setEnd(n, b); const l = r.getClientRects(); return l.length ? l[l.length - 1] : null; }
// Mid-slide the page is measured where the slide is taking it (sx off its place), so a turn can say where it lands.
// Scrolled, a line is behind once its middle is under the bar: going to a place puts its line 72 points down, and the
// line above, whose foot still shows below the bar, was taken for the place and each reopening went a line back. At
// the top of the file nothing is behind: a first line drawn under the bar before the page settles was taken as read,
// and SICP reopened a line on, past its first.
const before = r => paged() ? r.right - sx <= 1 : scrollY > 0 && r.top + r.height / 2 <= 64;

/* The first character on screen: the reader's place. */
function firstVisible() {
  let t = 0;
  for (const n of texts()) {
    const len = n.length;
    if (!/\S/.test(n.data)) { t += len; continue; }
    const last = rectOf(n, 0, len);
    if (!last || before(last)) { t += len; continue; }
    let lo = 0, hi = len - 1;
    while (lo < hi) { const m = (lo + hi) >> 1; const r = rectOf(n, m, m + 1); if (r && before(r)) lo = m + 1; else hi = m; }
    // Not the line break before the words, which takes no room: it comes before where a section's words start, so a
    // file that opens on its section, as each of SICP's does, read as being in the section before.
    while (/\s/.test(n.data[lo])) lo++;
    return t + lo;
  }
  return t;
}

/* The first character past the screen, so Swift knows which words this page holds; or, given `x`, the first one at
   or past that point across it, such as where the right-hand page starts. */
const after = (r, x) => paged() ? r.left - sx >= x - 1 : r.top >= window.innerHeight;
function firstHidden(from, x = window.innerWidth) {
  let t = 0;
  for (const n of texts()) {
    const len = n.length;
    if (t + len <= from || !/\S/.test(n.data)) { t += len; continue; }
    const last = rectOf(n, 0, len);
    if (!last || !after(last, x)) { t += len; continue; }
    let lo = Math.max(0, from - t), hi = len - 1;
    while (lo < hi) { const m = (lo + hi) >> 1; const r = rectOf(n, m, m + 1); if (r && after(r, x)) hi = m; else lo = m + 1; }
    return t + lo;
  }
  return t;
}

/* The page and its highlights move as one. */
function place(transform, transition) {
  if (sliding) sliding.stop();
  for (const e of [document.body, bands, notes]) { e.style.transition = transition; e.style.transform = transform; }
}
function measure() {
  // Scrolled, the chapter is one page. The page it was on of many stayed behind, and Swift read page 20 of 1 as the
  // end of the book and marked it finished.
  if (!paged()) { pages = 1; page = 0; place('', ''); for (const e of [bands, notes]) e.style.width = e.style.height = ''; return; }
  place('none', 'none'); const b = document.body;
  const r = document.createRange(); r.selectNodeContents(b);
  let right = b.scrollWidth;
  for (const q of r.getClientRects()) right = Math.max(right, q.right);
  extent = right;
  // As wide as the chapter, so some of each is always on screen: WebKit draws nothing of a layer that is wholly off it,
  // and a highlight on the next page came in only once the page had stopped.
  for (const e of [bands, notes]) { e.style.width = right + 'px'; e.style.height = '100vh'; }
  pages = Math.max(1, Math.ceil((right + GAP - 1) / step()));
}
function show(animate) {
  if (!paged()) return;
  page = Math.max(0, Math.min(pages - 1, page));
  sx = 0; told = -1;
  // Paged, the page moves only by `page`. WebKit scrolls to a link's anchor in the same file itself, before Swift can
  // turn the link down, and the words sat that far off every page after: the page seemed stuck, and Back did nothing.
  if (scrollX || scrollY) window.scrollTo(0, 0);
  place(`translateX(${-page * step()}px)`, animate ? 'transform 200ms cubic-bezier(.23,1,.32,1)' : 'none');
}
/* A table whose cells can't fit its column, such as SICP's eight figure numbers a row, is drawn smaller to fit:
   past the column, its last cells were cut off at the page's edge and left an empty page at the chapter's end. */
function fitTables() {
  const col = (innerWidth - (columns() - 1) * GAP) / columns() - STRIP;
  for (const t of document.querySelectorAll('table')) {
    t.style.zoom = '';
    if (t.parentElement.closest('table')) continue;
    const p = t.parentElement, cs = getComputedStyle(p);
    const room = paged() && p === document.body ? col : p.clientWidth - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight);
    // Its own width: a table flowing on over a column break has a box spanning both columns.
    // Small letters don't shrink in proportion, so one pass can leave it too wide still: measure again.
    for (let zoom = 1, n = 0; n < 5; n++) {
      const w = t.offsetWidth * zoom;
      if (room <= 0 || w <= room + 1) break;
      t.style.zoom = zoom *= room / w;
    }
  }
}
function apply() {
  root.classList.toggle('paged', paged()); root.classList.toggle('scroll', !paged());
  sheet(); fitTables(); measure(); show(false); drawBands();
}
function scrollPage(y) { window.scrollTo(0, y); still = window.scrollY; }
function goRect(r) {
  if (paged()) { page = Math.floor((r.left + scrollX + page * step() + 1) / step()); show(false); }
  else {
    // Words already in the top half of the file's first screen are shown from the file's top: set 72 px down, a
    // chapter's first words left its heading cut off under the toolbar.
    const y = r.top + window.scrollY;
    scrollPage(y < innerHeight / 2 ? 0 : Math.max(0, y - 72));
  }
}
function goOffset(o) {
  const p = nodeAt(o); if (!p) { page = 0; show(false); return; }
  const [n, k] = p;
  const r = rectOf(n, k, Math.min(n.length, k + 1)) || rectOf(n, 0, n.length) || n.parentElement.getBoundingClientRect();
  goRect(r);
}
function byText(v) {
  const norm = s => s.replace(/\s+/g, ' ').trim().toLowerCase(), want = norm(v);
  for (const el of document.body.querySelectorAll('h1,h2,h3,h4,h5,h6,p,div')) if (norm(el.textContent) === want) return el;
  return null;
}
function resolve(t) {
  if (t.kind === 'offset') return t.value;
  if (t.kind === 'anchor') return spots.has(t.value) ? spots.get(t.value)[0] : t.offset;
  if (t.kind === 'id') { const el = document.getElementById(t.value); return el ? wordsAt(el) : 0; }
  if (t.kind === 'text') { const el = byText(t.value); return el ? wordsAt(el) : 0; }
  return 0;
}
/* A link to a figure names an anchor just before its picture, and the first words after that are the caption under
   it: going to the words left the picture off the top of the screen. */
function figureAfter(el) {
  if (!el) return null;
  const words = texts().find(n => /\S/.test(n.data) && el.compareDocumentPosition(n) & Node.DOCUMENT_POSITION_FOLLOWING);
  const after = (a, b) => a === b || a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING;
  return [...document.body.querySelectorAll('img,svg,object,video,canvas')]
    .find(p => after(el, p) && (!words || p.compareDocumentPosition(words) & Node.DOCUMENT_POSITION_FOLLOWING)) || null;
}
function go(t) {
  if (t.kind === 'end') { if (paged()) { page = pages - 1; show(false); } else scrollPage(document.body.scrollHeight); }
  else if (t.kind === 'start') { page = 0; show(false); scrollPage(0); }
  else {
    // A figure highlighted itself has no words to go to: the picture is where it is.
    const pic = t.kind === 'anchor' && marked.find(m => m.id === t.value && m.img);
    if (pic) { goRect(pic.img.getBoundingClientRect()); aim = -1; return; }
    const o = resolve(t), fig = t.kind === 'id' && figureAfter(document.getElementById(t.value));
    if (fig) goRect(fig.getBoundingClientRect()); else goOffset(o);
    aim = o;
    // Headings from the contents, and bookmarks (a spot with no length); not highlights, which open their card.
    const s = t.kind === 'anchor' && spots.get(t.value);
    if (t.kind === 'id' || t.kind === 'text' || (s && s[0] === s[1])) land(o);
  }
}
function report() {
  // The chapter's words are gathered once for all it works out, and mid-slide it measures from where the page is.
  held = texts();
  if (sliding) sx = bands.getBoundingClientRect().left + page * step();
  try { tell(); } finally { held = null; if (sliding) sx = 0; }
}
function tell() {
  const off = firstVisible(), end = firstHidden(off); told = page;
  lastOffset = aim >= off && aim < end ? aim : off;
  // The section, the place saved for next time and a bookmark's are the kept word's: on a spread whose right-hand page starts a
  // chapter he went to, the first word is the facing page's, and the book reopened there, in the section before.
  let entry = -1, best = -1;
  for (const [id, o] of anchorOffs) if (o <= lastOffset && o >= best) { entry = id; best = o; }
  if (pin !== null) { entry = pin; best = anchorOffs.find(a => a[0] === pin)?.[1] ?? best; }
  const full = fullText();
  post({type: 'place', offset: off, kept: lastOffset, end, page, pages, entry, label: labelAt(off), atEnd: atEnd(),
        quote: full.slice(lastOffset, lastOffset + QUOTE), prefix: full.slice(Math.max(0, lastOffset - CTX), lastOffset),
        ...foot(off, end, best)});
}
/* Whether the file's last words are in front. */
const atEnd = () => paged() ? page === pages - 1 : innerHeight + scrollY >= document.body.scrollHeight - 2;
/* What the foot of a page needs: how many pages sit side by side, the printed page the last words on screen are on
   when the right-hand page holds any, and how many pages are left before the book's next section starts, if it starts
   in this file. The section is the one being read, which starts at `from`: a jump to a chapter that begins lower on
   the page counts on from its own heading, not from the one above it. */
function foot(off, end, from = off) {
  if (!paged()) return {};
  const cols = columns(), col = step() / cols;
  const last = cols > 1 && firstHidden(off, col) < end ? labelAt(end - 1) : null;
  const since = Math.max(off, from);
  const next = Math.min(...anchorOffs.filter(a => a[2] && a[1] > since).map(a => a[1]));
  let at = Math.ceil((extent + GAP - 1) / col);
  if (next < end) at = (page + 1) * cols;
  else if (isFinite(next)) {
    const p = nodeAt(next), r = p && rectOf(p[0], p[1], Math.min(p[0].length, p[1] + 1));
    if (!r) return {cols, last};
    at = Math.floor((r.left - sx + page * step() + 1) / col);
  }
  return {cols, last, left: Math.max(0, at - (page + 1) * cols), inFile: isFinite(next)};
}
// Scrolled, the place's line stays where it was on screen: put back at the top, a figure above it, whose picture has
// no words to be a place, went off the screen at every picture loaded and every change of theme.
function keep(fn) {
  // Where the place sits on screen is kept only while the page scrolls before and after. Switched from pages, it was
  // read off the paged layout, whose margin above is smaller, and the chapter's heading went up under the toolbar.
  const o = lastOffset, y = paged() || root.classList.contains('paged') ? null : topOf(o); fn(); apply();
  const now = paged() || y === null || y < 0 || y > innerHeight ? null : topOf(o);
  if (now === null) goOffset(o); else scrollPage(scrollY + now - y);
  aim = o; report();
}
function topOf(o) { const p = nodeAt(o); const r = p && rectOf(p[0], p[1], Math.min(p[0].length, p[1] + 1)); return r ? r.top : null; }
/* The printed page a character is on, from the book's own page breaks. */
function labelAt(o) { let label = null; for (const [b, l] of breaks) { if (b <= o) label = l; else break; } return label; }

/* Reflow: the text fades out, lays out again keeping the first word, and fades back in, so lines never visibly
   reshuffle. A resize waits until the window or sidebar stops moving; quick changes in a row reflow once. */
let reflowT = 0;
function fade(o, ms) { root.style.transition = `opacity ${ms}ms cubic-bezier(.23,1,.32,1)`; root.style.opacity = o; }
function reflow(wait) {
  fade(0, 80);
  clearTimeout(reflowT);
  reflowT = setTimeout(() => { keep(() => {}); requestAnimationFrame(() => fade(1, 180)); }, wait);
}

/* After a jump to a heading or a bookmark, its first line glows for a moment, so the eye knows where to start. */
function land(o) {
  setTimeout(() => {
    const p = nodeAt(o); if (!p) return;
    const [n, k] = p, c = rectOf(n, k, Math.min(n.length, k + 1)); if (!c || !n.parentElement) return;
    const el = n.parentElement.closest('p,li,h1,h2,h3,h4,h5,h6,blockquote,figcaption,div') || n.parentElement;
    const col = [...el.getClientRects()].find(r => c.left >= r.left - 1 && c.left <= r.right + 1) || c;
    const d = document.createElementNS('http://www.w3.org/1999/xhtml', 'div');
    d.style.cssText = `position:fixed;pointer-events:none;border-radius:6px;background:rgba(10,132,255,.14);
      left:${col.left - 6}px;top:${c.top - 3}px;width:${col.width + 12}px;height:${c.height + 6}px;
      transition:opacity 600ms cubic-bezier(.23,1,.32,1) 250ms`;
    root.appendChild(d);
    requestAnimationFrame(() => requestAnimationFrame(() => { d.style.opacity = 0; }));
    setTimeout(() => d.remove(), 1000);
  }, 60);
}

/* Anchors. A highlight or bookmark is saved as an offset plus its own words and a little text either side.
   When the offset no longer lands on those words (another reading engine, or a change in how the page counts
   its text), the words are found again, the copy whose surroundings match best and that sits nearest, and
   Swift is told the new offset. Spaces never count: block breaks and line breaks differ between engines. */
const CTX = 32, QUOTE = 48;
let spots = new Map();
// Spaces never count, nor the marks a formula is written out with (formula()), which the page's own text hasn't got.
const bare = s => (s || '').replace(/[\s\u00ad^_{}]+/g, '');
function fullText() { let f = ''; for (const t of texts()) f += t.data; return f; }
function shared(x, y, fromEnd) {
  let k = 0; const n = Math.min(x.length, y.length);
  while (k < n && (fromEnd ? x[x.length - 1 - k] === y[y.length - 1 - k] : x[k] === y[k])) k++;
  return k;
}
function relocate(full, a) {
  const want = bare(a.text);
  const re = new RegExp([...want].map(c => c.replace(/[.*+?^${}()|[\]\\\/-]/g, '\\$&')).join('[\\s\\u00ad^_{}]*'), 'g');
  const pre = bare(a.prefix), suf = bare(a.suffix);
  let best = null, score = -Infinity, m;
  while ((m = re.exec(full))) {
    const s = m.index, e = s + m[0].length;
    const sc = shared(bare(full.slice(Math.max(0, s - CTX * 2), s)), pre, true) + shared(bare(full.slice(e, e + CTX * 2)), suf, false)
      - Math.abs(s - a.start) / 1e5;
    if (sc > score) { score = sc; best = [s, e]; }
  }
  return best;
}
/* Finds each spot (a highlight has an end; a bookmark has only a start), and returns those it couldn't find. */
function anchor(list, full) {
  const fixes = [], lost = [];
  for (const a of list) {
    const want = bare(a.text), mark = a.end != null;
    const ok = !want || (mark ? bare(full.slice(a.start, a.end)) === want
                              : bare(full.slice(a.start, a.start + a.text.length * 2 + 16)).startsWith(want));
    let at = [a.start, mark ? a.end : a.start];
    if (!ok) { const f = relocate(full, a); if (!f) { lost.push(a.id); continue; } at = mark ? f : [f[0], f[0]]; }
    spots.set(a.id, at);
    if (ok && a.prefix != null) continue;
    const ctx = {id: a.id, start: at[0], prefix: full.slice(Math.max(0, at[0] - CTX), at[0])};
    fixes.push(mark ? {...ctx, end: at[1], suffix: full.slice(at[1], at[1] + CTX)} : {...ctx, quote: full.slice(at[0], at[0] + QUOTE)});
  }
  if (fixes.length || lost.length) post({type: 'anchors', fixes, lost});
}

/* Highlights, as Books draws them: each line a band of its meaning's ink with rounded ends and a hairline of paper
   between lines, and a note's marker at the start of a highlight that has one. The bands lie under the words, in a
   layer of their own beside the book that moves with the page; laid over the words and blended, they hid them while
   WebKit slid the page on a layer of its own. Words on a fill the book paints itself (a shaded box, a code listing)
   would hide a band under them, so there the engine paints the ink with the words, square-cornered, as it did
   everywhere before. */
const bands = document.createElementNS('http://www.w3.org/1999/xhtml', 'div');
bands.className = 'disce-bands';
const notes = document.createElementNS('http://www.w3.org/1999/xhtml', 'div');
notes.className = 'disce-notes';
root.append(bands, notes);
let marked = [];
const reg = {};
if (window.Highlight && CSS.highlights) for (const c of ['key', 'question', 'example', 'disagree']) { reg[c] = new Highlight(); CSS.highlights.set('hl-' + c, reg[c]); }
/* Whether words in this element sit on a fill the book paints, which would cover a band under them. */
function onFill(el, seen) {
  if (seen.has(el)) return seen.get(el);
  let fill = false;
  for (let e = el; e && e !== document.body && !fill; e = e.parentElement) {
    const s = getComputedStyle(e);
    fill = !/^(transparent|rgba\(0, 0, 0, 0\))$/.test(s.backgroundColor) || s.backgroundImage !== 'none';
  }
  seen.set(el, fill);
  return fill;
}
function rangeFor(a, b) { const p = nodeAt(a), q = nodeEnd(b); if (!p || !q) return null; const r = document.createRange(); r.setStart(p[0], p[1]); r.setEnd(q[0], q[1]); return r; }
function setHighlights(list) {
  hlRanges = []; marked = [];
  anchor(list.filter(h => !h.figure), fullText());
  const pages = [], gone = [];
  for (const h of list) {
    // A figure highlighted itself is found by its picture; of several the same, the nearest to where it was.
    if (h.figure) {
      const img = [...document.images, ...embedded()].filter(i => pathOf(i) === h.figure).map(i => [Math.abs(textAfter(i) - h.start), i])
        .sort((a, b) => a[0] - b[0])[0]?.[1];
      if (!img) { gone.push(h.id); continue; }
      const r = document.createRange(); r.selectNode(img);
      hlRanges.push([h.id, r]); marked.push({id: h.id, r, color: h.color, note: h.note, asked: h.asked, img});
      continue;
    }
    if (!spots.has(h.id)) continue;
    const [a, b] = spots.get(h.id), r = rangeFor(a, b); if (!r) continue;
    hlRanges.push([h.id, r]); marked.push({id: h.id, r, color: h.color, note: h.note, asked: h.asked});
    // A highlight saved without a page learns its own, from where its words start.
    const label = h.page == null && labelAt(a);
    if (label) pages.push([h.id, label]);
  }
  if (pages.length) post({type: 'pages', pages});
  if (gone.length) post({type: 'anchors', fixes: [], lost: gone});
  drawBands();
}
/* A highlight's lines: the boxes of its words, text by text (so a picture inside it gets no band), joined into one
   per line. A line takes the height of its widest piece, so a superscript doesn't raise it, and grows into the line
   spacing to a hairline short of the next. */
function linesOf(m, all, spacing, fills) {
  const r = m.r, lines = [], i = all.indexOf(r.startContainer), j = all.indexOf(r.endContainer);
  let head = null;
  if (i < 0 || j < 0) return {lines, head};
  for (let k = i; k <= j; k++) {
    const n = all[k], a = n === r.startContainer ? r.startOffset : 0, b = n === r.endContainer ? r.endOffset : n.length;
    const el = n.parentElement;
    if (a >= b || !el || !/\S/.test(n.data.slice(a, b))) continue;
    const s = document.createRange(); s.setStart(n, a); s.setEnd(n, b);
    head = head || [...s.getClientRects()].find(q => q.width >= 1);
    if (onFill(el, fills)) { if (reg[m.color]) reg[m.color].add(s); continue; }
    if (!spacing.has(el)) spacing.set(el, parseFloat(getComputedStyle(el).lineHeight) || 0);
    for (const q of s.getClientRects()) {
      if (q.width < 1 || q.height < 1) continue;
      const pad = Math.max(0, ((spacing.get(el) || q.height) - q.height) / 2 - 0.5), last = lines[lines.length - 1];
      if (last && Math.min(last.b, q.bottom) - Math.max(last.t, q.top) > Math.min(last.b - last.t, q.height) / 2
          && q.left <= last.r + S.size && q.right >= last.l - S.size) {
        last.l = Math.min(last.l, q.left); last.r = Math.max(last.r, q.right);
        if (q.width > last.w) Object.assign(last, {t: q.top, b: q.bottom, w: q.width, pad});
      } else lines.push({l: q.left, r: q.right, t: q.top, b: q.bottom, w: q.width, pad});
    }
  }
  return {lines, head};
}
/* A highlight's stretches outside the ones kept inside it, which are drawn in their own colours, not over this one. */
function around(m) {
  const S2S = Range.START_TO_START, E2E = Range.END_TO_END, out = [];
  const inner = marked.filter(n => { if (n === m || n.img || n.color === m.color) return false;
    const a = m.r.compareBoundaryPoints(S2S, n.r), b = m.r.compareBoundaryPoints(E2E, n.r); return a <= 0 && b >= 0 && (a || b); })
    .sort((a, b) => a.r.compareBoundaryPoints(S2S, b.r));
  let r = m.r.cloneRange(), cutStart = false;
  for (const n of inner) {
    if (r.compareBoundaryPoints(E2E, n.r) < 0 || r.comparePoint(n.r.endContainer, n.r.endOffset) < 0) continue;
    if (r.comparePoint(n.r.startContainer, n.r.startOffset) > -1) {
      const p = r.cloneRange(); p.setEnd(n.r.startContainer, n.r.startOffset);
      if (!p.collapsed) out.push({r: p, cutStart, cutEnd: true});
    }
    r.setStart(n.r.endContainer, n.r.endOffset); cutStart = true;
  }
  if (!r.collapsed) out.push({r, cutStart, cutEnd: false});
  return out;
}
function drawBands() {
  bands.textContent = ''; notes.textContent = ''; Object.values(reg).forEach(h => h.clear());
  if (!marked.length) return;
  const o = bands.getBoundingClientRect(), all = texts(), spacing = new Map(), fills = new Map();
  const x = 'http://www.w3.org/1999/xhtml';
  for (const m of marked) {
    // A picture is framed just inside its edges, over it: a band would lie hidden under it, and a frame outside it
    // is cut off where the picture fills its column.
    const q = m.img && m.img.getBoundingClientRect();
    if (q) {
      const d = document.createElementNS(x, 'div');
      d.className = 'disce-frame';
      d.style.cssText = `left:${q.left - o.left}px;top:${q.top - o.top}px;width:${q.width}px;height:${q.height}px;border-color:${S.marks[m.color]}`;
      notes.appendChild(d);
    }
    let lines = [], head = null;
    if (q) head = {left: q.left, top: q.top, height: 15};
    else for (const p of around(m)) {
      const got = linesOf({r: p.r, color: m.color}, all, spacing, fills), n = got.lines.length;
      // Where it meets a highlight inside it, its band stops at the other's edge instead of running under it:
      // three for the bands' own edges and one for WebKit rounding a box within a line outwards.
      if (n && p.cutStart) got.lines[0].l += 4;
      if (n && p.cutEnd) got.lines[n - 1].r -= 4;
      lines.push(...got.lines.filter(x => x.r > x.l - 3)); head = head || got.head;
    }
    for (const ln of lines) {
      const d = document.createElementNS(x, 'div');
      d.style.cssText = `left:${ln.l - o.left - 1.5}px;top:${ln.t - ln.pad - o.top}px;width:${ln.r - ln.l + 3}px;`
        + `height:${ln.b - ln.t + 2 * ln.pad}px;background:${S.marks[m.color]}`;
      bands.appendChild(d);
    }
    if (!(m.note || m.asked) || !head) continue;
    // In the margin right of the text, level with the first line, as Books marks a note.
    let right;
    if (paged()) {
      const cols = columns(), w = (innerWidth - (cols - 1) * GAP) / cols, pitch = w + GAP;
      right = Math.floor((head.left - o.left) / pitch) * pitch + w - STRIP;
    } else {
      const n = m.img || m.r.startContainer, block = (n.nodeType === 1 ? n : n.parentElement).closest('p,li,dd,blockquote,div,section,body');
      right = block.getBoundingClientRect().right - o.left - parseFloat(getComputedStyle(block).paddingRight);
    }
    const top = head.top - o.top + (head.height - 15) / 2, left = right + (paged() ? 6 : 10);
    if (m.note) {
      const b = document.createElementNS(x, 'button');
      b.className = 'disce-note'; b.dataset.id = m.id; b.title = 'Open Note'; b.setAttribute('aria-label', 'Open Note');
      b.style.cssText = `left:${left}px;top:${top}px;background:${S.dots[m.color]}`;
      notes.appendChild(b);
    }
    // A passage asked about: a dot in the question's blue, under the note's marker when it has one.
    if (m.asked) {
      const b = document.createElementNS(x, 'button');
      b.className = 'disce-ask' + (m.id === askOpen ? ' open' : ''); b.dataset.id = m.id;
      b.title = 'Open Your Question'; b.setAttribute('aria-label', 'Open Your Question');
      b.style.cssText = `left:${left}px;top:${top + (m.note ? 18 : 0)}px`;
      notes.appendChild(b);
    }
  }
}
document.addEventListener('click', e => {
  const b = e.target.closest && e.target.closest('.disce-note'); if (!b) return;
  e.preventDefault(); e.stopPropagation();
  T.reveal(b.dataset.id);
}, true);
document.addEventListener('click', e => {
  const b = e.target.closest && e.target.closest('.disce-ask'); if (!b) return;
  e.preventDefault(); e.stopPropagation();
  const h = hlRanges.find(x => x[0] === b.dataset.id);
  if (h) post({type: 'tapAsk', id: b.dataset.id, rect: box(h[1])});
}, true);
/* The passage whose glass is open has no dot meanwhile: the glass folds into it as it closes. */
let askOpen = null;
T.askOpen = id => { askOpen = id; for (const b of notes.querySelectorAll('.disce-ask')) b.classList.toggle('open', b.dataset.id === id); };
/* Words' lines on screen, one box a line: a line's pieces, as round a formula, are joined. */
function lineBoxes(r) {
  const out = [];
  for (const q of r.getClientRects()) {
    if (q.width <= 1 || q.height <= 1 || q.right <= 0 || q.left >= innerWidth || q.bottom <= 0 || q.top >= innerHeight) continue;
    const l = out.find(b => Math.abs(b[1] - q.top) < 4 && q.left <= b[0] + b[2] + 30 && q.right >= b[0] - 30);
    if (!l) { out.push([q.left, q.top, q.width, q.height]); continue; }
    const x = Math.min(l[0], q.left), y = Math.min(l[1], q.top);
    l[2] = Math.max(l[0] + l[2], q.right) - x; l[3] = Math.max(l[1] + l[3], q.bottom) - y; l[0] = x; l[1] = y;
  }
  return out;
}
/* The lines of a highlight, or of the words selected for null. */
T.askLines = id => {
  const h = id && hlRanges.find(x => x[0] === id), s = getSelection();
  const r = h ? h[1] : s.rangeCount && !s.isCollapsed ? s.getRangeAt(0) : null;
  return r ? lineBoxes(r) : [];
};
/* A quote's lines where they are on screen, found as T.spot finds them. It never moves the page. */
T.quoteLines = (o, text) => {
  const f = relocate(fullText(), {text, start: o, prefix: '', suffix: ''}), r = f && rangeFor(f[0], f[1]);
  return r ? lineBoxes(r) : [];
};
/* A range's or an element's box, in the page's coordinates. */
/* Where words sit on this page: the union of their line boxes, leaving out empty boxes and any on the pages either
   side (a triple-click's range runs on into the next page's first paragraph, laid out off screen). Words that run
   from the foot of one page side by side onto the top of the next keep to one page: the one with the point clicked,
   else the one they end on. Both together would make a box the height of the window, with no room above or below
   it for the capsule or a card. */
const box = (r, at) => {
  let q = [...r.getClientRects()].filter(x => x.width > 1 && x.height > 1
    && x.right > 0 && x.left < innerWidth && x.bottom > 0 && x.top < innerHeight);
  if (!q.length) { const b = r.getBoundingClientRect(); return [b.left, b.top, b.width, b.height]; }
  const ref = (at && q.find(x => at[0] >= x.left && at[0] <= x.right && at[1] >= x.top && at[1] <= x.bottom)) || q[q.length - 1];
  // The page a line is on, by its middle. Kept to lines across from the last one instead, words from a first line's
  // end to the next line's start lost their first line, and the capsule sat on top of it.
  const col = paged() ? step() / columns() : Infinity, on = x => Math.floor((x.left + x.right) / 2 / col);
  q = q.filter(x => on(x) === on(ref));
  const l = Math.min(...q.map(x => x.left)), t = Math.min(...q.map(x => x.top));
  return [l, t, Math.max(...q.map(x => x.right)) - l, Math.max(...q.map(x => x.bottom)) - t];
};

/* Books embed drawings as objects, sized in the book's own units. Narrowed to a column, one keeps its shape. */
const embedded = () => [...document.querySelectorAll('object.disce-drawing')];
function drawings() {
  for (const o of document.querySelectorAll('object')) {
    if (/^image\//.test(o.type) || /\.(svg|png|jpe?g|gif)$/i.test(pathOf(o))) o.classList.add('disce-drawing');
    const w = o.style.width || o.getAttribute('width') || '', h = o.style.height || o.getAttribute('height') || '';
    const unit = s => s.trim().replace(/^[\d.]+/, '');
    if (parseFloat(w) > 0 && parseFloat(h) > 0 && unit(w) === unit(h) && unit(w) !== '%') {
      o.style.width = /[a-z]/i.test(w) ? w : w + 'px'; o.style.aspectRatio = `${parseFloat(w)} / ${parseFloat(h)}`; o.style.height = 'auto';
    }
    const look = () => {
      const d = o.contentDocument; o.classList.toggle('disce-lines', !!d && d.documentElement?.localName === 'svg' && !d.querySelector('image'));
      // WebKit hands a right click to the drawing even so, and opens its own menu there; the page takes it instead.
      if (d && o.classList.contains('disce-drawing')) d.oncontextmenu = e => {
        e.preventDefault();
        const q = o.getBoundingClientRect();
        o.dispatchEvent(new MouseEvent('contextmenu', {bubbles: true, cancelable: true, clientX: q.left + e.clientX, clientY: q.top + e.clientY}));
      };
    };
    o.addEventListener('load', look); look();
  }
}

T.start = o => {
  /* The browser hyphenates only words whose language it knows. Many books name it in their package and not on
     their pages, and without it justified lines open wide gaps between words. */
  if (o.lang && !root.lang && !root.getAttribute('xml:lang') && !document.body?.lang) root.lang = o.lang;
  // The story's last file has no chapter after it: its end is said at the page's foot instead, in the room the button
  // kept clear under the last words.
  if (o.last) next.style.visibility = 'hidden';
  drawings(); S = o.settings; apply();
  anchorOffs = o.anchors.map(a => [a[0], a[1] === 'start' ? 0 : resolve({kind: a[1], value: a[2]}), a[3]]);
  breaks = [...document.querySelectorAll('[role~="doc-pagebreak"],[id^="pg_"]')]
    .map(el => [textAfter(el), el.getAttribute('aria-label') || el.getAttribute('title') || el.id.replace(/^pg_/, '')]);
  spots = new Map();
  showList = o.showMe || []; showMarks();
  setHighlights(o.highlights);
  anchor(o.bookmarks || [], fullText());
  pin = o.entry ?? null; go(o.target); started = true; report();
  const relayout = () => keep(() => {});
  document.fonts && document.fonts.ready.then(relayout);
  for (const img of document.images) if (!img.complete) img.addEventListener('load', relayout, {once: true});
  // A drawing the book gives no size takes its own once it loads.
  for (const o of embedded()) if (!o.style.aspectRatio) o.addEventListener('load', relayout, {once: true});
};
// A new theme or layout is laid out at once: the window fades from the old page to the new one, as in Books, and a
// fade of the words inside it blinked them out and back. A new size or font still fades, since nothing else does.
T.settings = s => {
  const type = ['size', 'serif', 'lh'].some(k => s[k] !== S[k]);
  S = s;
  if (type) reflow(80); else { clearTimeout(reflowT); keep(() => {}); fade(1, 0); }
};
T.goTo = (t, entry) => { pin = entry ?? null; go(t); report(); };
/* A note's mark grows in when its first letter is typed, not each time the marks are drawn. */
T.highlights = list => {
  const noteless = new Set(marked.filter(m => !m.note).map(m => m.id));
  setHighlights(list);
  for (const b of notes.querySelectorAll('.disce-note')) if (noteless.has(b.dataset.id)) b.classList.add('new');
};
/* The words between two offsets, as a selection of them would read. */
T.words = (a, b) => { const r = rangeFor(a, b); return r ? formulas(r.toString(), r).replace(/\s+/g, ' ').trim() : ''; };
/* Search: the nth match of the pattern in this file's text, marked and brought on screen. */
let finder = null;
if (window.Highlight && CSS.highlights) { finder = new Highlight(); CSS.highlights.set('hl-find', finder); }
T.find = (pattern, n) => {
  let full = ''; for (const t of texts()) full += t.data;
  const re = new RegExp(pattern, 'gi'); let m, k = 0;
  while ((m = re.exec(full))) { if (!m[0].length) { re.lastIndex++; continue; } if (k++ === n) break; }
  if (!m) return;
  const r = rangeFor(m.index, m.index + m[0].length); if (!r) return;
  if (finder) { finder.clear(); finder.add(r); }
  const q = r.getClientRects(); if (q.length) goRect(q[0]);
  report();
};
T.clearFind = () => { if (finder) finder.clear(); };
/* A citation from practice: go to the cited words and light them in Key Idea yellow for a moment, so the eye lands
   on them; then the wash fades and the page is only the book again. The words are found near their offset, as a
   saved highlight is, so a sentence that starts before the offset still lights from its first word. */
T.spot = (o, text) => {
  pin = null;
  const f = relocate(fullText(), {text, start: o, prefix: '', suffix: ''});
  const r = f && rangeFor(f[0], f[1]);
  if (!r) { go({kind: 'offset', value: o}); land(o); report(); return; }
  const first = r.getClientRects()[0]; if (first) goRect(first);
  report();
  requestAnimationFrame(() => {
    const ease = 'cubic-bezier(.23,1,.32,1)';
    for (const q of r.getClientRects()) {
      if (q.width < 2) continue;
      const d = document.createElementNS('http://www.w3.org/1999/xhtml', 'div');
      d.style.cssText = `position:fixed;pointer-events:none;border-radius:4px;background:rgba(255,204,0,.36);
        mix-blend-mode:multiply;left:${q.left - 2}px;top:${q.top - 1}px;width:${q.width + 4}px;height:${q.height + 2}px;
        opacity:0;transition:opacity 220ms ${ease}`;
      root.appendChild(d);
      requestAnimationFrame(() => { d.style.opacity = 1; });
      // Held long enough to read the first line, then a slower fade than its arrival.
      setTimeout(() => { d.style.transition = `opacity 900ms ${ease}`; d.style.opacity = 0; }, 1400);
      setTimeout(() => d.remove(), 2500);
    }
  });
};
/* Show Me: a coral mark after the sentence a figure's explanation ends on. It holds no text, so offsets and
   highlights don't move; it eases in, with one ring, the first time it comes into view. */
let showList = [];
const seen = new IntersectionObserver(es => { for (const e of es) if (e.isIntersecting) { e.target.classList.add('in'); seen.unobserve(e.target); } });
function showMarks() {
  // One already in its place stays as it is, so a figure coming elsewhere doesn't make it arrive again.
  const key = s => s.id + '|' + s.at + '|' + !!s.coming, there = new Set(), wanted = new Set(showList.map(key));
  for (const b of document.querySelectorAll('.disce-show')) wanted.has(b.dataset.key) ? there.add(b.dataset.key) : b.remove();
  for (const s of showList) {
    if (there.has(key(s))) continue;
    let p = nodeEnd(s.at); if (!p) continue;
    // A triple-clicked paragraph ends in the gap after it, outside it: the button goes after its last word instead.
    const a = texts(); let i = a.indexOf(p[0]);
    while (i > 0 && !p[0].data.slice(0, p[1]).trim()) { i--; p = [a[i], a[i].length]; }
    // After the sentence's own full stop or closing quote, which the saved place stops short of.
    while (p[1] < p[0].length && /[.?!,;:)\]"'\u201D\u2019]/.test(p[0].data[p[1]])) p[1]++;
    const b = document.createElementNS('http://www.w3.org/1999/xhtml', 'button');
    b.className = 'disce-show'; b.dataset.id = s.id; b.dataset.key = key(s);
    b.title = s.coming ? 'Show Me is drawing this' : 'Show Me: ' + s.title;
    // Not `disabled`, which would keep its tooltip from showing.
    if (s.coming) { b.classList.add('coming'); b.setAttribute('aria-disabled', 'true'); }
    b.setAttribute('aria-label', b.title);
    const r = document.createRange(); r.setStart(p[0], p[1]); r.insertNode(b);
    seen.observe(b);
  }
}
T.showMe = list => { showList = list; if (started) keep(showMarks); };
/* The page about to narrow for the Show Me pane keeps the figure's sentence in view, not the first word on screen. */
T.hold = o => { lastOffset = o; };
document.addEventListener('click', e => {
  const b = e.target.closest && e.target.closest('.disce-show'); if (!b) return;
  e.preventDefault(); e.stopPropagation();
  if (!b.classList.contains('coming')) post({type: 'showMe', id: b.dataset.id});
}, true);
T.reveal = id => { const h = hlRanges.find(x => x[0] === id); if (h) post({type: 'tapHighlight', id, rect: box(h[1])}); };
/* The words selected, painted as a highlight of their own, so they stay lit while the ask field beside them takes
   the keys: WebKit paints no selection in a page that isn't focused. The page's own selection paints nothing
   meanwhile, or the two would darken each other. A new drag lets go first. */
let lit = null;
if (window.Highlight && CSS.highlights) { lit = new Highlight(); CSS.highlights.set('hl-lit', lit); }
T.keepLit = (a, b) => {
  const r = lit && rangeFor(a, b);
  if (!r) return;
  lit.clear(); lit.add(r); document.documentElement.classList.add('disce-holding');
};
T.letGo = () => { if (lit) lit.clear(); document.documentElement.classList.remove('disce-holding'); };
document.addEventListener('mousedown', e => { if (e.button === 0) T.letGo(); });
T.clearSelection = () => { getSelection().removeAllRanges(); T.letGo(); };
/* A key or a click turns a page on the same spring as a swipe that let go, from wherever the page is now and at
   its speed, so pressing again mid-slide carries straight on into the next page instead of restarting. */
function turn(dir) {
  pin = null;
  if (!paged() || page + dir < 0 || page + dir >= pages) return post({type: 'edge', dir});
  const v = catchPage(); page += dir; sx += dir * step(); springHome(v);
}
T.next = () => turn(1);
T.prev = () => turn(-1);
/* The next chapter arriving after the last page of this one (or the one before, going back): it comes in from the
   side the reader is heading, on the spring a page turn uses, while Swift slides the old page's picture away. */
T.enter = dir => {
  if (!paged()) return post({type: 'entered', dir});
  slide(dir * step());
  // Once the new page is laid out beside the old one and on screen (WebKit shows a frame a beat after it paints it),
  // both start moving together.
  requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(() => { post({type: 'entered', dir}); springHome(0); }, 24)));
};
/* A turn past the book's first or last page: the page settles back where it was. */
T.settle = () => { if (paged() && sx) springHome(0); };

window.addEventListener('resize', () => { if (!started) return; if (paged()) reflow(150); else keep(() => {}); });
let scrollT;
/* The reader scrolling moves the words out from under the capsule and card, so Swift closes them, once a scroll. */
window.addEventListener('scroll', () => {
  if (!started) return;
  if (paged()) { if (scrollX || scrollY) window.scrollTo(0, 0); return; }
  if (!scrolling && window.scrollY !== still) { scrolling = true; post({type: 'scrolled'}); }
  pin = null; clearTimeout(scrollT); scrollT = setTimeout(() => { scrolling = false; report(); }, 150);
});

document.addEventListener('keydown', e => {
  if (e.metaKey || e.ctrlKey || e.altKey) return;
  const k = e.key;
  if (k === 'Escape') { post({type: 'deselect'}); return; }
  // ⇧ and an arrow grow or shrink what he selected, as everywhere on a Mac; the menu follows on keyup.
  if (e.shiftKey && k.startsWith('Arrow') && !getSelection().isCollapsed) return;
  if (paged()) {
    if (k === 'ArrowRight' || k === 'ArrowDown' || k === 'PageDown' || (k === ' ' && !e.shiftKey)) { e.preventDefault(); T.next(); }
    else if (k === 'ArrowLeft' || k === 'ArrowUp' || k === 'PageUp' || (k === ' ' && e.shiftKey)) { e.preventDefault(); T.prev(); }
  } else {
    if (k === 'ArrowRight' || (k === ' ' && !e.shiftKey && atEnd())) { e.preventDefault(); post({type: 'edge', dir: 1}); }
    else if (k === 'ArrowLeft') { e.preventDefault(); post({type: 'edge', dir: -1}); }
  }
});

/* A trackpad swipe, sent by Swift with the fingers' own phases: the page follows the fingers one to one, resists
   past a chapter's first and last page, and when they lift it springs, at their speed, to the page they were
   heading for (critically damped, response 0.3 s). A swipe can catch the page mid-spring. */
const rubber = (x, d) => (x * d * 0.55) / (d + 0.55 * Math.abs(x));
function slide(x) {
  sx = x; place(`translateX(${-page * step() + x}px)`, 'none');
}
function limit(x) {
  const w = step();
  if ((x > 0 && page === 0) || (x < 0 && page === pages - 1)) return rubber(x, w);
  return Math.max(-w, Math.min(w, x));
}
/* The page springs home from where it is, at speed `v`. The whole way is worked out here and handed to WebKit to play:
   moved by the script a frame at a time, the page was painted again for each. */
const K = 2 * Math.PI / 0.3;
function springHome(v) {
  const from = sx, c = v + K * from;
  const at = t => (from + c * t) * Math.exp(-K * t), speed = t => (c - K * (from + c * t)) * Math.exp(-K * t);
  const rest = -page * step(), frames = [];
  let end = 0, half = 0;
  for (; end < 2; end += 1 / 60) {
    const x = at(end);
    if (Math.abs(x) < 0.5 && Math.abs(speed(end)) < 8) break;
    if (Math.abs(x) >= step() / 2) half = end + 1 / 60;
    frames.push({transform: `translateX(${rest + x}px)`});
  }
  slide(0);
  if (!frames.length) { report(); return; }
  frames.push({transform: `translateX(${rest}px)`});
  const plays = [document.body, bands, notes].map(e => e.animate(frames, end * 1000));
  // The contents marker moves once the new page is more than halfway in, while it is still arriving; the spring's
  // last half second of settling is too slight to see, and waiting for it made the marker lag behind the page.
  const landing = setTimeout(() => { if (told !== page) report(); }, half * 1000);
  const me = sliding = {
    now: () => { const t = (plays[0].currentTime || 0) / 1000; return [at(t), speed(t)]; },
    stop: () => { sliding = null; clearTimeout(landing); for (const p of plays) p.cancel(); },
  };
  // Measured again at rest: on a page still moving, the first word can come out a letter or two on.
  plays[0].onfinish = () => { if (sliding !== me) return; me.stop(); report(); };
}
/* Stops the page where it is on its way home, and says how fast it was going. */
function catchPage() {
  if (!sliding) return 0;
  const [x, v] = sliding.now(); slide(x); return v;
}
T.swipeBegin = () => { if (!paged()) return; catchPage(); raw = sx; };
T.swipeMove = d => { if (!paged()) return; raw += d; slide(limit(raw)); };
T.swipeEnd = v => {
  if (!paged()) return;
  const w = step(), aim = sx + v * 0.1;  // where the fingers were heading (Apple's projection, rate 0.99)
  // An eighth of a page is enough, and so is a flick the way they were already moving, however short.
  const flick = Math.abs(v) > 300 && Math.sign(v) === Math.sign(sx);
  const dir = Math.abs(aim) > w * 0.12 || flick ? (aim > 0 ? -1 : 1) : 0;
  // Past the chapter's edge the next chapter takes over from where the fingers left the page.
  if (dir && (page + dir < 0 || page + dir >= pages)) { post({type: 'edge', dir}); return; }
  if (dir) { pin = null; page += dir; sx += dir * w; }
  springHome(v);
};

/* A mouse wheel turns one page per notch. */
let acc = 0, lock = 0;
document.addEventListener('wheel', e => {
  if (!paged()) return; e.preventDefault();
  const now = Date.now(); if (now < lock) { acc = 0; return; }
  acc += Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;
  if (Math.abs(acc) > 40) { acc > 0 ? T.next() : T.prev(); acc = 0; lock = now + 300; }
}, {passive: false});

/* A note marker (\u201C2\u201D, \u201C*\u201D) opens its note in place; Swift decides whether the target really is a note
   and follows the link as usual when it isn't. */
function noteLink(el) {
  const a = el && el.closest && el.closest('a[href*="#"]'); if (!a) return null;
  const kind = (a.getAttribute('role') || '') + ' ' + (a.getAttributeNS('http://www.idpf.org/2007/ops', 'type') || '');
  const mark = a.textContent.trim();
  return /noteref/.test(kind) || (mark.length > 0 && mark.length <= 4 && /^[\[(]?[0-9*\u2020\u2021\u00a7a-z]+[\])]?$/i.test(mark)) ? a : null;
}
document.addEventListener('click', e => {
  const a = noteLink(e.target); if (!a) return;
  e.preventDefault(); e.stopPropagation();
  post({type: 'note', href: a.href, marker: a.textContent.trim().replace(/[\[\]()]/g, ''), rect: box(a)});
}, true);

/* A figure opens large with its caption; Swift grows it out of this rectangle. */
function captionEl(img) {
  const f = img.closest('figure'), fc = f && f.querySelector('figcaption');
  if (fc) return fc;
  // Some publishers caption a figure with a heading or a paragraph of no telling class, which its words tell:
  // "Figure 2. The cache" or "Figure 2 The cache", but not a paragraph that begins "Figure 2 shows".
  const named = /^\s*(?:Figure|FIGURE|Fig\.?|FIG\.?|Exhibit|Chart|Diagram)\s*[A-Z]?[\d.\-\u2013]*\d[a-z]?(?:[.:)](?!\d)|\s*$|\s+[^a-z\s])/;
  for (let n = img; n && n !== document.body; n = n.parentElement) {
    const s = n.nextElementSibling; if (!s) continue;
    return /caption/i.test(s.className) || (named.test(s.textContent) && s.textContent.length < 1000) ? s : null;
  }
  return null;
}
function captionOf(img) {
  const c = captionEl(img);
  return c ? c.textContent.replace(/\s+/g, ' ').trim() : altOf(img);
}
/* An image names its file and describes itself in one way, a drawing embedded as an object in another. */
const srcOf = img => img.src || img.data || '';
const altOf = img => (img.alt ?? (img.getAttribute('aria-label') || img.title)).trim();
const pathOf = img => { try { return decodeURIComponent(new URL(srcOf(img)).pathname).slice(1); } catch { return ''; } };
/* What a highlight of a figure lies on: its caption's words or, with none, its own place among the words. */
function figureWords(img) {
  const c = captionEl(img), full = fullText(), rect = box(img), src = srcOf(img), alt = altOf(img);
  if (c && c.textContent.trim()) {
    const r = document.createRange(); r.selectNodeContents(c);
    let start = offsetOf(r.startContainer, r.startOffset), end = offsetOf(r.endContainer, r.endOffset);
    while (start < end && /\s/.test(full[start])) start++;
    while (end > start && /\s/.test(full[end - 1])) end--;
    if (end > start) return {src, rect, alt, start, end, text: full.slice(start, end).replace(/\s+/g, ' '), page: labelAt(start),
      prefix: full.slice(Math.max(0, start - CTX), start), suffix: full.slice(end, end + CTX)};
  }
  const start = textAfter(img);
  return {src, rect, alt, start, end: start, page: labelAt(start)};
}
/* The picture under the pointer. A drawing lets the mouse through to what holds it, so it is found by where it is. */
function pictureAt(e) {
  const el = e.target;
  return !el || !el.closest ? null : el.closest('img') || embedded().find(o => {
    const q = el.contains(o) && o.getBoundingClientRect();
    return q && e.clientX >= q.left && e.clientX <= q.right && e.clientY >= q.top && e.clientY <= q.bottom;
  }) || null;
}
const figureAt = e => { const img = pictureAt(e); return img && !img.closest('a') ? img : null; };
document.addEventListener('click', e => {
  const img = figureAt(e); if (!img || !getSelection().isCollapsed) return;
  e.preventDefault();
  post({type: 'figure', caption: captionOf(img), lines: img.classList.contains('disce-lines'), ...figureWords(img)});
}, true);

/* Selection and taps on highlights go to Swift, which draws the capsule over the page. */
let mx = 0, my = 0;
/* A drag that starts or ends inside a word takes the whole word. Keyboard selection is left alone, so
   shift-arrows still move one letter at a time. */
const wordChar = /[\p{L}\p{N}]/u;
function wholeWords(s, r) {
  const a = r.startContainer, b = r.endContainer;
  let i = r.startOffset, j = r.endOffset;
  // A drag that begins or ends on the space between words doesn't take the space.
  if (a.nodeType === 3) while (i < a.data.length && /\s/.test(a.data[i]) && (a !== b || i < j - 1)) i++;
  if (b.nodeType === 3) while (j > 0 && /\s/.test(b.data[j - 1]) && (a !== b || j > i + 1)) j--;
  if (a.nodeType === 3 && wordChar.test(a.data[i] || '')) while (i > 0 && wordChar.test(a.data[i - 1])) i--;
  if (b.nodeType === 3 && wordChar.test(b.data[j - 1] || '')) while (j < b.data.length && wordChar.test(b.data[j])) j++;
  if (i === r.startOffset && j === r.endOffset) return;
  r.setStart(a, i); r.setEnd(b, j);
  s.removeAllRanges(); s.addRange(r);
}
/* A formula as a line of text, as TeX writes it: SICP's "n²" is MathML, whose every letter and digit the page reads out
   on a line of its own, so a highlight's words were "requiring \nn\n2\n steps". Only marks bare() leaves out are
   added, so the words still match the page's. */
function formula(el) {
  const kids = [...el.children].map(formula), wrap = t => t.length > 1 ? `{${t}}` : t;
  switch (el.localName) {
    case 'mi': case 'mn': case 'mo': case 'mtext': case 'ms': return el.textContent.trim();
    case 'msup': return kids[0] + '^' + wrap(kids[1] || '');
    case 'msub': return kids[0] + '_' + wrap(kids[1] || '');
    case 'msubsup': return kids[0] + '_' + wrap(kids[1] || '') + '^' + wrap(kids[2] || '');
    case 'annotation': case 'annotation-xml': return '';
    case 'semantics': return kids[0] || '';
    default: return kids.join('');
  }
}
/* The selected words, a paragraph a line, each formula written out on its line. The page reads a formula's pieces
   in turn, so each formula whole in the words is found by its pieces, in order, and put back as one. */
function said(s, r) { return formulas(s.toString(), r).trim().replace(/[ \t]*\n(?:[ \t]*\n)+/g, '\n'); }
/* `text`, the words of range `r` as the page read them out, with each formula whole in it written out. */
function formulas(text, r) {
  const maths = [...document.body.querySelectorAll('math')].filter(m => r.intersectsNode(m));
  let at = 0;
  for (const m of maths) {
    const whole = r.comparePoint(m, 0) >= 0 && r.comparePoint(m, m.childNodes.length) <= 0;
    const bits = [...m.querySelectorAll('mi,mn,mo,mtext,ms')].map(e => e.textContent.trim()).filter(Boolean);
    if (!whole || !bits.length) continue;
    const esc = b => b.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const re = new RegExp('\\s*' + bits.map(esc).join('\\s*') + '\\s*', 'g');
    re.lastIndex = at;
    const found = re.exec(text); if (!found) continue;
    const before = text.slice(0, found.index), after = text.slice(found.index + found[0].length);
    // A space either side only where the book has one: "requiring n^2 steps", but "Θ(n^2)".
    const spaced = n => n && n.nodeType === Node.TEXT_NODE && /\s/.test(n.data);
    const lead = /\S$/.test(before) && spaced(m.previousSibling) && /\s$/.test(m.previousSibling.data) ? ' ' : '';
    const tail = /^\S/.test(after) && spaced(m.nextSibling) && /^\s/.test(m.nextSibling.data) ? ' ' : '';
    const put = lead + formula(m) + tail;
    text = before + put + after; at = before.length + put.length;
  }
  return text;
}
/* The words last reported as selected. A right click can select a word by itself, which isn't his selection. */
let picked = null;
function sel(fromMouse) {
  const s = getSelection();
  picked = null;
  if (!s.rangeCount || s.isCollapsed || !s.toString().trim()) {
    // A drag that took only the break after a heading left it painted as a bar under the heading, with no menu and
    // nothing to clear it. Shift and an arrow keep theirs: the next press grows it on to the words.
    if (fromMouse && s.rangeCount && !s.isCollapsed) s.removeAllRanges();
    if (fromMouse) for (const [id, r] of [...hlRanges].reverse()) for (const q of r.getClientRects())
      if (mx >= q.left && mx <= q.right && my >= q.top && my <= q.bottom) return post({type: 'tapHighlight', id, rect: box(r, [mx, my])});
    return post({type: 'deselect'});
  }
  const r = s.getRangeAt(0);
  if (fromMouse) wholeWords(s, r);
  const start = offsetOf(r.startContainer, r.startOffset), end = offsetOf(r.endContainer, r.endOffset), full = fullText();
  picked = [start, end];
  // A paragraph a line: the page reads out a blank line between paragraphs, and more where a heading breaks its
  // lines, which left the sidebar and a highlight's card with empty lines where the words should be. A line of
  // code keeps its indent.
  post({type: 'select', text: said(s, r), start, end, rect: box(r), page: labelAt(start),
        prefix: full.slice(Math.max(0, start - CTX), start), suffix: full.slice(end, end + CTX)});
}
/* A right click opens Disce's menu for the highlight or selection under it, and no menu anywhere else. */
document.addEventListener('contextmenu', e => {
  e.preventDefault();
  // A picture that is a link has a figure's menu too; only a click follows it.
  const img = pictureAt(e);
  if (img) return post({type: 'figureContext', ...figureWords(img), x: e.clientX, y: e.clientY});
  // Words he selected inside a highlight come before the highlight around them.
  const own = getSelection().rangeCount && getSelection().getRangeAt(0);
  if (picked && own && offsetOf(own.startContainer, own.startOffset) === picked[0] && offsetOf(own.endContainer, own.endOffset) === picked[1]
      && [...own.getClientRects()].some(q => e.clientX >= q.left && e.clientX <= q.right && e.clientY >= q.top && e.clientY <= q.bottom))
    return post({type: 'context', x: e.clientX, y: e.clientY});
  for (const [id, r] of [...hlRanges].reverse()) for (const q of r.getClientRects())
    if (e.clientX >= q.left && e.clientX <= q.right && e.clientY >= q.top && e.clientY <= q.bottom)
      return post({type: 'context', id, rect: box(r, [e.clientX, e.clientY]), x: e.clientX, y: e.clientY});
  const s = getSelection();
  // A right click in a code listing, with nothing selected, takes the whole listing: code is asked about, copied
  // and highlighted as one piece.
  const code = s.isCollapsed && e.target.closest && e.target.closest('pre');
  if (code && code.textContent.trim()) { const r = document.createRange(); r.selectNodeContents(code); s.removeAllRanges(); s.addRange(r); sel(false); }
  if (s.rangeCount && !s.isCollapsed && s.toString().trim()) post({type: 'context', x: e.clientX, y: e.clientY});
});
/* A single click that barely moves is a tap, however much WebKit selected under it: a trackpad tap
   jitters a pixel or two, and a click in the margin selects up to the nearest line. */
let dx = 0, dy = 0;
document.addEventListener('mousedown', e => { dx = e.clientX; dy = e.clientY; });
document.addEventListener('mouseup', e => {
  still = window.scrollY;
  if (e.button !== 0 || e.ctrlKey || noteLink(e.target) || (figureAt(e) && getSelection().isCollapsed)
      || (e.target.closest && e.target.closest('.disce-show, .disce-note, .disce-ask'))) return;
  mx = e.clientX; my = e.clientY;
  const tap = e.detail === 1 && !e.shiftKey && Math.hypot(mx - dx, my - dy) < 4;
  setTimeout(() => { if (tap) getSelection().removeAllRanges(); sel(true); }, 0);
});
document.addEventListener('keyup', e => { if (e.shiftKey) sel(false); });

const next = document.createElementNS('http://www.w3.org/1999/xhtml', 'button');
next.className = 'disce-next'; next.textContent = 'Next Chapter';
next.addEventListener('click', () => post({type: 'edge', dir: 1}));
document.body && document.body.appendChild(next);
/* Laid out once the book's own stylesheets are in, so the first place it reports is the place: before them, SICP's
   page began with a jump link its stylesheet hides, ahead of the section's anchor, and every reopen at a file's top
   logged the section before as read to its end. A sheet that never answers holds the book back a second at most. */
const loading = [...document.querySelectorAll('link[rel~="stylesheet"]')].filter(l => !l.sheet)
  .map(l => new Promise(r => { l.addEventListener('load', r, {once: true}); l.addEventListener('error', r, {once: true}); }));
Promise.race([Promise.all(loading), new Promise(r => setTimeout(r, 1000))]).then(() => post({type: 'ready'}));
})();
"""#
