#!/usr/bin/env python3
"""Character parts: which parts each library character is built from.

    python3 -m tools.char_parts --fetch [--cedict cedict.u8]   # refresh the source extracts
    python3 -m tools.char_parts                                # build the app data and report

What the app shows, and where each fact comes from:

  * The dictionary part (radical) a character is filed under: Unicode's Unihan
    database (kRSUnicode). 河 is filed under radical 85, 水 water.
  * The forms of each radical (氵 is a form of 水): Unicode's CJKRadicals.txt
    and EquivalentUnifiedIdeograph.txt.
  * What the part means and how it is said: CC-CEDICT, the app's dictionary.
  * The pieces a character is made of (河 = 氵 + 可): Make Me a Hanzi's
    decomposition (dictionary.txt, LGPL 3.0 or later).
  * Which piece gives the meaning and which gives the sound: only where Make Me
    a Hanzi's labels and Wiktionary's "Glyph origin" (fetched by
    tools/fetch_wiktionary.py) agree. Either source alone is not enough.

Never used: Make Me a Hanzi's "hint" stories (好 = "a woman with a son"). They
are memory hooks with no source.

Our own rule, which the app states: the six one-stroke radicals (一 丨 丶 丿 乙
亅) are filing labels, so they get no group; and a character joins its radical's
group only when the radical is one of the pieces it is drawn with.

Source extracts kept in tools/sources/char_parts/ (so building needs no network):
  radicals.tsv     number, radical, unified ideograph, Unicode name, forms
  unihan_rs.tsv    character, kRSUnicode
  mmah.tsv         character, decomposition, etymology type, semantic, phonetic
  part_words.tsv   CC-CEDICT entries for every radical form
  trad.tsv         simplified, traditional single characters (CC-CEDICT)
  wiktionary.tsv   page, revision, Glyph origin wikitext (tools/fetch_wiktionary.py)

Outputs:
  app/assets/data/char_parts.json
  tools/char_parts_report.md
"""

from __future__ import annotations

import argparse
import io
import json
import re
import sys
import urllib.request
import zipfile
from collections import defaultdict
from pathlib import Path

from tools.pinyin import split_initial, to_marks

ROOT = Path(__file__).resolve().parent.parent
SRC = Path(__file__).resolve().parent / "sources" / "char_parts"
LIBRARY = ROOT / "app" / "assets" / "data" / "library.json"
CHAR_TONES = ROOT / "app" / "assets" / "data" / "char_tones.tsv"
OUT_JSON = ROOT / "app" / "assets" / "data" / "char_parts.json"
OUT_REPORT = Path(__file__).resolve().parent / "char_parts_report.md"

UCD = "https://raw.githubusercontent.com/unicode-org/unicodetools/main/unicodetools/data/ucd/17.0.0/"
MMAH_COMMIT = "bddc96d41bef78427ed0e034e9f7e31d71fd1b92"
MMAH = f"https://raw.githubusercontent.com/skishore/makemeahanzi/{MMAH_COMMIT}/dictionary.txt"
CEDICT_URL = "https://www.mdbg.net/chinese/export/cedict/cedict_1_0_ts_utf-8_mdbg.zip"

# The one-stroke radicals: filing labels with no meaning link (不 is under 一).
NO_GROUP = {1, 2, 3, 4, 5, 6}
IDS_OPS = {c: 3 if c in "⿲⿳" else 2 for c in "⿰⿱⿲⿳⿴⿵⿶⿷⿸⿹⿺⿻"}
HAN = re.compile(r"[㐀-鿿\U00020000-\U0003134f⺀-⿟]")


# ------------------------------------------------------------------ fetching

def _get(url: str) -> bytes:
    print(f"downloading {url}", file=sys.stderr)
    with urllib.request.urlopen(url, timeout=120) as r:
        return r.read()


def _ranges(text: str):
    """(code point, value) from a UCD file with 'XXXX..YYYY<sep>value' lines."""
    for line in text.splitlines():
        line = line.split("#")[0].strip()
        if not line:
            continue
        cp, value = re.split(r"\s*[;\t]\s*", line, maxsplit=1)
        lo, _, hi = cp.strip().removeprefix("U+").partition("..")
        for x in range(int(lo, 16), int(hi or lo, 16) + 1):
            yield x, value.strip()


def library_chars(lib: dict) -> tuple[set[str], dict[str, set[str]]]:
    """Characters in the library's words, and each one's traditional forms."""
    chars, trad = set(), defaultdict(set)
    for e in lib["entries"]:
        if e.get("isSentence"):
            continue
        s, t = e["simplified"], e.get("traditional") or e["simplified"]
        for i, c in enumerate(s):
            if HAN.match(c):
                chars.add(c)
                if len(t) == len(s) and t[i] != c:
                    trad[c].add(t[i])
    return chars, trad


def parse_cedict(text: str) -> list[tuple[str, str, str, list[str]]]:
    out = []
    for line in text.splitlines():
        m = re.match(r"^(\S+) (\S+) \[([^\]]+)\] /(.*)/\s*$", line)
        if m:
            out.append((m[1], m[2], m[3], m[4].split("/")))
    return out


def fetch(cedict_path: str | None) -> None:
    SRC.mkdir(parents=True, exist_ok=True)
    lib = json.loads(LIBRARY.read_text(encoding="utf-8"))
    chars, _ = library_chars(lib)

    # Radicals and their forms.
    names = {}
    rad_rows = {}
    cjk = _get(UCD + "CJKRadicals.txt").decode()
    for line in cjk.splitlines():
        line = line.split("#")[0].strip()
        if not line:
            continue
        num, rad, uni = [x.strip() for x in line.split(";")]
        n = int(num.rstrip("'"))
        row = rad_rows.setdefault(n, {"forms": []})
        if not num.endswith("'"):
            row["radical"] = chr(int(rad, 16)) if rad else ""
            row["ideograph"] = chr(int(uni, 16))
        if rad:
            row["forms"].append(chr(int(rad, 16)))
        row["forms"].append(chr(int(uni, 16)))
    equiv = {chr(cp): chr(int(v, 16)) for cp, v in _ranges(_get(UCD + "EquivalentUnifiedIdeograph.txt").decode())}
    ud = _get(UCD + "UnicodeData.txt").decode()
    for line in ud.splitlines():
        f = line.split(";")
        cp = int(f[0], 16)
        if 0x2F00 <= cp <= 0x2FD5:
            names[cp - 0x2F00 + 1] = f[1].removeprefix("KANGXI RADICAL ").lower()
    # Supplement radicals (⺼ meat, ⺮ bamboo …) join their Kangxi number through
    # the unified ideograph they are equivalent to.
    rs = dict(_ranges(_get(UCD + "Unihan/kRSUnicode.txt").decode()))
    for sup, uni in equiv.items():
        if 0x2E80 <= ord(sup) <= 0x2EFF:
            v = rs.get(ord(uni), "")
            m = re.match(r"(\d+)'*\.(-?\d+)", v.split()[0]) if v else None
            if m and int(m[2]) <= 0:
                rad_rows.setdefault(int(m[1]), {"forms": []})["forms"] += [sup, uni]
    with open(SRC / "radicals.tsv", "w", encoding="utf-8") as f:
        f.write("# number\tradical\tideograph\tunicode_name\tforms (Unicode CJKRadicals + EquivalentUnifiedIdeograph)\n")
        for n in sorted(rad_rows):
            r = rad_rows[n]
            forms = list(dict.fromkeys(r["forms"]))
            f.write(f"{n}\t{r.get('radical', '')}\t{r.get('ideograph', '')}\t{names.get(n, '')}\t{''.join(forms)}\n")

    # Make Me a Hanzi, without the hint stories.
    mm = {}
    for line in _get(MMAH).decode().splitlines():
        j = json.loads(line)
        mm[j["character"]] = j
    needed = set(chars)
    for c in list(chars):
        needed |= {x for x in (mm.get(c) or {}).get("decomposition", "") if HAN.match(x)}
    for r in rad_rows.values():
        needed |= set(r["forms"])
    with open(SRC / "mmah.tsv", "w", encoding="utf-8") as f:
        f.write(f"# Make Me a Hanzi dictionary.txt at {MMAH_COMMIT} (LGPL 3.0 or later): character, decomposition, etymology type, semantic, phonetic\n")
        for c in sorted(needed):
            j = mm.get(c)
            if not j:
                continue
            et = j.get("etymology") or {}
            f.write("\t".join([c, j.get("decomposition", ""), et.get("type", ""),
                               et.get("semantic") or "", et.get("phonetic") or ""]) + "\n")
    with open(SRC / "unihan_rs.tsv", "w", encoding="utf-8") as f:
        f.write("# Unicode 17.0 Unihan kRSUnicode (radical.extra strokes)\n")
        for c in sorted(needed):
            if ord(c) in rs:
                f.write(f"{c}\t{rs[ord(c)]}\n")

    # CC-CEDICT: every radical form, and single-character simplified/traditional pairs.
    if cedict_path:
        text = Path(cedict_path).read_text(encoding="utf-8")
    else:
        with zipfile.ZipFile(io.BytesIO(_get(CEDICT_URL))) as z:
            text = z.read(z.namelist()[0]).decode("utf-8")
    ced = parse_cedict(text)
    forms = {x for r in rad_rows.values() for x in r["forms"]}
    with open(SRC / "part_words.tsv", "w", encoding="utf-8") as f:
        f.write("# CC-CEDICT (CC BY-SA 4.0) entries for radical forms: simplified, pinyin, meanings (/ separated)\n")
        for trad, simp, py, means in ced:
            if simp in forms or trad in forms:
                f.write(f"{simp}\t{py}\t{'/'.join(means)}\n")
    with open(SRC / "trad.tsv", "w", encoding="utf-8") as f:
        f.write("# CC-CEDICT single characters: simplified, traditional\n")
        pairs = sorted({(s, t) for t, s, _, _ in ced if len(s) == 1 and len(t) == 1 and s != t})
        for s, t in pairs:
            f.write(f"{s}\t{t}\n")
    print(f"saved extracts to {SRC}")


# ------------------------------------------------------------------ loading

def _tsv(name: str) -> list[list[str]]:
    p = SRC / name
    if not p.exists():
        return []
    return [line.rstrip("\n").split("\t") for line in p.read_text(encoding="utf-8").splitlines()
            if line and not line.startswith("#")]


class Sources:
    def __init__(self):
        self.radicals = {}  # number -> dict
        self.form_of = defaultdict(set)  # form -> radical numbers
        for n, rad, ideo, name, forms in _tsv("radicals.tsv"):
            n = int(n)
            self.radicals[n] = {"radical": rad, "ideograph": ideo, "name": name, "forms": list(forms)}
            for x in forms:
                self.form_of[x].add(n)
        self.rs = {c: v for c, v in _tsv("unihan_rs.tsv")}
        self.mm = {r[0]: r[1:] + [""] * (5 - len(r)) for r in _tsv("mmah.tsv")}
        self.words = defaultdict(list)
        for simp, py, means in _tsv("part_words.tsv"):
            self.words[simp].append((py, means.split("/")))
        self.trad = defaultdict(set)
        for s, t in _tsv("trad.tsv"):
            self.trad[s].add(t)
            self.trad[t].add(s)
        self.wiki = {}
        for row in _tsv("wiktionary.tsv"):
            if len(row) >= 3:
                self.wiki[row[0]] = row[2].replace("\\n", "\n")

    def radical(self, c: str) -> tuple[int, int] | None:
        v = self.rs.get(c)
        m = re.match(r"(\d+)'*\.(-?\d+)", v.split()[0]) if v else None
        return (int(m[1]), int(m[2])) if m else None


# ------------------------------------------------------------------ pieces

def ids_leaves(ids: str) -> list[str]:
    """The pieces of an Ideographic Description Sequence, in reading order,
    leaving out unknown pieces (？)."""
    return [c for c in ids if c not in IDS_OPS and c not in "？?"]


def same_piece(src: Sources, a: str, b: str) -> bool:
    """Two pieces are the same when they are the same character, a
    simplified/traditional pair, or forms of the same radical (氵 and 水)."""
    if not a or not b:
        return False
    if a == b or b in src.trad.get(a, ()):
        return True
    return bool(src.form_of.get(a, set()) & src.form_of.get(b, set()))


# ------------------------------------------------------------------ Wiktionary

_LINK = r"\{\{(?:zh-l|zh-m|l|m|lang)\|(?:zh\||cmn\|)?([^|}]+)"


def wiki_roles(text: str) -> tuple[set[str], set[str]]:
    """The pieces Wiktionary's Glyph origin calls semantic and phonetic.

    Reads both {{Han compound|A|B|c1=s|c2=p}} and the older prose form
    "semantic {{zh-l|水}} + phonetic {{zh-l|可}}"."""
    sem, pho = set(), set()
    for m in re.finditer(r"\{\{Han compound\|([^}]*)\}\}", text):
        args = m[1].split("|")
        pos = [a for a in args if "=" not in a]
        named = dict(a.split("=", 1) for a in args if "=" in a)
        for i, piece in enumerate(pos, 1):
            role = named.get(f"c{i}", "")
            if "s" in role:
                sem.add(piece.strip())
            if "p" in role:
                pho.add(piece.strip())
    for m in re.finditer(r"semantic\s+" + _LINK, text):
        sem.add(m[1].strip())
    for m in re.finditer(r"phonetic\s+" + _LINK, text):
        pho.add(m[1].strip())
    for word, bag in (("semantic", sem), ("phonetic", pho)):
        for m in re.finditer(word + r"\s+([㐀-鿿⺀-⿟])", text):
            bag.add(m[1])
    return {x for x in sem if x}, {x for x in pho if x}


# ------------------------------------------------------------------ rhymes

def load_readings() -> dict[str, list[str]]:
    """Every CC-CEDICT reading of each character (app/assets/data/char_tones.tsv)."""
    out = {}
    for line in CHAR_TONES.read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#"):
            c, _, rs = line.partition("\t")
            out[c] = rs.split()
    return out


def final_of(reading: str) -> str:
    """The final of a numbered reading, without its tone: qing1 -> ing, ju4 -> ü."""
    letters = re.sub(r"\d", "", reading.lower()).replace("u:", "ü").replace("v", "ü")
    ini, fin = split_initial(letters)
    if ini in ("j", "q", "x", "y") and fin.startswith("u"):
        fin = "ü" + fin[1:]
    if ini == "y" and fin == "i":
        fin = "i"
    return fin


def rhymes(readings: dict[str, list[str]], a: str, b: str) -> bool:
    """Whether some reading of [a] has the same final as some reading of [b] (情 qíng, 青 qīng)."""
    fa = {final_of(r) for r in readings.get(a, [])}
    return any(final_of(r) in fa for r in readings.get(b, []))


# ------------------------------------------------------------------ building

def _clean(m: str) -> str:
    """A CC-CEDICT meaning, shortened for a small label ("" for ones to skip)."""
    m = re.sub(r"^\([^)]*\)\s*", "", m)
    m = re.sub(r"(?:[^\s|\[]+\|)?([^\s|\[]+)\[[^\]]+\]", r"\1", m)
    if re.match(r"(abbr\.|classifier|variant|old variant|see |surname|Kang ?Xi radical|radical no)", m, re.I):
        return ""
    m = re.sub(r"\(bound form\)\s*", "", m)
    m = re.split(r", (?:occurring in|referred to as|known as)", m)[0]
    return re.sub(r"\s*\([^)]*\)", "", m).split(";")[0].strip()


def part_info(src: Sources, n: int, shown: list[str]) -> dict:
    """A part's name, reading and dictionary meanings.

    The name is Unicode's official English name for the radical (water, hand,
    speech). The reading and meanings are CC-CEDICT's for the full character,
    taking the reading whose meanings include that name, or "radical"."""
    r = src.radicals[n]
    name = r["name"]
    # The full character: the simplified form when there is one (贝, not 貝).
    main = r["ideograph"]
    for f in r["forms"]:
        if f != main and main in src.trad.get(f, ()) and ord(f) >= 0x3400:
            main = f
    best = None
    for py, means in [*src.words.get(main, []), *(w for f in r["forms"] if f != main for w in src.words.get(f, []))]:
        if not py[:1].islower():
            continue
        text = " ".join(means).lower()
        score = 2 if re.search(rf"\b{re.escape(name)}", text) else 1 if "radical" in text else 0
        if best is None or score > best[0] or (score == best[0] and not best[2]):
            best = (score, py, means)
    pinyin, meanings = (to_marks(best[1]), [_clean(m) for m in best[2] if _clean(m)][:3]) if best else ("", [])
    notes = {}
    for f in r["forms"]:
        if f == main:
            continue
        for py, means in src.words.get(f, []):
            if any("radical" in m.lower() or "side" in m.lower() for m in means):
                notes[f] = means[0]
                break
    counts = defaultdict(int)
    for f in shown:
        counts[f] += 1
    show = max(counts, key=lambda f: (counts[f], f == main)) if counts else main
    return {"show": show, "main": main, "pinyin": pinyin, "name": name, "meanings": meanings,
            "forms": list(dict.fromkeys([show, main, *notes])), "formNotes": notes}


def build(lib: dict) -> tuple[dict, dict]:
    src = Sources()
    readings = load_readings()
    chars, trad_of = library_chars(lib)
    out_chars, used = {}, set()
    stats = defaultdict(int)
    differ, unknown = [], []
    for c in sorted(chars):
        mm = src.mm.get(c)
        rad = src.radical(c)
        if not mm:
            unknown.append(c)
            continue
        decomposition, etype, msem, mpho = mm[0], mm[1], mm[2], mm[3]
        pieces = ids_leaves(decomposition) if decomposition and not decomposition.startswith("？") else []
        pieces = [p for p in pieces if p != c]
        row: dict = {}
        if len(pieces) >= 2:
            row["in"] = pieces
            stats["pieces"] += 1
        if rad and rad[0] not in NO_GROUP and rad[0] in src.radicals:
            forms = set(src.radicals[rad[0]]["forms"])
            shown = next((p for p in pieces if p in forms), None)
            if shown or (rad[1] == 0 and c in forms):
                row["p"] = rad[0]
                if shown:
                    row["f"] = shown
                used.add(rad[0])
                stats["grouped"] += 1
        # Step 2: meaning and sound pieces, only where both sources agree.
        if etype == "pictophonetic" and msem and src.wiki and "in" in row:
            wsem, wpho = set(), set()
            for page in [c, *trad_of.get(c, ()), *src.trad.get(c, ())]:
                s, p = wiki_roles(src.wiki.get(page, ""))
                wsem |= s
                wpho |= p
            if wsem or wpho:
                stats["wiktionary"] += 1
                if any(same_piece(src, msem, w) for w in wsem) and msem in pieces:
                    row["s"] = msem
                    stats["meaning"] += 1
                elif msem:
                    differ.append((c, "meaning", msem, "".join(sorted(wsem)) or "-"))
                if mpho and mpho in pieces and any(same_piece(src, mpho, w) for w in wpho):
                    row["ph"] = mpho
                    stats["sound"] += 1
                    # Our rule for sound groups: it still rhymes with the piece today.
                    if rhymes(readings, c, mpho):
                        row["rh"] = 1
                        stats["rhymes"] += 1
                elif mpho:
                    differ.append((c, "sound", mpho, "".join(sorted(wpho)) or "-"))
        if row:
            out_chars[c] = row
    shown = defaultdict(list)
    for c, r in out_chars.items():
        if "p" in r:
            shown[r["p"]].append(r.get("f", c))
    parts = {str(n): part_info(src, n, shown[n]) for n in sorted(used)}
    data = {"version": 1, "parts": parts, "chars": out_chars}
    report = {"chars": len(chars), "unknown": unknown, "differ": differ, "stats": dict(stats), "parts": parts,
              "has_wiki": bool(src.wiki)}
    return data, report


def write_report(rep: dict, data: dict) -> None:
    groups = defaultdict(list)
    for c, r in data["chars"].items():
        if "p" in r:
            groups[r["p"]].append(c)
    s = rep["stats"]
    lines = [
        "# Character parts report", "",
        "Made by `python3 -m tools.char_parts`. Sources: Unicode 17.0 (Unihan kRSUnicode, CJKRadicals,",
        "EquivalentUnifiedIdeograph), CC-CEDICT, Make Me a Hanzi decomposition, Wiktionary Glyph origin.", "",
        f"- Library characters: {rep['chars']}",
        f"- With pieces (two or more): {s.get('pieces', 0)}",
        f"- In a part group (radical is one of the pieces, not a one-stroke radical): {s.get('grouped', 0)}",
        f"- Not in Make Me a Hanzi: {len(rep['unknown'])} {''.join(rep['unknown'])}",
    ]
    if rep["has_wiki"]:
        lines += [
            f"- Pictophonetic characters with a Wiktionary Glyph origin we could read: {s.get('wiktionary', 0)}",
            f"- Meaning piece shown (both agree): {s.get('meaning', 0)}",
            f"- Sound piece shown (both agree): {s.get('sound', 0)}",
            f"- ...of which still rhyme with it today, so they join its sound group: {s.get('rhymes', 0)}",
        ]
    else:
        lines.append("- Wiktionary data not fetched yet: no meaning or sound labels.")
    lines += ["", "## Parts (check the names)", "",
              "| No. | Part | Name | Pinyin | CC-CEDICT | Characters |", "| --- | --- | --- | --- | --- | --- |"]
    for n, p in sorted(data["parts"].items(), key=lambda x: -len(groups[int(x[0])])):
        g = groups[int(n)]
        lines.append(f"| {n} | {' '.join(p['forms'])} | {p['name']} | {p['pinyin']} | {'; '.join(p['meanings'])} | {len(g)}: {''.join(g[:30])} |")
    if rep["differ"]:
        lines += ["", "## Where the two sources differ (label not shown)", "",
                  "| Character | Which | Make Me a Hanzi | Wiktionary |", "| --- | --- | --- | --- |"]
        lines += [f"| {c} | {k} | {a} | {b} |" for c, k, a, b in rep["differ"]]
    OUT_REPORT.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--fetch", action="store_true", help="download the sources and refresh the extracts")
    ap.add_argument("--cedict", help="local CC-CEDICT file for --fetch (default: download from MDBG)")
    args = ap.parse_args(argv)
    if args.fetch:
        fetch(args.cedict)
    lib = json.loads(LIBRARY.read_text(encoding="utf-8"))
    data, rep = build(lib)
    OUT_JSON.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
    write_report(rep, data)
    print(f"wrote {OUT_JSON.relative_to(ROOT)} ({len(data['chars'])} characters, {len(data['parts'])} parts)")


if __name__ == "__main__":
    main()
