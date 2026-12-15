#!/usr/bin/env python3
"""Build Table II as a native HTML table from the paper's LaTeX (tables/main_comparison.tex).

Each body row is converted cell by cell: \\textbf stays bold, \\textit stays italic (the oracle-corrected
DC-Gaussian row), and each \\cite becomes the bracketed reference number the paper prints, in the order
of the paper's bibliography; a cited method's name also links to its project page. The header rows
are written here, so a change to the paper's columns shows up as a column-count error rather than
silently. The result replaces the text between
<!-- table:main_comparison --> and <!-- /table:main_comparison --> in index.html.

Usage: python3 tools/build-results-table.py /path/to/paper-source [--check]
       (the paper source is the arXiv 2610.34632 source archive, unpacked)
"""
import argparse
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# the reference numbers Table II prints, in the paper's bibliography order
CITES = {"3dgs": 1, "dcgaussian": 2, "robustsplat": 3, "xld": 4, "wayve": 5}
# each reference number links to the cited work's project page (the one its paper gives, or the one the
# caption already links), opening in a new tab; the name before it stays plain text
URLS = {"3dgs": "https://repo-sam.inria.fr/fungraph/3d-gaussian-splatting/",
        "dcgaussian": "https://linhanwang.github.io/dcgaussian/",
        "robustsplat": "https://fcyycf.github.io/RobustSplat/",
        "xld": "https://3d-aigc.github.io/XLD/",
        "wayve": "https://wayve.ai/labs/wayvescenes101/"}
UP, DOWN = '<span class="rs-arrow">&uarr;</span>', '<span class="rs-arrow">&darr;</span>'
METRICS = (f'<th scope="col" class="rs-sep">PSNR&nbsp;{UP}</th><th scope="col">SSIM&nbsp;{UP}</th>'
           f'<th scope="col">LPIPS&nbsp;{DOWN}</th>')


def cite(keys):
    """\\cite{a,b} -> [N, M], each number a link to its work's page; fails on a key with no number or URL."""
    links = []
    for k in (k.strip() for k in keys.split(",")):
        if k not in CITES or k not in URLS:
            raise SystemExit(f"cited key {k!r} has no reference number or URL in build-results-table.py")
        links.append(f'<a class="rs-cite" href="{URLS[k]}" target="_blank" rel="noopener noreferrer">{CITES[k]}</a>')
    return "[" + ", ".join(links) + "]"


def cell(s):
    s = re.sub(r"\s*~?\\cite\{([^}]*)\}", lambda m: " " + cite(m.group(1)), s.strip())
    s = re.sub(r"\\textbf\{([^{}]*)\}", r"<strong>\1</strong>", s)
    s = re.sub(r"\\textit\{([^{}]*)\}", r"<em>\1</em>", s)
    assert "\\" not in s and "$" not in s, s
    return s


XLD, WAYVE = cell(r"XLD~\cite{xld}"), cell(r"Wayve~\cite{wayve}")
HEADER = ('<tr><th scope="col" rowspan="2">Method</th>'
          '<th scope="colgroup" colspan="3" class="rs-sep">RIDE-Splat Dataset (Ours)</th>'
          f'<th scope="colgroup" colspan="3" class="rs-sep">{XLD}</th>'
          f'<th scope="colgroup" colspan="3" class="rs-sep">{WAYVE}</th></tr>\n'
          f'<tr>{METRICS}{METRICS}{METRICS}</tr>')


def method(s):
    """The row header: the method's name as plain text, then its linked reference number."""
    return cell(s)


def build(paper):
    tex = (Path(paper) / "tables/main_comparison.tex").read_text()
    body = tex.split("\\midrule", 1)[1].split("\\bottomrule", 1)[0]
    rows = []
    for r in re.split(r"\\\\\s*\n", body):
        if not r.strip():
            continue
        raw = r.split("&")
        cells = [method(raw[0])] + [cell(c) for c in raw[1:]]
        assert len(cells) == 10, cells
        cls = ' class="is-ours"' if "(Ours)" in cells[0] else ' class="is-variant"' if cells[0].startswith("<em>") else ""
        sep = ' class="rs-sep"'   # each dataset's columns open with a rule
        tds = "".join(f'<td{sep if k in (0, 3, 6) else ""}>{c}</td>' for k, c in enumerate(cells[1:]))
        rows.append(f'<tr{cls}><th scope="row">{cells[0]}</th>{tds}</tr>')
    return ('<div class="rs-table-scroll" role="region" aria-labelledby="main-results-caption" tabindex="0">\n'
            f'<table class="rs-table">\n<thead>\n{HEADER}\n</thead>\n<tbody>\n' + "\n".join(rows)
            + "\n</tbody>\n</table>\n</div>")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("paper", help="unpacked paper source (contains tables/main_comparison.tex)")
    ap.add_argument("--check", action="store_true", help="fail if index.html differs from the paper")
    args = ap.parse_args()
    page = ROOT / "index.html"
    html = page.read_text()
    pat = re.compile(r"(<!-- table:main_comparison -->).*?\n([ \t]*)(<!-- /table:main_comparison -->)", re.S)
    assert pat.search(html), "table markers not found"
    html = pat.sub(lambda m: m.group(1) + "\n" + build(args.paper) + "\n" + m.group(2) + m.group(3), html)
    if args.check:
        raise SystemExit(0 if html == page.read_text() else "index.html Table II differs from the paper")
    page.write_text(html)
    print("index.html: Table II rebuilt from", args.paper)


if __name__ == "__main__":
    main()
