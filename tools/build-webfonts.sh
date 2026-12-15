#!/bin/bash
#
# Rebuild the self-hosted icon webfonts: the Font Awesome and Academicons subsets.
#
# The page uses a handful of icons out of Font Awesome's ~2000 and Academicons'
# ~150. Shipping both in full cost two render-blocking third-party stylesheets
# (109 KB) plus 341 KB of webfonts, and a 1.2 MB fontawesome.all.min.js that
# duplicated the CSS beside it. Subsetting brings the icons to ~2 KB.
#
# The text face, Inter (static/webfonts/inter-latin.woff2, static/css/inter.css), is vendored
# from the Inter release as one variable file and is not rebuilt here.
#
# Run this after adding or removing an icon in the markup. It scans for the
# classes actually used, so no list needs maintaining by hand.
#
# Requires: fontTools + brotli  (pip3 install --user fonttools brotli)
#
# Usage: tools/build-webfonts.sh
#
set -euo pipefail

FA_VERSION="6.6.0"
FA_CDN="https://cdnjs.cloudflare.com/ajax/libs/font-awesome/${FA_VERSION}"
AI_CDN="https://cdn.jsdelivr.net/gh/jpswalsh/academicons@1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

PYBIN="$(python3 -c 'import site; print(site.USER_BASE + "/bin")')"
export PATH="$PYBIN:$PATH"

command -v pyftsubset >/dev/null || {
  echo "pyftsubset not found. Run: pip3 install --user fonttools brotli" >&2
  exit 1
}

mkdir -p "$ROOT/static/webfonts"

echo "==> Fetching Font Awesome ${FA_VERSION} and Academicons"
curl -sL "${FA_CDN}/css/all.min.css" -o "$WORK/fa.css"
curl -sL "${FA_CDN}/webfonts/fa-solid-900.woff2" -o "$WORK/fa-solid-900.woff2"
curl -sL "${FA_CDN}/webfonts/fa-brands-400.woff2" -o "$WORK/fa-brands-400.woff2"
curl -sL "${AI_CDN}/css/academicons.min.css" -o "$WORK/ai.css"
curl -sL "${AI_CDN}/fonts/academicons.ttf" -o "$WORK/academicons.ttf"

echo "==> Scanning for icon classes in use"
python3 - "$ROOT" "$WORK" <<'PY'
import json, os, re, sys
from fontTools.ttLib import TTFont

root, work = sys.argv[1], sys.argv[2]

# Classes appear in markup (class="..."), and in JS that swaps an icon (the
# BibTeX copy button toggles fa-copy to fa-check).
used = set()
for base, dirs, files in os.walk(root):
    dirs[:] = [d for d in dirs if not d.startswith((".", "_", "node_modules"))]
    for name in files:
        if not name.endswith((".html", ".js")) or name.startswith("_"):
            continue
        # Vendored bundles reference every icon in the library.
        if "min.js" in name:
            continue
        text = open(os.path.join(base, name), encoding="utf-8",
                    errors="ignore").read()
        for pat in (r'class="([^"]*)"',
                    r'''class(?:Name)?\s*=\s*['"]([^'"]*)['"]''',
                    r'''class=\\?["']([^"'\\]*)''',
                    r'''classList\.(?:add|remove|toggle|contains)\(\s*['"]([^'"]+)['"]''',
                    r'''['"](fa-[a-z0-9-]+)['"]'''):
            for m in re.finditer(pat, text):
                used.update(m.group(1).split())

STYLE_CLASSES = {"fa-brands", "fa-solid", "fa-regular", "fa-spin", "fa-fw",
                 "fa-lg", "fa-2x", "fa-3x", "fa-pulse", "fa-border"}
fa_icons = {c for c in used
            if re.fullmatch(r"fa-[a-z0-9-]+", c) and c not in STYLE_CLASSES}
ai_icons = {c for c in used if re.fullmatch(r"ai-[a-z0-9-]+", c)}

# Resolve each class to its codepoint. Aliases share one rule, so match the
# exact selector token rather than a substring.
fa_css = open(os.path.join(work, "fa.css"), encoding="utf-8").read()
groups = []
for m in re.finditer(r'([^{}]*)\{content:"\\([0-9a-f]+)"\}', fa_css):
    sels = {s.strip().replace(":before", "") for s in m.group(1).split(",")}
    groups.append((sels, m.group(2)))

resolved, unknown = {}, []
for icon in sorted(fa_icons):
    for sels, cp in groups:
        if "." + icon in sels:
            resolved[icon] = cp
            break
    else:
        unknown.append(icon)

# Assign each icon to a family by checking the real font cmaps, not a hardcoded
# list of brand names.
cmaps = {}
for fam, path in (("solid", "fa-solid-900.woff2"), ("brand", "fa-brands-400.woff2")):
    font = TTFont(os.path.join(work, path))
    chars = set()
    for table in font["cmap"].tables:
        chars |= set(table.cmap.keys())
    cmaps[fam] = chars

split = {"solid": {}, "brand": {}, "academicons": {}}
for icon, cp in resolved.items():
    n = int(cp, 16)
    if n in cmaps["brand"]:
        split["brand"][icon] = cp
    elif n in cmaps["solid"]:
        split["solid"][icon] = cp
    else:
        unknown.append(icon)

ai_css = open(os.path.join(work, "ai.css"), encoding="utf-8").read()
for icon in sorted(ai_icons):
    m = re.search(r"\." + re.escape(icon) + r':before\s*\{\s*content:\s*"\\([0-9a-f]+)"',
                  ai_css)
    if m:
        split["academicons"][icon] = m.group(1)
    else:
        unknown.append(icon)

print(f"    {len(split['solid'])} solid, {len(split['brand'])} brand, "
      f"{len(split['academicons'])} academicons")
if unknown:
    print(f"    WARNING: could not resolve: {sorted(set(unknown))}")

json.dump(split, open(os.path.join(work, "split.json"), "w"))
for fam in split:
    codes = ",".join("U+" + cp for cp in sorted(split[fam].values()))
    open(os.path.join(work, f"{fam}.unicodes"), "w").write(codes)
PY

echo "==> Subsetting icon fonts"
for spec in "solid:fa-solid-900.woff2:fa-solid-900" \
            "brand:fa-brands-400.woff2:fa-brands-400" \
            "academicons:academicons.ttf:academicons"; do
  fam="${spec%%:*}"; rest="${spec#*:}"; src="${rest%%:*}"; out="${rest##*:}"
  pyftsubset "$WORK/$src" \
    --unicodes-file="$WORK/$fam.unicodes" \
    --flavor=woff2 --layout-features='' --no-hinting --desubroutinize \
    --output-file="$ROOT/static/webfonts/$out.woff2" 2>/dev/null
  before=$(stat -f%z "$WORK/$src")
  after=$(stat -f%z "$ROOT/static/webfonts/$out.woff2")
  python3 -c "print(f'    $out.woff2: {$before/1024:.1f} KB -> {$after/1024:.1f} KB')"
done

echo "==> Verifying every glyph survived with an outline"
python3 - "$ROOT" "$WORK" <<'PY'
import json, os, sys
from fontTools.ttLib import TTFont

root, work = sys.argv[1], sys.argv[2]
split = json.load(open(os.path.join(work, "split.json")))
files = {"solid": "fa-solid-900.woff2", "brand": "fa-brands-400.woff2",
         "academicons": "academicons.woff2"}

failed = False
for fam, wanted in split.items():
    if not wanted:
        continue
    font = TTFont(os.path.join(root, "static/webfonts", files[fam]))
    chars = {}
    for table in font["cmap"].tables:
        chars.update(table.cmap)
    glyf = font["glyf"] if "glyf" in font else None
    for icon, cp in wanted.items():
        n = int(cp, 16)
        if n not in chars:
            print(f"    MISSING {icon} U+{cp.upper()}")
            failed = True
        elif glyf is not None and glyf[chars[n]].numberOfContours == 0:
            print(f"    BLANK OUTLINE {icon} U+{cp.upper()}")
            failed = True

# The stylesheet is hand-maintained; make sure it agrees with the fonts.
import re
css = open(os.path.join(root, "static/css/icons.css"), encoding="utf-8").read()
declared = {m.group(1): m.group(2).lower() for m in re.finditer(
    r'\.((?:fa|ai)-[a-z0-9-]+)::before\s*\{\s*content:\s*"\\([0-9a-f]+)"', css)}
wanted_all = {k: v.lower() for fam in split.values() for k, v in fam.items()}

for icon, cp in wanted_all.items():
    if icon not in declared:
        print(f"    icons.css is MISSING a rule for {icon} (U+{cp.upper()})")
        failed = True
    elif declared[icon] != cp:
        print(f"    icons.css codepoint mismatch for {icon}: "
              f"{declared[icon]} vs {cp}")
        failed = True
for icon in set(declared) - set(wanted_all):
    print(f"    icons.css declares unused icon: {icon}")

if failed:
    sys.exit("Subset and stylesheet disagree; fix static/css/icons.css.")
print(f"    {len(declared)} glyph rules, consistent with the subset fonts")
PY


echo
echo "Done. Run ./cache_bust.py --apply so the new files are picked up."
