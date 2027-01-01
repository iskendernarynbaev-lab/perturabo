#!/usr/bin/env python3
"""Сверяет строки из кода с каталогом: у каждой должны быть русский и английский варианты.
Запуск: ./run.sh build && python3 Tools/check-strings.py"""
import glob, json, os, re, sys

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sources = {os.path.realpath(p) for p in glob.glob(f"{root}/AgentBuilder/**/*.swift", recursive=True)}
pattern = os.path.expanduser("~/Library/Developer/Xcode/DerivedData/AgentBuilder-cli/Build/Intermediates.noindex/AgentBuilder.build/Debug/AgentBuilder.build/**/*.stringsdata")
used = {}
for path in glob.glob(pattern, recursive=True):
    data = json.load(open(path))
    if os.path.realpath(data["source"]) not in sources: continue
    for entry in data["tables"].get("Localizable", []):
        used.setdefault(entry["key"], os.path.basename(data["source"]))
if not used: sys.exit("Строк не нашлось: сначала ./run.sh build")

catalog = json.load(open(f"{root}/AgentBuilder/Resources/Localizable.xcstrings"))["strings"]
def texts(unit):
    if "stringUnit" in unit: return [unit["stringUnit"]["value"]]
    return [v["stringUnit"]["value"] for v in unit["variations"]["plural"].values()]
def args(s): return sorted(re.findall(r"%(?:\d+\$)?(@|lld)", s))

bad = []
for key, file in sorted(used.items()):
    if key and not re.search(r"[A-Za-zА-Яа-яЁё]", re.sub(r"%(?:\d+\$)?(@|lld)", "", key)): continue
    if not key: continue
    found = catalog.get(key, {}).get("localizations", {})
    for lang in ("ru", "en"):
        if lang not in found: bad.append(f"{lang}: нет «{key}» ({file})"); continue
        for text in texts(found[lang]):
            if args(text) != args(key): bad.append(f"{lang}: другие подстановки «{key}» -> «{text}»")
            if lang == "en" and re.search("[А-Яа-яЁё]", text): bad.append(f"en: кириллица «{text}»")
bad += [f"лишняя строка «{k}»" for k in catalog if k not in used]
if "--list" in sys.argv: print("\n".join(json.dumps([f, k], ensure_ascii=False) for k, f in sorted(used.items(), key=lambda x: x[1])))
else: print("\n".join(bad) or f"Строк: {len(used)}, у всех есть перевод")
sys.exit(1 if bad and "--list" not in sys.argv else 0)
