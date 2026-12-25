#!/usr/bin/env python3
"""Download the Mandarin picture stories and their English originals.

The stories come from the African Storybook (africanstorybook.org), translated
into Mandarin by the Global African Storybook Project (Storybooks Canada and
Global Storybooks). Each story has its own licence, CC BY or CC BY-NC (3.0 or
4.0), recorded in index.tsv.

  * Mandarin text: github.com/global-asp/global-asp, folder zh/
  * English text:  github.com/global-asp/asp-source, folder en/
  * Licences and links back to each original: global-asp's MASTER.md

The Markdown files are copied as they are (a line "##" is a page break), so
the Chinese is copied by machine, never retyped. checksums.tsv records the
SHA-256 of each file.

    python3 -m tools.fetch_stories [--from DIR]   # DIR holds the two unpacked archives
"""

from __future__ import annotations

import argparse
import hashlib
import io
import re
import tarfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DIR = ROOT / "tools" / "sources" / "stories"
ARCHIVES = {
    "global-asp": "https://codeload.github.com/global-asp/global-asp/tar.gz/refs/heads/master",
    "asp-source": "https://codeload.github.com/global-asp/asp-source/tar.gz/refs/heads/master",
}


def _download(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "languagelibrary-data-tools"})
    with urllib.request.urlopen(req, timeout=300) as r:
        return r.read()


def _members(raw: bytes) -> dict[str, bytes]:
    """Files in a GitHub archive, by path without the top folder."""
    out = {}
    with tarfile.open(fileobj=io.BytesIO(raw), mode="r:gz") as tar:
        for m in tar.getmembers():
            if m.isfile():
                path = m.name.split("/", 1)[1] if "/" in m.name else m.name
                out[path] = tar.extractfile(m).read()
    return out


def _from_dir(folder: Path) -> dict[str, bytes]:
    return {str(p.relative_to(folder)): p.read_bytes() for p in folder.rglob("*") if p.is_file()}


def parse_master(text: str) -> dict[str, tuple[str, str, str]]:
    """Story id -> (English title, link to the original, licence) from MASTER.md."""
    out = {}
    row = re.compile(r"^(\d{4})\s*\|\s*\[([^\]]+)\]\(([^)]+)\)\s*\|\s*\[([^\]]+)\]\(([^)]+)\)")
    for line in text.splitlines():
        m = row.match(line.strip())
        if m:
            sid, title, url, lic, lic_url = m.groups()
            version = re.search(r"/(\d\.\d)/", lic_url)
            out[sid] = (title.strip(), url.strip(), f"{lic.replace('CC-', 'CC ', 1)} {version.group(1) if version else ''}".strip())
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--from", dest="src", help="folder holding unpacked global-asp-master and asp-source-master")
    args = ap.parse_args(argv)
    if args.src:
        gasp = _from_dir(Path(args.src) / "global-asp-master")
        asp = _from_dir(Path(args.src) / "asp-source-master")
    else:
        gasp = _members(_download(ARCHIVES["global-asp"]))
        asp = _members(_download(ARCHIVES["asp-source"]))
    master = parse_master(gasp["MASTER.md"].decode("utf-8"))
    english = {Path(p).name[:4]: data for p, data in asp.items() if p.startswith("en/") and re.match(r"en/\d{4}_", p)}
    (DIR / "zh").mkdir(parents=True, exist_ok=True)
    (DIR / "en").mkdir(parents=True, exist_ok=True)
    rows, sums = [], []
    for path in sorted(p for p in gasp if re.match(r"zh/\d{4}_.*\.md$", p)):
        sid = Path(path).name[:4]
        if sid not in english or sid not in master:
            print(f"skipped {sid}: no English original or no licence row")
            continue
        for lang, data in (("zh", gasp[path]), ("en", english[sid])):
            (DIR / lang / f"{sid}.md").write_bytes(data)
            sums.append(f"{lang}/{sid}.md\t{hashlib.sha256(data).hexdigest()}")
        title, url, lic = master[sid]
        rows.append(f"{sid}\t{title}\t{lic}\t{url}")
    (DIR / "index.tsv").write_text(
        "# Stories from the African Storybook, Mandarin by the Global African Storybook Project.\n"
        "# Licence and original link per story, from global-asp MASTER.md.\n"
        "id\ttitle\tlicence\toriginal\n" + "\n".join(rows) + "\n", encoding="utf-8")
    (DIR / "checksums.tsv").write_text("file\tsha256\n" + "\n".join(sums) + "\n", encoding="utf-8")
    print(f"{len(rows)} stories -> {DIR.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
