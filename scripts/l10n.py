#!/usr/bin/env python3
"""앱 화면 문자열 카탈로그(Resources/Localizable.xcstrings) 관리.

원문은 한국어이고 한국어 원문이 곧 키다. 키는 컴파일러가 뽑는다
(LocalizedStringKey 리터럴, String(localized:)).

  python3 scripts/l10n.py sync              # 빌드해서 키를 뽑아 카탈로그에 맞춘다(없어진 키는 지움)
  python3 scripts/l10n.py missing en        # en 번역이 없는 키를 JSON으로 출력 {키: ""}
  python3 scripts/l10n.py import en en.json # {키: 번역} 을 카탈로그에 넣는다
  python3 scripts/l10n.py check             # 언어별 빠진 번역 수, 서식 지정자 불일치
"""
import glob
import json
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
CATALOG = os.path.join(ROOT, "Resources", "Localizable.xcstrings")
LANGS = ["en", "ja", "zh-Hans", "zh-Hant", "ar", "de", "fr", "es", "it", "pt", "nl", "pl", "ru", "uk", "sv"]
SPEC = re.compile(r"%(?:(\d+)\$)?(llu|lld|lu|ld|u|d|@|f|\.\d+f|%)")


def load():
    if os.path.exists(CATALOG):
        return json.load(open(CATALOG, encoding="utf-8"))
    return {"sourceLanguage": "ko", "strings": {}, "version": "1.0"}


def save(cat):
    cat["strings"] = dict(sorted(cat["strings"].items()))
    with open(CATALOG, "w", encoding="utf-8") as f:
        json.dump(cat, f, ensure_ascii=False, indent=2, separators=(",", " : "))
        f.write("\n")


def needs_translation(key):
    # 서식 지정자·기호·영문 고유명사만 있는 키는 번역하지 않는다.
    return bool(re.search(r"[가-힣]", key))


def extract():
    out = tempfile.mkdtemp(prefix="gh-l10n-")
    for product in ("GestureHub", "gesturectl"):
        subprocess.run(
            ["swift", "build", "-c", "release", "--product", product,
             "-Xswiftc", "-emit-localized-strings", "-Xswiftc", "-emit-localized-strings-path", "-Xswiftc", out],
            cwd=ROOT, check=True)
    keys = {}
    for f in glob.glob(os.path.join(out, "*.stringsdata")):
        d = json.load(open(f, encoding="utf-8"))
        for table, items in d["tables"].items():
            if table != "Localizable":
                continue
            for e in items:
                if e.get("comment"):
                    keys[e["key"]] = e["comment"]
                else:
                    keys.setdefault(e["key"], "")
    return keys


def sync():
    cat = load()
    keys = extract()
    strings = cat["strings"]
    added = [k for k in keys if k not in strings]
    removed = [k for k in strings if k not in keys]
    for k in removed:
        del strings[k]
    for k, comment in keys.items():
        entry = strings.setdefault(k, {})
        if comment:
            entry["comment"] = comment
        if not needs_translation(k):
            entry["shouldTranslate"] = False
            entry.pop("localizations", None)
        else:
            entry.pop("shouldTranslate", None)
    save(cat)
    print(f"키 {len(strings)}개 (새로 {len(added)}, 지움 {len(removed)})")


def specs(s):
    return sorted(m.group(2) for m in SPEC.finditer(s) if m.group(2) != "%")


def missing(lang):
    cat = load()
    out = {k: "" for k, e in cat["strings"].items()
           if e.get("shouldTranslate", True) and lang not in e.get("localizations", {})}
    json.dump(out, sys.stdout, ensure_ascii=False, indent=1)
    print()


def import_(lang, path):
    cat = load()
    data = json.load(open(path, encoding="utf-8"))
    bad, n = [], 0
    for k, v in data.items():
        if k not in cat["strings"] or not v:
            continue
        if specs(k) != specs(v):
            bad.append(k)
            continue
        loc = cat["strings"][k].setdefault("localizations", {})
        loc[lang] = {"stringUnit": {"state": "translated", "value": v}}
        n += 1
    save(cat)
    print(f"{lang}: {n}개 넣음, 서식 불일치 {len(bad)}개")
    for k in bad:
        print("  서식 불일치:", k)


def check():
    cat = load()
    total = sum(1 for e in cat["strings"].values() if e.get("shouldTranslate", True))
    ok = True
    for lang in LANGS:
        have = sum(1 for e in cat["strings"].values()
                   if e.get("shouldTranslate", True) and lang in e.get("localizations", {}))
        mism = [k for k, e in cat["strings"].items()
                if lang in e.get("localizations", {})
                and specs(k) != specs(e["localizations"][lang]["stringUnit"]["value"])]
        dash = [k for k, e in cat["strings"].items()
                if "\u2014" in e.get("localizations", {}).get(lang, {}).get("stringUnit", {}).get("value", "")]
        print(f"{lang:8} {have}/{total}  서식 불일치 {len(mism)}  줄표 {len(dash)}")
        ok = ok and have == total and not mism and not dash
    return 0 if ok else 1


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "sync":
        sync()
    elif cmd == "missing":
        missing(sys.argv[2])
    elif cmd == "import":
        import_(sys.argv[2], sys.argv[3])
    elif cmd == "check":
        sys.exit(check())
    else:
        print(__doc__)
        sys.exit(2)
