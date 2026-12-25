#!/usr/bin/env python3
"""Build the read-along stories from tools/sources/stories (see fetch_stories.py).

Each story page becomes a paragraph. Its Chinese is split into sentences, and
each sentence into words with their pinyin; the English original of the same
page goes under it. Where a page has as many English as Chinese sentences, each
English sentence goes under its own Chinese one; otherwise the page's English
goes under the page's Chinese as a whole.

Words and readings, most trusted first:
  1. the checked lists the rest of the app uses (the library and the HSK list,
     each reading confirmed by CC-CEDICT; see sentences.Reader);
  2. any other CC-CEDICT word, for story words like 老鹰 (eagle);
  3. names, found by matching the English page's capitalised words against the
     Chinese characters' sounds (阿南西 = Anansi), plus tools/sources/stories/names.tsv.
Where a word has more than one reading (了, 得, 长 ...), pypinyin, which reads
whole phrases, picks among CC-CEDICT's readings, and the pick is listed in the
report. Meanings come only from the library or CC-CEDICT.

Writes app/assets/data/stories.json and tools/stories_report.md.

    python3 -m tools.stories --cedict cedict.u8 --hsk complete.json

Needs pypinyin (pip install pypinyin) for the reading picks and names.
"""

from __future__ import annotations

import argparse
import difflib
import json
import re
from collections import Counter
from pathlib import Path

from tools import build_data as bd
from tools import pinyin as py
from tools import sentences as st
from tools.dialogues import word_levels

ROOT = Path(__file__).resolve().parent.parent
DIR = ROOT / "tools" / "sources" / "stories"
LIBRARY = ROOT / "app" / "assets" / "data" / "library.json"
OUT_APP = ROOT / "app" / "assets" / "data" / "stories.json"
OUT_REPORT = ROOT / "tools" / "stories_report.md"
NAMES = DIR / "names.tsv"

CLOSE = "”’」』）)"
_ZH_END = re.compile(r"([。！？!?…]+[" + CLOSE + r"]*)")
_EN_SPLIT = re.compile(r"(?:(?<=[.!?])|(?<=[.!?][\"”’']))\s+(?=[\"“‘']?[A-Z0-9])")
_HANZI = re.compile(r"[\u3400-\u9fff\uf900-\ufaff]")

# Capitalised English words that start sentences or are plain words, not names.
_COMMON = set("""a an the i he she it we they you his her its our their my your one two three
there then this that these those when what where why how who after before but and so if
once one day every all some many no not yes oh good mother father mum mom dad grandma granny
grandmother grandfather baby friend sun moon god chief king queen rain wind fire water mr mrs
mama papa haa ha""".split())

# A span that starts or ends with one of these is a phrase, not a name.
_EDGE = set("的了和她他它们里在是着过也就都把被给说吗呢吧啊很不")


def is_hanzi(c: str) -> bool:
    return bool(_HANZI.match(c))


def parse_md(text: str) -> tuple[str, list[str], dict[str, str]]:
    """(title, pages, credits) from a Global ASP Markdown story."""
    parts = re.split(r"^##\s*$", text, flags=re.M)
    title = parts[0].strip().lstrip("#").strip().splitlines()[0].strip()
    pages, meta = [], {}
    for p in parts[1:]:
        p = p.strip()
        if not p:
            continue
        if p.startswith("* "):
            for line in p.splitlines():
                m = re.match(r"\*\s*([^:]+):\s*(.*)", line.strip())
                if m:
                    meta[m.group(1).strip().lower()] = m.group(2).strip()
            continue
        pages.append(" ".join(line.strip() for line in p.splitlines() if line.strip()))
    return title, pages, meta


def split_zh(page: str) -> list[str]:
    """Chinese sentences, each keeping its end mark and closing quote."""
    out, buf = [], ""
    for piece in _ZH_END.split(page.replace(" ", "")):
        buf += piece
        if _ZH_END.fullmatch(piece):
            out.append(buf)
            buf = ""
    if buf.strip():
        out.append(buf)
    return [s for s in out if any(is_hanzi(c) for c in s)] or [page]


def split_en(page: str) -> list[str]:
    return [s.strip() for s in _EN_SPLIT.split(page.strip()) if s.strip()]


def _letters(numbered: str) -> str:
    return re.sub(r"[^a-zü]", "", re.sub(r"\d", "", py.normalise_letters(numbered)))


def _toneless(numbered: str) -> str:
    return " ".join(re.sub(r"\d", "", py.normalise_letters(s)) for s in numbered.split())


_NUMERAL = set("一二两三四五六七八九十百千万几这那每哪各半好多")


def rule_reading(word: str, before: str, after: str) -> str | None:
    """Everyday readings of the commonest many-reading characters, by the
    characters around them, where a phrase reader such as pypinyin often slips
    (两只猫 is liǎng zhī māo, 很长 is hěn cháng, 跑得快 is pǎo de kuài)."""
    b, a = before[-1:], after[:1]
    if word == "只":
        return "zhi1" if b in _NUMERAL else "zhi3"
    if word == "得":
        return "de5"
    if word == "长":
        return "zhang3" if a in set("大成出高满了着") and b not in set("很太真多这那好长") else "chang2"
    if word == "种":
        return "zhong3" if b in _NUMERAL else "zhong4"
    if word == "数":
        return "shu3"
    if word == "当":
        return "dang4" if a in set("做成作") else "dang1"
    if word == "还":
        return "huan2" if a in set("给钱回") else "hai2"
    if word == "为":
        return "wei4"
    if word == "切":
        return "qie1"
    if word == "不是":
        return "bu4 shi4"
    return None


class StoryReader:
    """Splits story sentences into words, never leaving one out (unlike
    sentences.Reader, which drops a sentence it can't read with certainty)."""

    def __init__(self, cedict: list[dict], library: list[dict], hsk: list[dict], names: dict[str, str] | None = None):
        from pypinyin import Style, lazy_pinyin  # noqa: F401  (fail early if missing)

        self.checked = st.Reader(cedict, library, hsk)
        self.cedict: dict[str, dict[str, list[str]]] = {}
        for e in cedict:
            norm = st._norm(e["pinyin"])
            if e["pinyin"][:1].isupper():  # proper nouns only when nothing else fits
                norm = "!" + norm
            g = self.cedict.setdefault(e["simplified"], {})
            g.setdefault(norm, [])
            g[norm] += bd.useful_glosses(e["glosses"])
        self.entries = self.checked.entry_for
        self.names = dict(names or {})
        self.levels = word_levels(library, hsk)
        self.longest = max(self.checked.longest, 6)
        self.picks: list[tuple[str, str, list[str]]] = []
        self.unknown: list[str] = []

    # -- readings -------------------------------------------------------------

    def _sentence_readings(self, text: str) -> list[str]:
        """pypinyin's reading for every character of the sentence, in context."""
        from pypinyin import Style, lazy_pinyin

        out = []
        for c in text:
            out.append(None)
        idx = [i for i, c in enumerate(text) if is_hanzi(c)]
        hz = "".join(text[i] for i in idx)
        read = lazy_pinyin(hz, style=Style.TONE3, neutral_tone_with_five=True, v_to_u=True, errors=lambda x: ["?"] * len(x))
        for i, r in zip(idx, read):
            out[i] = r
        return out

    def options(self, word: str) -> list[str]:
        """Possible numbered readings of a word, most trusted first."""
        if word in self.checked.words:
            return sorted(self.checked.words[word])
        found = self.cedict.get(word, {})
        plain = sorted(k for k in found if not k.startswith("!"))
        return plain or sorted(k[1:] for k in found)

    def reading(self, word: str, context: list[str | None], before: str = "", after: str = "") -> str:
        opts = self.options(word)
        guess = " ".join(r or "?" for r in context)
        if not opts:
            self.unknown.append(word)
            return guess
        if len(opts) == 1:
            return opts[0]
        rule = rule_reading(word, before, after)
        norm = st._norm(guess)
        pick = rule if rule in opts else norm if norm in opts else opts[0]
        self.picks.append((word, pick, opts))
        return pick

    # -- splitting ------------------------------------------------------------

    def _is_word(self, w: str) -> bool:
        if w in self.checked.words:
            return True
        if w not in self.cedict:
            return False
        # CC-CEDICT also lists loose pairs such as 他用 (other use) and 很久; a
        # dictionary-only word counts only when one of its characters isn't an
        # everyday word on its own (老鹰 eagle, 卷心菜 cabbage).
        return len(w) == 1 or any(self.levels.get(c, 99) > 3 for c in w)

    def _split(self, run: str) -> list[str]:
        """Cheapest split of a run of hanzi: each word costs 1 if it is on the
        checked lists and 1.2 if only CC-CEDICT has it, so longer story words
        such as 老鹰 beat 老 + 鹰, and ties go to checked words."""
        n = len(run)
        best: list = [None] * (n + 1)
        best[0] = (0.0, [])
        for i in range(n):
            if best[i] is None:
                continue
            cost, words = best[i]
            for j in range(i + 1, min(n, i + self.longest) + 1):
                w = run[i:j]
                if not self._is_word(w) and j - i > 1:
                    continue
                c = cost + (1.0 if w in self.checked.words else 1.2 if w in self.cedict else 1.5)
                if best[j] is None or c < best[j][0] - 1e-9:
                    best[j] = (c, words + [w])
        return best[n][1]

    def find_names(self, text: str, english: str, context: list[str | None]) -> list[tuple[int, int, str]]:
        """(start, end, English name) spans whose sounds match a name on the page."""
        spans = []
        for zh, en in self.names.items():
            for m in re.finditer(re.escape(zh), text):
                spans.append((m.start(), m.end(), en))
        caps = set()
        for m in re.finditer(r"\b([A-Z][a-z]+)\b", english):
            if m.group(1).lower() not in _COMMON:
                caps.add(m.group(1))
        for name in caps:
            target = name.lower()
            best = None
            for i in range(len(text)):
                for j in range(i + 2, min(len(text), i + 6) + 1):
                    chunk = text[i:j]
                    if not all(is_hanzi(c) for c in chunk) or any(r is None for r in context[i:j]):
                        continue
                    if chunk[0] in _EDGE or chunk[-1] in _EDGE or self._everyday(chunk):
                        continue
                    sound = "".join(_letters(r) for r in context[i:j])
                    if sound[:1] != target[:1] and not (sound[:1] in "aeiouy" and target[:1] in "aeiouy"):
                        continue
                    ratio = difflib.SequenceMatcher(None, sound, target).ratio()
                    if ratio >= 0.72 and (best is None or ratio > best[0] or (ratio == best[0] and j - i > best[2] - best[1])):
                        best = (ratio, i, j)
            if best:
                spans.append((best[1], best[2], name))
        spans.sort(key=lambda s: (s[0], -(s[1] - s[0])))
        out, end = [], -1
        for s in spans:
            if s[0] >= end:
                out.append(s)
                end = s[1]
        return out

    def _everyday(self, chunk: str) -> bool:
        """True when the chunk is plain everyday words (妈妈, 黑了), so a
        sound match with an English name is a coincidence."""
        if any(not k.startswith("!") for k in self.cedict.get(chunk, {})):
            return True  # a dictionary word (游荡 to wander), not only a name
        toks, _ = self.checked._split_run(chunk)
        return toks is not None and all(self.levels.get(w, 99) <= 4 for w, _ in toks)

    def read(self, text: str, english: str = "") -> list[list]:
        """[[text], or [word, numbered pinyin, kind]] where kind is
        'w' (word) or 'n' (name)."""
        context = self._sentence_readings(text)
        names = self.find_names(text, english, context)
        out: list[list] = []
        i = 0
        run_start = None

        def flush(upto: int):
            nonlocal run_start
            if run_start is None:
                return
            pos = run_start
            for w in self._split(text[run_start:upto]):
                out.append([w, self.reading(w, context[pos:pos + len(w)], text[:pos], text[pos + len(w):]), "w"])
                pos += len(w)
            run_start = None

        while i < len(text):
            name = next((s for s in names if s[0] == i), None)
            if name:
                flush(i)
                zh = text[name[0]:name[1]]
                self.names.setdefault(zh, name[2])
                out.append([zh, " ".join(r for r in context[name[0]:name[1]]), "n"])
                i = name[1]
                continue
            if is_hanzi(text[i]):
                if run_start is None:
                    run_start = i
            else:
                flush(i)
                if out and out[-1][1:] == [] and not out[-1][0].strip() == "":
                    out[-1][0] += text[i]  # keep runs of punctuation together
                else:
                    out.append([text[i]])
            i += 1
        flush(len(text))
        return [t for t in out if t[0].strip()]


def load_names(path: Path = NAMES) -> dict[str, str]:
    out = {}
    if path.exists():
        for line in path.read_text(encoding="utf-8").splitlines():
            if line.strip() and not line.startswith("#"):
                zh, en = line.split("\t")[:2]
                out[zh.strip()] = en.strip()
    return out


def load_index(path: Path = DIR / "index.tsv") -> dict[str, dict]:
    out, head = {}, None
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        cells = line.split("\t")
        if head is None:
            head = cells
            continue
        row = dict(zip(head, cells))
        out[row["id"]] = row
    return out


def story_level(tokens: list[list], levels: dict[str, int]) -> int:
    """Lowest HSK level that covers 85% of the story's words (names left out);
    7 means beyond HSK 6."""
    lv = [min(levels.get(t[0], 99), 99) for t in tokens if len(t) > 1 and t[2] == "w"]
    if not lv:
        return 1
    for level in range(1, 7):
        if sum(1 for x in lv if x <= level) >= 0.85 * len(lv):
            return level
    return 7


def build(reader: StoryReader, library: list[dict], levels: dict[str, int], index: dict[str, dict]) -> tuple[dict, list[dict]]:
    by_word: dict[str, list[dict]] = {}
    for e in library:
        if e.get("kind", "word") == "word":
            by_word.setdefault(e["simplified"], []).append(e)
    glossary: dict[str, list] = {}
    stories, notes = [], []

    def token(t: list, en_name: str | None = None) -> list:
        if len(t) == 1:
            return [t[0]]
        word, numbered, kind = t
        try:
            marks = py.to_marks(numbered)
        except ValueError:
            marks = numbered
        if kind == "n":
            glossary.setdefault(word, [marks, f"{reader.names.get(word, '')} (a name)"])
            return [word, marks, None, 1]
        entry = next((e for e in by_word.get(word, []) if st._norm(e["pinyinNumbered"]) == numbered), None)
        if entry is None and by_word.get(word):
            entry = by_word[word][0]
        if entry:
            return [word, marks, entry["id"]]
        senses = reader.cedict.get(word, {})
        gloss = senses.get(numbered) or senses.get("!" + numbered) or next(iter(senses.values()), [])
        glossary.setdefault(word, [marks, "; ".join(gloss[:3])])
        return [word, marks, None]

    for path in sorted((DIR / "zh").glob("*.md")):
        sid = path.stem
        title, zh_pages, meta = parse_md(path.read_text(encoding="utf-8"))
        en_title, en_pages, _ = parse_md((DIR / "en" / f"{sid}.md").read_text(encoding="utf-8"))
        if len(zh_pages) != len(en_pages):
            notes.append({"id": sid, "title": title, "skipped": f"{len(zh_pages)} Chinese pages, {len(en_pages)} English"})
            continue
        all_tokens, pages, paired = [], [], 0
        for zp, ep in zip(zh_pages, en_pages):
            zs, es = split_zh(zp), split_en(ep)
            units = []
            if len(zs) == len(es):
                paired += 1
                for z, e in zip(zs, es):
                    toks = reader.read(z, ep)
                    all_tokens += toks
                    units.append({"s": [[token(t) for t in toks]], "en": e})
            else:
                sents = []
                for z in zs:
                    toks = reader.read(z, ep)
                    all_tokens += toks
                    sents.append([token(t) for t in toks])
                units.append({"s": sents, "en": ep.strip()})
            pages.append(units)
        title_toks = [token(t) for t in reader.read(title, en_title)]
        row = index.get(sid, {})
        level = story_level(all_tokens, levels)
        words = [t for t in all_tokens if len(t) > 1 and t[2] == "w"]
        stories.append({
            "id": sid,
            "title": title_toks,
            "titleEn": row.get("title") or en_title,
            "level": level,
            "words": len(words),
            "licence": row.get("licence", meta.get("license", "")),
            "original": row.get("original", ""),
            "text": meta.get("text", ""),
            "illustration": meta.get("illustration", ""),
            "translation": meta.get("translation", ""),
            "pages": pages,
        })
        notes.append({"id": sid, "title": title, "titleEn": row.get("title", en_title), "level": level,
                      "pages": len(pages), "paired": paired, "words": len(words),
                      "beyond": sum(1 for t in words if levels.get(t[0], 99) > 6),
                      "names": sorted({t[0] for t in all_tokens if len(t) > 1 and t[2] == "n"})})
    stories.sort(key=lambda s: (s["level"], s["words"], s["id"]))
    out = {
        "source": "African Storybook stories, Mandarin by the Global African Storybook Project (global-asp on GitHub)",
        "stories": stories,
        "glossary": glossary,
    }
    return out, notes


def write_report(notes: list[dict], reader: StoryReader, path: Path = OUT_REPORT) -> None:
    lines = [
        "# Read-along stories report",
        "",
        "Made by `python3 -m tools.stories`. Each story page is a paragraph; *paired* counts pages",
        "where every Chinese sentence has its own English sentence (other pages show the page's",
        "English under the whole page). *Level* is the lowest HSK level that covers 85% of the",
        "words; 7 means beyond HSK 6. *Beyond* counts words that are not in HSK 1 to 6.",
        "",
        "| id | story | level | pages | paired | words | beyond | names |",
        "|---|---|---|---|---|---|---|---|",
    ]
    for n in notes:
        if "skipped" in n:
            lines.append(f"| {n['id']} | {n['title']} | skipped: {n['skipped']} | | | | | |")
            continue
        lines.append(f"| {n['id']} | {n['title']} ({n['titleEn']}) | {n['level']} | {n['pages']} | {n['paired']} | "
                     f"{n['words']} | {n['beyond']} | {' '.join(n['names'])} |")
    lines += ["", "## Names found", "",
              "Matched by sound against the English page, or listed in tools/sources/stories/names.tsv.", ""]
    lines += [f"- {zh} = {en}" for zh, en in sorted(reader.names.items())]
    picks = Counter((w, p, " / ".join(o)) for w, p, o in reader.picks)
    lines += ["", "## Readings picked", "",
              "Words with more than one reading, and the reading picked: by the rules in rule_reading()",
              "for the commonest (只, 得, 长, 种 ...), otherwise by pypinyin from the sentence. Worth a",
              "look if one seems wrong.", "",
              "| word | picked | could be | times |", "|---|---|---|---|"]
    for (w, p, o), k in sorted(picks.items(), key=lambda x: -x[1]):
        lines.append(f"| {w} | {py.to_marks(p) if p else p} | {o} | {k} |")
    if reader.unknown:
        lines += ["", "## Not in CC-CEDICT", "", "Read by pypinyin alone:", ""]
        lines += [f"- {w} ({k})" for w, k in Counter(reader.unknown).most_common()]
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--cedict", help="local CC-CEDICT file (default: download from MDBG)")
    ap.add_argument("--hsk", help="local complete.json (default: download)")
    args = ap.parse_args(argv)
    if not (DIR / "zh").exists():
        raise SystemExit("no stories in tools/sources/stories: run python3 -m tools.fetch_stories first")
    cedict = bd.load_cedict(args.cedict)
    hsk = bd.load_hsk(args.hsk)
    library = json.loads(LIBRARY.read_text(encoding="utf-8"))["entries"]
    reader = StoryReader(cedict, library, hsk, load_names())
    out, notes = build(reader, library, word_levels(library, hsk), load_index())
    OUT_APP.write_text(json.dumps(out, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
    write_report(notes, reader)
    print(f"{len(out['stories'])} stories, {len(out['glossary'])} words outside the library -> "
          f"{OUT_APP.relative_to(ROOT)}, {OUT_REPORT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
