# Collects tr('key', 'English') calls into assets/l10n/en.source.json for translators.
# Usage: python tool/extract_strings.py .
import json
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else '.')
BS = chr(92)
pattern = re.compile(
    r"tr\(\s*'([^']+)'\s*,\s*'((?:[^'" + BS + BS + r"]|" + BS + BS + r".)*)'", re.S
)
dq = re.compile(r"tr\(\s*'([^']+)'\s*,\s*\"([^\"]*)\"", re.S)
out = {}
for f in sorted((root / 'lib').rglob('*.dart')):
    src = f.read_text(encoding='utf-8')
    for m in dq.finditer(src):
        out.setdefault(m.group(1), m.group(2))
    for m in pattern.finditer(src):
        key = m.group(1)
        text = m.group(2).replace(BS + "'", "'").replace(BS + 'n', '\n')
        if key in out and out[key] != text:
            print(f'conflict {key}: {out[key]!r} vs {text!r}')
        out.setdefault(key, text)
target = root / 'assets' / 'l10n' / 'en.source.json'
target.write_text(json.dumps(out, ensure_ascii=False, indent=1, sort_keys=True), encoding='utf-8')
print(len(out), 'strings')
