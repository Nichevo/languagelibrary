#!/usr/bin/env python3
"""Fetch Wiktionary's "Glyph origin" for every library character.

    python3 -m tools.fetch_wiktionary

Wiktionary (CC BY-SA 4.0) explains how many characters were formed, for
example 河: "Phono-semantic compound: semantic 水 + phonetic 可". The app only
shows a "gives the meaning" or "gives the sound" label where this agrees with
Make Me a Hanzi (see tools/char_parts.py), so neither source is trusted alone.

Pages are read with the MediaWiki API, 50 at a time with a pause between
requests. Both the simplified and the traditional page are read, because
Wiktionary usually explains a character on its traditional page (說 for 说).
Only the Glyph origin sections are kept, with the page's revision number so
every label can be traced back.

Writes tools/sources/char_parts/wiktionary.tsv. en.wiktionary.org is not
reachable from every build machine, so the "Fetch character origins" GitHub
workflow runs this and commits the file.
"""

from __future__ import annotations

import json
import re
import sys
import time
import urllib.parse
import urllib.request

from tools import char_parts as cp

API = "https://en.wiktionary.org/w/api.php"
AGENT = "languagelibrary-data/1.0 (personal non-commercial study app; Python urllib)"
OUT = cp.SRC / "wiktionary.tsv"
_HEADER = re.compile(r"^(=+)\s*(.*?)\s*\1\s*$", re.M)


def glyph_origins(wikitext: str) -> str:
    """Every "Glyph origin" section of a page, joined."""
    out = []
    heads = list(_HEADER.finditer(wikitext))
    for i, h in enumerate(heads):
        if h[2].lower().startswith("glyph origin"):
            level = len(h[1])
            end = len(wikitext)
            for nxt in heads[i + 1:]:
                if len(nxt[1]) <= level:
                    end = nxt.start()
                    break
            out.append(wikitext[h.end():end].strip())
    return "\n".join(out)


def titles() -> list[str]:
    lib = json.loads(cp.LIBRARY.read_text(encoding="utf-8"))
    chars, trad = cp.library_chars(lib)
    src = cp.Sources()
    out = set(chars)
    for c in chars:
        out |= trad.get(c, set()) | src.trad.get(c, set())
    return sorted(out)


def fetch_batch(batch: list[str]) -> dict[str, tuple[int, str]]:
    q = urllib.parse.urlencode({
        "action": "query", "prop": "revisions", "rvprop": "ids|content", "rvslots": "main",
        "format": "json", "formatversion": "2", "titles": "|".join(batch),
    })
    req = urllib.request.Request(f"{API}?{q}", headers={"User-Agent": AGENT})
    for attempt in range(8):
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                data = json.load(r)
            break
        except Exception as e:  # too many requests or a network hiccup: wait and try again
            wait = 30 * 2 ** min(attempt, 3)
            retry_after = getattr(e, "headers", None) and e.headers.get("Retry-After")
            if retry_after and retry_after.isdigit():
                wait = max(wait, int(retry_after))
            print(f"waiting {wait}s after {e}", file=sys.stderr)
            time.sleep(wait)
    else:
        raise SystemExit("Wiktionary did not answer")
    out = {}
    for page in data.get("query", {}).get("pages", []):
        revs = page.get("revisions") or []
        if not revs:
            continue
        text = revs[0]["slots"]["main"]["content"]
        out[page["title"]] = (revs[0]["revid"], glyph_origins(text))
    return out


def main():
    names = titles()
    found = {}
    for i in range(0, len(names), 50):
        found.update(fetch_batch(names[i:i + 50]))
        print(f"{min(i + 50, len(names))}/{len(names)} pages", file=sys.stderr)
        time.sleep(3)  # be gentle: Wiktionary asks bots to go slowly
    with open(OUT, "w", encoding="utf-8") as f:
        f.write("# Wiktionary (CC BY-SA 4.0) Glyph origin sections: page, revision id, wikitext (\\n for new lines)\n")
        for t in sorted(found):
            rev, text = found[t]
            if text:
                f.write(f"{t}\t{rev}\t{text.replace(chr(9), ' ').replace(chr(10), chr(92) + 'n')}\n")
    print(f"saved {OUT} ({sum(1 for v in found.values() if v[1])} pages with a Glyph origin, {len(names)} asked)")


if __name__ == "__main__":
    main()
