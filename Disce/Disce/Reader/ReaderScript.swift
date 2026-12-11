/// Injected into every book page. It lays the chapter out (pages with CSS columns, or one long scroll), keeps the
/// reader's place as a character offset across font, size, layout and window changes, draws highlights with the
/// CSS Custom Highlight API (never touching the book's own markup), and reports to Swift through `disce` messages.
nonisolated let readerScript = #"""
(() => {
if (window.disce) return;
const T = window.disce = {};
const post = m => window.webkit.messageHandlers.disce.postMessage(m);
const root = document.documentElement;
const css = document.createElementNS('http://www.w3.org/1999/xhtml', 'style');
(document.head || root).appendChild(css);
const GAP = 64;
let S = {layout: 'two', size: 17, serif: true, lh: 1.45, bg: '#fff', fg: '#111', link: '#c64f3c'};
let page = 0, pages = 1, started = false, lastOffset = 0, pin = null;
let anchorOffs = [], breaks = [], hlRanges = [];
let anim = 0, sx = 0, raw = 0, vel = 0;
/* Where the scrolled page was last put by the page itself or let go by the mouse: a scroll that ends anywhere else
   is the reader's. */
let still = -1, scrolling = false;
const paged = () => S.layout !== 'scroll';
const step = () => window.innerWidth + GAP;

function sheet() {
  const font = S.serif ? 'ui-serif, "New York", Georgia, serif' : '-apple-system, BlinkMacSystemFont, system-ui, sans-serif';
  const cols = S.layout === 'two' && window.innerWidth >= 700 ? 2 : 1;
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
  /* A footnote kept beside its marker opens in place, as in Books, so the page doesn't read it a second time. */
  aside:is([epub|type~="footnote"],[epub|type~="endnote"],[epub|type~="rearnote"],[epub\\:type~="footnote"],
    [epub\\:type~="endnote"],[role~="doc-footnote"],[role~="doc-endnote"]){display:none!important}
  body a,body a *{color:inherit!important;text-decoration:none}
  body :is(sup,.en-ref,[role~="doc-noteref"]) a,body a[role~="doc-noteref"],body sup a *{color:${S.link}!important}
  img,svg,video{max-width:100%!important;height:auto;max-height:${paged() ? 'calc(100vh - 2em)' : '80vh'}!important;object-fit:contain;break-inside:avoid}
  figure,table{break-inside:avoid}
  ::selection{background:rgba(10,132,255,.26)}
  ::highlight(hl-key){background-color:rgba(255,204,0,.42)}
  ::highlight(hl-question){background-color:rgba(10,132,255,.24)}
  ::highlight(hl-example){background-color:rgba(52,199,89,.28)}
  ::highlight(hl-disagree){background-color:rgba(255,55,95,.24)}
  ::highlight(hl-find){background-color:rgba(255,149,0,.38)}
  html.paged{height:100vh!important;overflow:hidden!important}
  html.paged body{height:100vh!important;overflow:visible!important;box-sizing:border-box;padding:0!important;
    column-count:${cols};column-gap:${GAP}px;column-fill:auto}
  html.scroll body{box-sizing:border-box;max-width:calc(36em + 16%);padding:76px 8% 48px!important;margin:0 auto!important}
  .disce-next{display:none}
  html.scroll .disce-next{display:block;margin:48px auto 0;padding:8px 16px;border:0;border-radius:999px;background:rgba(118,118,128,.12);
    color:inherit;font:500 13px -apple-system,system-ui;opacity:.7;cursor:default}`;
}

function texts() {
  const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT,
    {acceptNode: n => n.parentElement && n.parentElement.closest('.disce-next,style,script') ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT});
  const a = []; let n; while ((n = w.nextNode())) a.push(n); return a;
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
function rectOf(n, a, b) { const r = document.createRange(); r.setStart(n, a); r.setEnd(n, b); const l = r.getClientRects(); return l.length ? l[l.length - 1] : null; }
const before = r => paged() ? r.right <= 1 : r.bottom <= 64;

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
    return t + lo;
  }
  return t;
}

/* The first character past the screen, so Swift knows which words this page holds. */
const after = r => paged() ? r.left >= window.innerWidth - 1 : r.top >= window.innerHeight;
function firstHidden(from) {
  let t = 0;
  for (const n of texts()) {
    const len = n.length;
    if (t + len <= from || !/\S/.test(n.data)) { t += len; continue; }
    const last = rectOf(n, 0, len);
    if (!last || !after(last)) { t += len; continue; }
    let lo = Math.max(0, from - t), hi = len - 1;
    while (lo < hi) { const m = (lo + hi) >> 1; const r = rectOf(n, m, m + 1); if (r && after(r)) hi = m; else lo = m + 1; }
    return t + lo;
  }
  return t;
}

function measure() {
  if (!paged()) { pages = 1; document.body.style.transform = ''; return; }
  const b = document.body; b.style.transition = 'none'; b.style.transform = 'none';
  const r = document.createRange(); r.selectNodeContents(b);
  let right = b.scrollWidth;
  for (const q of r.getClientRects()) right = Math.max(right, q.right);
  pages = Math.max(1, Math.ceil((right + GAP - 1) / step()));
}
function show(animate) {
  if (!paged()) return;
  page = Math.max(0, Math.min(pages - 1, page));
  cancelAnimationFrame(anim); anim = 0; sx = 0;
  const b = document.body;
  b.style.transition = animate ? 'transform 200ms cubic-bezier(.23,1,.32,1)' : 'none';
  b.style.transform = `translateX(${-page * step()}px)`;
}
function apply() {
  root.classList.toggle('paged', paged()); root.classList.toggle('scroll', !paged());
  sheet(); measure(); show(false);
}
function scrollPage(y) { window.scrollTo(0, y); still = window.scrollY; }
function goRect(r) {
  if (paged()) { page = Math.floor((r.left + page * step() + 1) / step()); show(false); }
  else scrollPage(Math.max(0, r.top + window.scrollY - 72));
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
  if (t.kind === 'id') { const el = document.getElementById(t.value); return el ? textAfter(el) : 0; }
  if (t.kind === 'text') { const el = byText(t.value); return el ? textAfter(el) : 0; }
  return 0;
}
function go(t) {
  if (t.kind === 'end') { if (paged()) { page = pages - 1; show(false); } else scrollPage(document.body.scrollHeight); }
  else if (t.kind === 'start') { page = 0; show(false); scrollPage(0); }
  else {
    const o = resolve(t); goOffset(o);
    // Headings from the contents, and bookmarks (a spot with no length); not highlights, which open their card.
    const s = t.kind === 'anchor' && spots.get(t.value);
    if (t.kind === 'id' || t.kind === 'text' || (s && s[0] === s[1])) land(o);
  }
}
function report() {
  const off = firstVisible(); lastOffset = off;
  let entry = -1, best = -1;
  for (const [id, o] of anchorOffs) if (o <= off && o >= best) { entry = id; best = o; }
  if (pin !== null) entry = pin;
  let label = null;
  for (const [o, l] of breaks) { if (o <= off) label = l; else break; }
  const full = fullText();
  post({type: 'place', offset: off, end: firstHidden(off), page, pages, entry, label,
        quote: full.slice(off, off + QUOTE), prefix: full.slice(Math.max(0, off - CTX), off)});
}
function keep(fn) { const o = lastOffset; fn(); apply(); goOffset(o); report(); }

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
const bare = s => (s || '').replace(/[\s\u00ad]+/g, '');
function fullText() { let f = ''; for (const t of texts()) f += t.data; return f; }
function shared(x, y, fromEnd) {
  let k = 0; const n = Math.min(x.length, y.length);
  while (k < n && (fromEnd ? x[x.length - 1 - k] === y[y.length - 1 - k] : x[k] === y[k])) k++;
  return k;
}
function relocate(full, a) {
  const want = bare(a.text);
  const re = new RegExp([...want].map(c => c.replace(/[.*+?^${}()|[\]\\\/-]/g, '\\$&')).join('[\\s\\u00ad]*'), 'g');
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

/* Highlights: drawn over the text with named highlight registries, one per meaning. */
const reg = {};
if (window.Highlight && CSS.highlights) for (const c of ['key', 'question', 'example', 'disagree']) { reg[c] = new Highlight(); CSS.highlights.set('hl-' + c, reg[c]); }
function rangeFor(a, b) { const p = nodeAt(a), q = nodeEnd(b); if (!p || !q) return null; const r = document.createRange(); r.setStart(p[0], p[1]); r.setEnd(q[0], q[1]); return r; }
function setHighlights(list) {
  hlRanges = []; Object.values(reg).forEach(h => h.clear());
  anchor(list, fullText());
  for (const h of list) {
    if (!spots.has(h.id)) continue;
    const [a, b] = spots.get(h.id), r = rangeFor(a, b); if (!r) continue;
    reg[h.color] && reg[h.color].add(r); hlRanges.push([h.id, r]);
  }
}
/* A range's or an element's box, in the page's coordinates. */
/* Where words sit on this page: the union of their line boxes, leaving out empty boxes and any on the pages either
   side (a triple-click's range runs on into the next page's first paragraph, laid out off screen). */
const box = r => {
  const q = [...r.getClientRects()].filter(x => x.width > 1 && x.height > 1
    && x.right > 0 && x.left < innerWidth && x.bottom > 0 && x.top < innerHeight);
  if (!q.length) { const b = r.getBoundingClientRect(); return [b.left, b.top, b.width, b.height]; }
  const l = Math.min(...q.map(x => x.left)), t = Math.min(...q.map(x => x.top));
  return [l, t, Math.max(...q.map(x => x.right)) - l, Math.max(...q.map(x => x.bottom)) - t];
};

T.start = o => {
  S = o.settings; apply();
  anchorOffs = o.anchors.map(a => [a[0], a[1] === 'start' ? 0 : resolve({kind: a[1], value: a[2]})]);
  breaks = [...document.querySelectorAll('[role~="doc-pagebreak"],[id^="pg_"]')]
    .map(el => [textAfter(el), el.getAttribute('aria-label') || el.getAttribute('title') || el.id.replace(/^pg_/, '')]);
  spots = new Map();
  setHighlights(o.highlights);
  anchor(o.bookmarks || [], fullText());
  pin = o.entry ?? null; go(o.target); started = true; report();
  const relayout = () => keep(() => {});
  document.fonts && document.fonts.ready.then(relayout);
  for (const img of document.images) if (!img.complete) img.addEventListener('load', relayout, {once: true});
};
T.settings = s => { S = s; reflow(80); };
T.goTo = (t, entry) => { pin = entry ?? null; go(t); report(); };
T.highlights = list => setHighlights(list);
/* Motion for a highlight, drawn with plain boxes under the text while its real highlight steps aside, then handed
   back to the highlight registry. One box per line: the client rects of a range split at every text node. */
const TINT = {key: 'rgba(255,204,0,.42)', question: 'rgba(10,132,255,.24)', example: 'rgba(52,199,89,.28)', disagree: 'rgba(255,55,95,.24)'};
const EASE = 'cubic-bezier(.23,1,.32,1)';
function lines(r) {
  const out = [];
  for (const q of r.getClientRects()) {
    if (q.width < 1) continue;
    const l = out.find(o => Math.abs(o.top - q.top) < q.height / 2);
    if (l) { const right = Math.max(l.left + l.width, q.right); l.left = Math.min(l.left, q.left); l.width = right - l.left; l.height = Math.max(l.height, q.height); }
    else out.push({left: q.left, top: q.top, width: q.width, height: q.height});
  }
  return out.sort((a, b) => a.top - b.top);
}
function strip(l, tint, extra) {
  const d = document.createElementNS('http://www.w3.org/1999/xhtml', 'div');
  d.style.cssText = `position:fixed;pointer-events:none;z-index:-1;background:${tint};
    left:${l.left}px;top:${l.top}px;width:${l.width}px;height:${l.height}px;${extra}`;
  root.appendChild(d);
  return d;
}
function stepAside(id, ms, draw) {
  const h = hlRanges.find(x => x[0] === id); if (!h) return;
  const r = h[1], color = Object.keys(reg).find(c => reg[c].has(r)); if (!color) return;
  reg[color].delete(r);
  const boxes = draw(lines(r), color);
  setTimeout(() => { reg[color].add(r); requestAnimationFrame(() => boxes.forEach(b => b.remove())); }, ms);
}
/* A new highlight is laid down like a pen stroke: each line wipes in from its start, a beat after the one above. */
T.sweep = id => stepAside(id, 520, (ls, color) => ls.map((l, i) => {
  // A long passage doesn't keep you waiting: from the sixth line on, the lines go together.
  const d = strip(l, TINT[color], `clip-path:inset(0 100% 0 0);transition:clip-path 180ms ${EASE} ${Math.min(i, 5) * 55}ms`);
  requestAnimationFrame(() => requestAnimationFrame(() => { d.style.clipPath = 'inset(0 0 0 0)'; }));
  return d;
}));
/* A new meaning: the old colour gives way to the new one on the same words. */
T.recolor = (id, old) => stepAside(id, 200, (ls, color) => ls.flatMap(l => {
  const a = strip(l, TINT[old], `transition:opacity 160ms ease`), b = strip(l, TINT[color], `opacity:0;transition:opacity 160ms ease`);
  requestAnimationFrame(() => requestAnimationFrame(() => { a.style.opacity = 0; b.style.opacity = 1; }));
  return [a, b];
}));
/* A highlight taken away fades off its words, the way a recolour gives way, instead of vanishing. Called before the
   highlights are redrawn without it. */
T.lift = id => {
  const h = hlRanges.find(x => x[0] === id); if (!h) return;
  const color = Object.keys(reg).find(c => reg[c].has(h[1])); if (!color) return;
  const boxes = lines(h[1]).map(l => strip(l, TINT[color], `transition:opacity 160ms ease`));
  requestAnimationFrame(() => requestAnimationFrame(() => boxes.forEach(b => { b.style.opacity = 0; })));
  setTimeout(() => boxes.forEach(b => b.remove()), 220);
};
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
T.reveal = id => { const h = hlRanges.find(x => x[0] === id); if (h) post({type: 'tapHighlight', id, rect: box(h[1])}); };
T.clearSelection = () => getSelection().removeAllRanges();
/* A key or a click turns a page on the same spring as a swipe that let go, from wherever the page is now and at
   its speed, so pressing again mid-slide carries straight on into the next page instead of restarting. */
function turn(dir) {
  pin = null;
  if (!paged() || page + dir < 0 || page + dir >= pages) return post({type: 'edge', dir});
  page += dir; sx += dir * step(); springHome(anim ? vel : 0);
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
  if (!started || paged()) return;
  if (!scrolling && window.scrollY !== still) { scrolling = true; post({type: 'scrolled'}); }
  pin = null; clearTimeout(scrollT); scrollT = setTimeout(() => { scrolling = false; report(); }, 150);
});

document.addEventListener('keydown', e => {
  if (e.metaKey || e.ctrlKey || e.altKey) return;
  const k = e.key;
  if (k === 'Escape') { post({type: 'deselect'}); return; }
  if (paged()) {
    if (k === 'ArrowRight' || k === 'ArrowDown' || k === 'PageDown' || (k === ' ' && !e.shiftKey)) { e.preventDefault(); T.next(); }
    else if (k === 'ArrowLeft' || k === 'ArrowUp' || k === 'PageUp' || (k === ' ' && e.shiftKey)) { e.preventDefault(); T.prev(); }
  } else {
    const atEnd = window.innerHeight + window.scrollY >= document.body.scrollHeight - 2;
    if (k === 'ArrowRight' || (k === ' ' && !e.shiftKey && atEnd)) { e.preventDefault(); post({type: 'edge', dir: 1}); }
    else if (k === 'ArrowLeft') { e.preventDefault(); post({type: 'edge', dir: -1}); }
  }
});

/* A trackpad swipe, sent by Swift with the fingers' own phases: the page follows the fingers one to one, resists
   past a chapter's first and last page, and when they lift it springs, at their speed, to the page they were
   heading for (critically damped, response 0.3 s). A swipe can catch the page mid-spring. */
const rubber = (x, d) => (x * d * 0.55) / (d + 0.55 * Math.abs(x));
function slide(x) {
  sx = x; const b = document.body;
  b.style.transition = 'none'; b.style.transform = `translateX(${-page * step() + x}px)`;
}
function limit(x) {
  const w = step();
  if ((x > 0 && page === 0) || (x < 0 && page === pages - 1)) return rubber(x, w);
  return Math.max(-w, Math.min(w, x));
}
function springHome(v) {
  cancelAnimationFrame(anim);
  const k = 2 * Math.PI / 0.3; let x = sx, last = performance.now();
  vel = v;
  const tick = now => {
    const dt = Math.min(0.032, (now - last) / 1000); last = now;
    vel += (-k * k * x - 2 * k * vel) * dt; x += vel * dt;
    if (Math.abs(x) < 0.5 && Math.abs(vel) < 8) { anim = 0; vel = 0; slide(0); report(); return; }
    slide(x); anim = requestAnimationFrame(tick);
  };
  anim = requestAnimationFrame(tick);
}
T.swipeBegin = () => { if (!paged()) return; cancelAnimationFrame(anim); anim = 0; raw = sx; };
T.swipeMove = d => { if (!paged()) return; raw += d; slide(limit(raw)); };
T.swipeEnd = v => {
  if (!paged()) return;
  const w = step(), aim = sx + v * 0.1;  // where the fingers were heading (Apple's projection, rate 0.99)
  // An eighth of a page is enough, and so is a flick the way they were already moving, however short.
  const flick = Math.abs(v) > 300 && Math.sign(v) === Math.sign(sx);
  const dir = Math.abs(aim) > w * 0.12 || flick ? (aim > 0 ? -1 : 1) : 0;
  // Past the chapter's edge the next chapter takes over from where the fingers left the page.
  if (dir && (page + dir < 0 || page + dir >= pages)) { cancelAnimationFrame(anim); anim = 0; post({type: 'edge', dir}); return; }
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
function captionOf(img) {
  const f = img.closest('figure'), fc = f && f.querySelector('figcaption');
  if (fc) return fc.textContent.replace(/\s+/g, ' ').trim();
  for (let n = img; n && n !== document.body; n = n.parentElement) {
    const s = n.nextElementSibling; if (!s) continue;
    return /caption/i.test(s.className) ? s.textContent.replace(/\s+/g, ' ').trim() : (img.alt || '');
  }
  return img.alt || '';
}
const figureAt = el => { const img = el && el.closest && el.closest('img'); return img && !img.closest('a') ? img : null; };
document.addEventListener('click', e => {
  const img = figureAt(e.target); if (!img || !getSelection().isCollapsed) return;
  e.preventDefault();
  post({type: 'figure', src: img.src, caption: captionOf(img), rect: box(img)});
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
function sel(fromMouse) {
  const s = getSelection();
  if (!s.rangeCount || s.isCollapsed || !s.toString().trim()) {
    if (fromMouse) for (const [id, r] of hlRanges) for (const q of r.getClientRects())
      if (mx >= q.left && mx <= q.right && my >= q.top && my <= q.bottom) return post({type: 'tapHighlight', id, rect: box(r)});
    return post({type: 'deselect'});
  }
  const r = s.getRangeAt(0);
  if (fromMouse) wholeWords(s, r);
  const start = offsetOf(r.startContainer, r.startOffset), end = offsetOf(r.endContainer, r.endOffset), full = fullText();
  post({type: 'select', text: s.toString().trim(), start, end, rect: box(r),
        prefix: full.slice(Math.max(0, start - CTX), start), suffix: full.slice(end, end + CTX)});
}
/* A right click opens Disce's menu for the highlight or selection under it, and no menu anywhere else. */
document.addEventListener('contextmenu', e => {
  e.preventDefault();
  for (const [id, r] of hlRanges) for (const q of r.getClientRects())
    if (e.clientX >= q.left && e.clientX <= q.right && e.clientY >= q.top && e.clientY <= q.bottom)
      return post({type: 'context', id, rect: box(r), x: e.clientX, y: e.clientY});
  const s = getSelection();
  if (s.rangeCount && !s.isCollapsed && s.toString().trim()) post({type: 'context', x: e.clientX, y: e.clientY});
});
/* A single click that barely moves is a tap, however much WebKit selected under it: a trackpad tap
   jitters a pixel or two, and a click in the margin selects up to the nearest line. */
let dx = 0, dy = 0;
document.addEventListener('mousedown', e => { dx = e.clientX; dy = e.clientY; });
document.addEventListener('mouseup', e => {
  still = window.scrollY;
  if (e.button !== 0 || e.ctrlKey || noteLink(e.target) || (figureAt(e.target) && getSelection().isCollapsed)) return;
  mx = e.clientX; my = e.clientY;
  const tap = e.detail === 1 && !e.shiftKey && Math.hypot(mx - dx, my - dy) < 4;
  setTimeout(() => { if (tap) getSelection().removeAllRanges(); sel(true); }, 0);
});
document.addEventListener('keyup', e => { if (e.shiftKey) sel(false); });

const next = document.createElementNS('http://www.w3.org/1999/xhtml', 'button');
next.className = 'disce-next'; next.textContent = 'Next Chapter';
next.addEventListener('click', () => post({type: 'edge', dir: 1}));
document.body && document.body.appendChild(next);
post({type: 'ready'});
})();
"""#
