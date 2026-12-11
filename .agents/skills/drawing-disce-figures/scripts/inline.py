"""Writes a figure as one self-contained HTML page: its kit stylesheet and scripts copied in, for an artifact or a
web view that cannot load sibling files.

Usage: python3 -I inline.py FIGURE.html OUT.html
"""
import pathlib
import re
import sys

if len(sys.argv) != 3:
    sys.exit(__doc__)
src = pathlib.Path(sys.argv[1]).resolve()
html = src.read_text()


def css(m):
    return "<style>\n" + (src.parent / m.group(1)).read_text() + "</style>"


def js(m):
    return "<script>\n" + (src.parent / m.group(1)).read_text() + "</script>"


html = re.sub(r'<link rel="stylesheet" href="([^"]+)">', css, html)
html = re.sub(r'<script src="([^"]+)"></script>', js, html)
pathlib.Path(sys.argv[2]).write_text(html)
print(f"Wrote {sys.argv[2]}")
