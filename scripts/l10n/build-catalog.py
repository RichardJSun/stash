#!/usr/bin/env python3
"""Builds Apps/Stash/Resources/Localizable.xcstrings from scripts/l10n/strings.tsv (P5).
The TSV is the source of truth: English key, then one column per language. Run after editing it."""
import csv, json, os

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
rows = list(csv.reader(open(os.path.join(ROOT, "scripts/l10n/strings.tsv"), encoding="utf-8"), delimiter="\t"))
header, langs = rows[0], rows[0][1:]
strings = {}
for row in rows[1:]:
    key = row[0]
    if not key or key in strings:
        continue
    strings[key] = {"extractionState": "manual", "localizations": {
        lang: {"stringUnit": {"state": "translated", "value": value}} for lang, value in zip(langs, row[1:]) if value
    }}
catalog = {"sourceLanguage": "en", "strings": dict(sorted(strings.items())), "version": "1.0"}
out = os.path.join(ROOT, "Apps/Stash/Resources/Localizable.xcstrings")
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, "w", encoding="utf-8") as f:
    json.dump(catalog, f, ensure_ascii=False, indent=2, separators=(",", " : "))
    f.write("\n")
print(f"{len(strings)} strings × {len(langs)} languages -> {os.path.relpath(out, ROOT)}")
