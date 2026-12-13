#!/usr/bin/env python3
"""Worst-case fixture books for Disce's break-UI pass (dev only, never shipped).

    python3 -I Fixtures/make.py OUT_DIR

Writes EPUBs into OUT_DIR/books/<set>/ for the sets `worst`, `one` and `huge`, plus OUT_DIR/marks/<set>/<book id>.json
(highlights) and .bookmarks.json, OUT_DIR/figures/<set>/<book id>.json (Show Me figures), OUT_DIR/concepts/<set>/<book
id>.json (practice cards), OUT_DIR/reads-<set>.sql (spells of reading and answers for the event log) and
OUT_DIR/aside-<set>.sql (a card set aside, for Read It Again). Every value is something a real book or reader
produces: a long academic subtitle, three authors with diacritics, a one-letter title, Arabic, a 400-entry table of
contents, roman and four-digit page labels, a long note, a figure whose prompt runs to a paragraph, half a year of
daily answers.

Load a set: launch the debug app with `-DisceFixture <set>`, open the set's books with `open -a`, then copy the marks,
figures and concepts into the fixture library's Marks, Figures and Concepts folders and run the .sql files against
its events.sqlite.
"""
import hashlib, json, os, struct, sys, uuid, zipfile, zlib
from xml.sax.saxutils import escape

OUT = sys.argv[1]


def png(w, h):
    """A plain grey-and-ink chart, wide and short, so figure zoom meets an extreme aspect ratio."""
    rows = b""
    for y in range(h):
        row = bytearray([0])
        for x in range(w):
            on = (abs(y - int(h * 0.8 - (x / w) ** 2 * h * 0.6)) < 3) or x % 200 == 0 or y == h - 20
            row += bytes([40, 40, 40] if on else [246, 246, 246])
        rows += bytes(row)
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + \
        chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b"")


PARA = ("When a consensus protocol loses a quorum, it must choose between answering with what it has and waiting "
        "until the partition heals. Neither choice is free: one risks a stale read, the other an outage that "
        "users experience as the service being down. ")


def epub(path, title, authors, chapters, lang="en", cover=True, rtl=False):
    """chapters: [(title, depth, paragraphs, extras)] where extras may hold 'box', 'note', 'figure', 'page'."""
    files, nav, spine = {}, [], []
    page = 0
    texts = []  # (spine index, body text) for offsets
    for i, (t, depth, n, ex) in enumerate(chapters):
        body = f'<h1>{escape(t)}</h1>'
        text = t
        for k in range(n):
            page += 1
            label = ex.get("page", {}).get(k) or str(page)
            body += f'<span id="pg_{label}" role="doc-pagebreak" aria-label="{label}"></span>'
            p = PARA
            if k == 0 and "box" in ex:
                body += f'<p class="Box"><b>{escape(ex["box"][0])}</b> {escape(ex["box"][1])}</p>'
                text += ex["box"][0] + " " + ex["box"][1]
            if k == 1 and "note" in ex:
                body += f'<p>{escape(p)}<a href="#n{i}" role="doc-noteref">1</a></p>'
                text += p + "1"
            else:
                body += f'<p>{escape(p)}</p>'
                text += p
            if k == 1 and "figure" in ex:
                body += f'<figure><img src="fig.png" alt=""/><figcaption>{escape(ex["figure"])}</figcaption></figure>'
                text += ex["figure"]
        if "note" in ex:
            body += f'<aside id="n{i}" role="doc-footnote"><p>{escape(ex["note"])}</p></aside>'
        d = ' dir="rtl"' if rtl else ""
        files[f"OEBPS/c{i}.xhtml"] = (f'<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml" '
                                     f'xmlns:epub="http://www.idpf.org/2007/ops" lang="{lang}"{d}><head><title>{escape(t)}</title>'
                                     f'</head><body>{body}</body></html>')
        nav.append((t, depth, f"c{i}.xhtml"))
        spine.append(f"c{i}")
        texts.append(text)
    # Nested nav from depths: each entry's children are the deeper entries that follow it.
    def tree(i, depth):
        out = "<ol>"
        while i < len(nav) and nav[i][1] == depth:
            t, _, href = nav[i]
            out += f'<li><a href="{href}">{escape(t)}</a>'
            i += 1
            if i < len(nav) and nav[i][1] > depth:
                sub, i = tree(i, depth + 1)
                out += sub
            out += "</li>"
        return out + "</ol>", i
    out, _ = tree(0, 0)
    files["OEBPS/nav.xhtml"] = (f'<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml" '
                               f'xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body>'
                               f'<nav epub:type="toc">{out}</nav></body></html>')
    files["OEBPS/fig.png"] = png(1600, 300)
    if cover:
        files["OEBPS/cover.png"] = png(400, 600)
    manifest = "".join(f'<item id="{s}" href="{s}.xhtml" media-type="application/xhtml+xml"/>' for s in spine)
    manifest += '<item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>'
    manifest += '<item id="fig" href="fig.png" media-type="image/png"/>'
    if cover:
        manifest += '<item id="cover" href="cover.png" properties="cover-image" media-type="image/png"/>'
    creators = "".join(f"<dc:creator>{escape(a)}</dc:creator>" for a in authors)
    files["OEBPS/content.opf"] = (f'<?xml version="1.0" encoding="utf-8"?><package xmlns="http://www.idpf.org/2007/opf" '
                                 f'version="3.0" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
                                 f'<dc:identifier id="id">urn:uuid:{uuid.uuid5(uuid.NAMESPACE_URL, title + path)}</dc:identifier>'
                                 f'<dc:title>{escape(title)}</dc:title>{creators}<dc:language>{lang}</dc:language></metadata>'
                                 f'<manifest>{manifest}</manifest><spine>'
                                 + "".join(f'<itemref idref="{s}"/>' for s in spine) + '</spine></package>')
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with zipfile.ZipFile(path, "w") as z:
        z.writestr(zipfile.ZipInfo("mimetype"), "application/epub+zip")
        z.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:'
                   'opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="'
                   'application/oebps-package+xml"/></rootfiles></container>')
        for k, v in files.items():
            z.writestr(k, v)
    data = open(path, "rb").read()
    return hashlib.sha256(data).hexdigest()[:16], texts


LONG_TITLE = ("Designing Distributed Systems: Principles, Patterns, and Practices for Building Reliable, Scalable, "
              "and Maintainable Software in the Cloud Era")
AUTHORS = ["Aleksandra Wiśniewska-Kowalczyk", "Bartholomew Fitzgerald-Montgomery III", "Nguyễn Thị Minh Khai"]
LONG_CH = "Consensus Under Partition — Why Paxos, Raft, and Viewstamped Replication Make the Trade-offs They Do"
NOTE = ("Readers who know Lamport's 1998 paper will notice that the presentation here follows the 2001 simplification, "
        "which drops the parliament metaphor; see also Ongaro and Ousterhout (2014), sections 5.2 through 5.4, for the "
        "leader-election variant that Raft uses, and Howard and Mortier (2020) for a unifying account.")
FIG = ("Figure 14.12  Latency at the 99.9th percentile across five regions, before and after the read-repair change, "
       "with the partition window shaded; note the logarithmic axis.")

worst_chapters = [
    ("Preface to the Second Edition", 0, 2, {"page": {0: "xxxviii", 1: "xxxix"}}),
    ("I", 0, 3, {"box": ("A quorum is a majority that must overlap with every other majority.",
                         "Any two quorums share at least one node, so no two leaders can both commit.")}),
    (LONG_CH, 0, 4, {"box": ("Under a partition, a system chooses consistency or availability, never both, for as long as the partition lasts.", ""),
                     "note": NOTE, "figure": FIG}),
    ("Leases, Fencing Tokens, and the Clock You Cannot Trust", 1, 3, {}),
    ("Hybrid Logical Clocks (HLC) and Bounded Uncertainty in Geo-Replicated Stores", 2, 2, {}),
    ("A Worked Example: Splitting a 1,284-Node Cluster", 3, 2, {"page": {0: "1284", 1: "1285"}}),
    ("🚀 Shipping It", 0, 2, {}),
    ("مقدمة في الأنظمة الموزعة", 0, 2, {}),
]


def marks(texts, book_spine, chapters_title):
    """Highlights in every meaning, one with a long note and one a single word; and bookmarks."""
    t = texts[book_spine]
    def hl(phrase, meaning, note=""):
        s = t.index(phrase)
        return {"id": str(uuid.uuid4()).upper(), "spine": book_spine, "start": s, "end": s + len(phrase),
                "text": phrase, "meaning": meaning, "note": note, "created": 786_000_000.0,
                "prefix": t[max(0, s - 32):s], "suffix": t[s + len(phrase):s + len(phrase) + 32]}
    return [
        hl("When a consensus protocol loses a quorum, it must choose between answering with what it has and waiting "
           "until the partition heals.", "key",
           "This is the whole chapter in one sentence. I kept confusing it with CAP's \u201Cpick two\u201D, but the point is "
           "that the choice only exists DURING a partition — the rest of the time you can have both. Compare with how "
           "WhatsApp shows one tick vs two: the sender can't tell \u201Cslow\u201D from \u201Cgone\u201D, which is exactly the "
           "problem a quorum has. Re-read 14.3 before the exam; ask Jo whether Spanner's TrueTime changes this."),
        hl("stale", "question"),
        hl("Neither choice is free", "disagree"),
        hl("users experience as the service being down", "example"),
    ], [{"id": str(uuid.uuid4()).upper(), "spine": book_spine, "offset": o, "page": "1284",
         "chapter": chapters_title, "created": 786_000_000.0 + i, "quote": t[o:o + 80], "prefix": t[max(0, o - 32):o]}
        for i, o in enumerate((0, 260, 610))]


EXAMPLE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../.agents/skills/drawing-disce-figures/examples/caravan.html")


def caravan(title, prompt, choices):
    """The caravan example's script, as FigureKit.example cuts it out, with its words swapped for the given ones."""
    html = open(EXAMPLE).read()
    s = html[html.index("((P) => {\n") + len("((P) => {\n"):html.index("\n\t})(DisceParts))")]
    s = "\n".join(l[1:] if l.startswith("\t") else l for l in s.split("\n"))
    s = s.replace("title: 'The caravan'", "title: " + json.dumps(title))
    s = s.replace("prompt: 'Now the booth takes a minute a car, and the drive six minutes. When the first car arrives, where\u2019s the last?'",
                  "prompt: " + json.dumps(prompt))
    s = s.replace("choices: ['Right behind it, the caravan moves together', 'Still waiting at the first booth', 'Halfway down the road']",
                  "choices: " + json.dumps(choices))
    return s


def spot(t, phrase, nth=0):
    """Where the nth occurrence of a phrase starts in a file's text."""
    at = -1
    for _ in range(nth + 1):
        at = t.index(phrase, at + 1)
    return at


def figures(texts, spine, section, page):
    """Show Me figures at the limits the figure check allows: a five-word title of long words, a 22-word question,
    seven-word answers and a long quote; then a one-word figure whose mark lands in the same paragraph, so two
    marks sit side by side."""
    t = texts[spine]
    first = PARA.split(". ")[0] + "."
    a, b = spot(t, first, 1), spot(t, "Neither choice is free", 1)
    quote = ("When a consensus protocol loses a quorum, it must choose between answering with what it has and waiting "
             "until the partition heals, and neither choice is free: one risks a stale read, the other an outage that "
             "users experience as the service being down.")
    def fig(fid, title, prompt, choices, at, length, text):
        mark = {"text": text, "spine": spine, "offset": at, "length": length}
        return {"id": fid, "title": title, "mechanism": title, "opens": first, "spine": spine, "offset": a,
                "length": len(first), "after": mark, "quote": quote, "quoteSpine": spine, "quoteOffset": a,
                "page": page, "section": section, "level": 1, "script": caravan(title, prompt, choices)}
    long = fig(f"show:{spine}:{a}", "Quorums Overlapping Under Network Partitions",
               "Now the partition splits the cluster three to two and lasts six minutes. When it heals, which side "
               "has committed writes?",
               ["Both sides, since each kept a leader", "Only the side holding the quorum", "Neither, every write waits"],
               a, len(first), first)
    short = fig(f"show:{spine}:{b}", "Leases", "When the lease runs out, who may write?",
                ["The old leader", "The new one", "Nobody"], b, len("Neither choice is free"), "Neither choice is free")
    return {f"{spine}:0": {"picks": [], "why": "fixture", "dropped": [], "figures": [long, short], "failed": {},
                           "model": "fixture", "retention": "none"}}


def concepts(texts, spine, section, page):
    """Practice cards: a long concept name with a long question and passage, and a one-word one."""
    t = texts[spine]
    q1 = "Under a partition, a system chooses consistency or availability, never both, for as long as the partition lasts."
    q2 = "Neither choice is free"
    # The passage is the whole sentence round the quote, as ConceptWriter cuts it (`sentence(around:)`).
    def c(name, quote, question, passage):
        return {"name": name, "quote": quote, "question": question, "spine": spine, "offset": spot(t, quote),
                "passage": passage, "section": section, "page": page}
    cs = [c("Consistency versus availability during a network partition (CAP under partition, not CAP in general)", q1,
            "Your team's payments service sits in two regions and the link between them drops for twenty minutes "
            "during the evening rush. What does the service have to give up while the link is down, and why can't "
            "it keep both?", q1),
          c("Trade-off", q2, "Why?", PARA.split(". ")[1] + ".")]
    return {f"{spine}:0": {"concepts": cs, "model": "fixture", "retention": "none"}}, cs


def history(bid, cards, section):
    """Half a year of practice: most days a few answers, one day of 14 hours' reading, a day with 1,284 answers. The
    last line sets the cards' chapter aside after two misses, so Read It Again has something to offer; it goes in a
    file of its own, since a chapter set aside hides its cards from practice."""
    out = []
    for d in range(1, 183):
        n = 1284 if d == 3 else (0 if d % 6 == 0 else 1 + d % 4)
        for k in range(min(n, 1284)):
            card = cards[k % len(cards)]
            cid = f"concept:{card['spine']}:{card['offset']}"
            out.append(f"INSERT INTO event (at, book, kind, spine, place, ref, seconds, data) VALUES "
                       f"(strftime('%s','now') - {d * 86_400 + k}, '{bid}', 'answered', {card['spine']}, {card['offset']}, "
                       f"'{cid}', 40, '{{\"rating\":{1 + (d + k) % 3},\"help\":\"none\"}}');")
        if d == 9:
            out.append(f"INSERT INTO event (at, book, kind, spine, place, seconds, data) VALUES "
                       f"(strftime('%s','now') - {d * 86_400}, '{bid}', 'read', 2, 0, {14 * 3600}, '{{\"to\":[2,400]}}');")
    missed = {f"concept:{c['spine']}:{c['offset']}": [c["spine"], c["offset"]] for c in cards}
    out.append(f"INSERT INTO event (at, book, kind, spine, place, ref, data) VALUES (strftime('%s','now') - 3600, '{bid}', "
               f"'setAside', {cards[0]['spine']}, {cards[0]['offset']}, '{bid}/{section}', "
               f"'{json.dumps({'title': section, 'missed': missed}, ensure_ascii=False)}');")
    return out


def write_set(name, books, extra=None):
    reads = []
    for fname, args, mark_spine in books:
        bid, texts = epub(os.path.join(OUT, "books", name, fname), *args)
        if mark_spine is not None:
            h, b = marks(texts, mark_spine, args[2][mark_spine][0])
            os.makedirs(os.path.join(OUT, "marks", name), exist_ok=True)
            json.dump(h, open(os.path.join(OUT, "marks", name, bid + ".json"), "w"))
            json.dump(b, open(os.path.join(OUT, "marks", name, bid + ".bookmarks.json"), "w"))
            # Show Me figures and practice cards on the same chapter as the highlights.
            section = args[2][mark_spine][0]
            for kind, data in (("Figures", figures(texts, mark_spine, section, "1284")),
                               ("Concepts", concepts(texts, mark_spine, section, "1284")[0])):
                os.makedirs(os.path.join(OUT, kind.lower(), name), exist_ok=True)
                json.dump(data, open(os.path.join(OUT, kind.lower(), name, bid + ".json"), "w"), ensure_ascii=False)
            *answers, aside = history(bid, concepts(texts, mark_spine, section, "1284")[1], section)
            reads += answers
            open(os.path.join(OUT, f"aside-{name}.sql"), "w").write(aside)
        # Read the whole book, slowly enough to count, a day ago and a week ago.
        for s, text in enumerate(texts):
            for ago in (86_400, 7 * 86_400):
                reads.append(f"INSERT INTO event (at, book, kind, spine, place, seconds, data) VALUES "
                             f"(strftime('%s','now') - {ago}, '{bid}', 'read', {s}, 0, {max(60, len(text) // 20)}, "
                             f"'{{\"to\":[{s},{len(text)}]}}');")
    open(os.path.join(OUT, f"reads-{name}.sql"), "w").write("\n".join(reads))


write_set("worst", [
    ("long.epub", (LONG_TITLE, AUTHORS, worst_chapters), 2),
    ("i.epub", ("I", [], [("I", 0, 2, {})], "en", False), None),
    ("arabic.epub", ("مقدمة في الأنظمة الموزعة: المبادئ والأنماط", ["نجيب محفوظ"], worst_chapters[-1:] + worst_chapters[:2], "ar", True, True), None),
])
write_set("one", [("one.epub", ("Thinking in One Book", ["Jo"], [("Only Chapter", 0, 1, {"box": ("One idea.", "Exactly one.")})]), None)])
huge_toc = [(f"{'Part ' + str(i // 40 + 1) + ': ' if i % 40 == 0 else ''}Section {i // 40 + 1}.{i % 40 + 1} — "
             f"{['Replication', 'Leases and Fencing Tokens', 'Gossip', 'Merkle Trees for Anti-Entropy Repair'][i % 4]}",
             0 if i % 40 == 0 else (1 if i % 5 == 0 else 2), 1, {}) for i in range(400)]
write_set("huge", [(f"book{k:02}.epub", ((LONG_TITLE if k % 7 == 0 else f"Volume {k + 1}: " + ["Systems", "Networks", "Compilers", "The Art of Multiprocessor Programming, Revised First Edition"][k % 4]),
                                         AUTHORS[: 1 + k % 3], huge_toc if k == 0 else worst_chapters[:3]), None) for k in range(60)])
print("ok")
