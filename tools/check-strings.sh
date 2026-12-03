#!/bin/bash
# Compares the L("…") keys in the sources with the table in Strings.swift.
# A missing key degrades silently to English, so this runs as part of a release.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - <<'PY'
import re, glob, sys
used = set()
for f in glob.glob('Sources/Myosotis/*.swift'):
    if f.endswith(('Strings.swift', 'SelfTest.swift')): continue
    for m in re.finditer(r'\bL\(\s*"((?:[^"\\]|\\.)*)"', open(f, encoding='utf-8').read()):
        used.add(m.group(1))
src = open('Sources/Myosotis/Strings.swift', encoding='utf-8').read()
indirect = set(re.findall(r'"([^"]+)"', src.split('indirectKeys = [',1)[1].split(']',1)[0]))
body = src.split('static let french: [String: String] = [',1)[1]
keys = set(m.group(1) for m in re.finditer(r'^\s*"((?:[^"\\]|\\.)*)":', body, re.M))
missing = sorted(used - keys)
unused  = sorted(keys - used - indirect)
for k in missing: print("manque dans la table :", k)
for k in unused:  print("inutilisee           :", k)
print(f"{len(keys)} cles, {len(missing)} manquantes, {len(unused)} inutilisees")
sys.exit(1 if missing or unused else 0)
PY
