#!/usr/bin/env python3
"""웹사이트(docs/)를 16개 언어로 만든다.

원문은 site/ 의 한국어 HTML이다. 문장 단위로 잘라 site/i18n/<언어>.json 의 번역으로 바꿔
docs/(영어, 기본) 와 docs/<언어>/ 에 쓴다. 한국어는 docs/ko/ 에 원문 그대로 들어간다.

  python3 scripts/site.py extract           # site/i18n/source.json 을 다시 만든다
  python3 scripts/site.py missing <lang>    # 빠진 번역 키를 JSON으로 출력
  python3 scripts/site.py check [lang]      # 언어별 빠짐·태그 불일치·줄표 검사
  python3 scripts/site.py build             # docs/ 페이지와 sitemap.xml 을 만든다

번역 키 추가·변경 순서: site/*.html 수정 → extract → missing <lang> 로 번역 → check → build.
"""
import html
import json
import os
import re
import sys
from html.parser import HTMLParser

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "site")
DOCS = os.path.join(ROOT, "docs")
I18N = os.path.join(SRC, "i18n")
BASE = "https://froloth.github.io/GestureHub/"
PAGES = ["index.html", "guide/index.html", "blog/index.html"]

# 코드, 경로, html lang, og:locale, 그 언어로 쓴 이름, "언어"라는 낱말
LANGS = [
    ("en", "", "en", "en_US", "English", "Language"),
    ("ko", "ko/", "ko", "ko_KR", "한국어", "언어"),
    ("ja", "ja/", "ja", "ja_JP", "日本語", "言語"),
    ("zh-Hans", "zh-hans/", "zh-Hans", "zh_CN", "简体中文", "语言"),
    ("zh-Hant", "zh-hant/", "zh-Hant", "zh_TW", "繁體中文", "語言"),
    ("ar", "ar/", "ar", "ar_AR", "العربية", "اللغة"),
    ("de", "de/", "de", "de_DE", "Deutsch", "Sprache"),
    ("fr", "fr/", "fr", "fr_FR", "Français", "Langue"),
    ("es", "es/", "es", "es_ES", "Español", "Idioma"),
    ("it", "it/", "it", "it_IT", "Italiano", "Lingua"),
    ("pt", "pt/", "pt", "pt_BR", "Português", "Idioma"),
    ("nl", "nl/", "nl", "nl_NL", "Nederlands", "Taal"),
    ("pl", "pl/", "pl", "pl_PL", "Polski", "Język"),
    ("ru", "ru/", "ru", "ru_RU", "Русский", "Язык"),
    ("uk", "uk/", "uk", "uk_UA", "Українська", "Мова"),
    ("sv", "sv/", "sv", "sv_SE", "Svenska", "Språk"),
]
RTL = {"ar"}
HANGUL = re.compile(r"[가-힣]")
VOID = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"}
BLOCK = {
    "html", "head", "body", "title", "header", "nav", "main", "section", "article", "aside", "footer",
    "div", "p", "ul", "ol", "li", "h1", "h2", "h3", "h4", "h5", "h6", "figure", "figcaption", "picture",
    "table", "thead", "tbody", "tfoot", "tr", "td", "th", "caption", "dl", "dt", "dd", "details", "summary",
    "blockquote", "pre", "form", "label", "button", "option", "select", "textarea", "video", "noscript",
}
OPAQUE = {"svg", "style", "script", "template"}
ATTRS = {"alt", "title", "aria-label", "placeholder", "data-download"}
META_KEYS = {"description", "keywords", "og:title", "og:description", "twitter:title", "twitter:description", "og:image:alt"}
EM_DASH = "\u2014"


def norm(s):
    return re.sub(r"\s+", " ", s).strip()


class Tokens(HTMLParser):
    """원문 위치(start, end)가 붙은 토큰 목록."""

    def __init__(self, text):
        super().__init__(convert_charrefs=False)
        self.text = text
        self.lines = [0]
        for m in re.finditer("\n", text):
            self.lines.append(m.end())
        self.toks = []
        self.feed(text)
        self.close()
        for i, t in enumerate(self.toks):
            t["end"] = self.toks[i + 1]["start"] if i + 1 < len(self.toks) else len(text)

    def pos(self):
        line, col = self.getpos()
        return self.lines[line - 1] + col

    def add(self, kind, **kw):
        self.toks.append(dict(kind=kind, start=self.pos(), **kw))

    def handle_starttag(self, tag, attrs):
        self.add("start", tag=tag, attrs=attrs, raw=self.get_starttag_text())

    def handle_startendtag(self, tag, attrs):
        self.add("start", tag=tag, attrs=attrs, raw=self.get_starttag_text(), selfclose=True)

    def handle_endtag(self, tag):
        self.add("end", tag=tag)

    def handle_data(self, data):
        self.add("data", data=data)

    def handle_entityref(self, name):
        self.add("data", data=f"&{name};")

    def handle_charref(self, name):
        self.add("data", data=f"&#{name};")

    def handle_comment(self, data):
        self.add("comment")

    def handle_decl(self, decl):
        self.add("decl")

    def unknown_decl(self, data):
        self.add("decl")


def analyze(text):
    """번역 단위 목록: (start, end, key, kind). kind는 text|attr|jsonld."""
    toks = Tokens(text).toks
    units = []
    run = []
    stack = []
    skip_until = None
    in_pre = 0

    def flush():
        nonlocal run
        r = run
        run = []
        while r and r[0]["kind"] == "data" and not r[0]["data"].strip():
            r = r[1:]
        while r and r[-1]["kind"] == "data" and not r[-1]["data"].strip():
            r = r[:-1]
        # 짝이 맞지 않는 앞뒤 태그를 떼어 낸다.
        changed = True
        while r and changed:
            changed = False
            bal = balance(r)
            if r and r[0]["kind"] == "start" and not r[0].get("selfclose") and r[0]["tag"] not in VOID and id(r[0]) in bal:
                r = r[1:]; changed = True
            elif r and r[-1]["kind"] == "end" and id(r[-1]) in bal:
                r = r[:-1]; changed = True
            while r and r[0]["kind"] == "data" and not r[0]["data"].strip():
                r = r[1:]
            while r and r[-1]["kind"] == "data" and not r[-1]["data"].strip():
                r = r[:-1]
        if not r or not any(t["kind"] == "data" and HANGUL.search(t["data"]) for t in r):
            return
        if balance(r):
            for t in r:
                if t["kind"] == "data" and HANGUL.search(t["data"]):
                    raw = text[t["start"]:t["end"]]
                    lead = len(raw) - len(raw.lstrip())
                    trail = len(raw) - len(raw.rstrip())
                    units.append((t["start"] + lead, t["end"] - trail, key_of(raw.strip(), pre), "text"))
            return
        raw = text[r[0]["start"]:r[-1]["end"]]
        units.append((r[0]["start"], r[-1]["end"], key_of(raw, pre), "text"))

    def key_of(raw, pre_flag):
        return raw if pre_flag else norm(raw)

    pre = False
    for t in toks:
        if skip_until:
            if t["kind"] == "end" and t["tag"] == skip_until:
                skip_until = None
            elif t["kind"] == "data" and stack and stack[-1] == "ldjson":
                units.append((t["start"], t["end"], None, "jsonld"))
            if skip_until is None and stack and stack[-1] == "ldjson":
                stack.pop()
            continue
        k = t["kind"]
        if k == "start":
            tag = t["tag"]
            attr_units(t, units, inside_text=False)
            if tag in OPAQUE and not t.get("selfclose"):
                flush()
                skip_until = tag
                if tag == "script" and dict(t["attrs"]).get("type") == "application/ld+json":
                    stack.append("ldjson")
                continue
            if tag in BLOCK:
                flush()
                if tag == "pre":
                    pre = True
            else:
                run.append(t)
        elif k == "end":
            if t["tag"] in BLOCK:
                flush()
                if t["tag"] == "pre":
                    pre = False
            else:
                run.append(t)
        elif k == "data":
            if not pre and not t["data"].strip() and "\n" in t["data"]:
                flush()
            else:
                run.append(t)
        else:
            flush()
    flush()
    # 문장 단위 안에 든 태그의 속성은 번역자가 함께 옮기므로 따로 뽑지 않는다.
    texts = [(s, e) for s, e, _, kind in units if kind == "text"]
    out = []
    for u in units:
        if u[3] == "attr" and any(s <= u[0] < e for s, e in texts):
            continue
        out.append(u)
    return sorted(out, key=lambda u: u[0])


def balance(r):
    """짝이 없는 태그 토큰 id 집합."""
    stack = []
    bad = set()
    for t in r:
        if t["kind"] == "start" and not t.get("selfclose") and t["tag"] not in VOID:
            stack.append(t)
        elif t["kind"] == "end":
            if stack and stack[-1]["tag"] == t["tag"]:
                stack.pop()
            else:
                bad.add(id(t))
    bad.update(id(t) for t in stack)
    return bad


def attr_units(t, units, inside_text):
    attrs = dict(t["attrs"])
    raw = t["raw"]
    for name, value in t["attrs"]:
        if value is None or not HANGUL.search(value):
            continue
        ok = name in ATTRS or (
            name == "content" and t["tag"] == "meta" and (attrs.get("name") in META_KEYS or attrs.get("property") in META_KEYS)
        )
        if not ok:
            continue
        m = re.search(r'(\s%s\s*=\s*")([^"]*)"' % re.escape(name), raw)
        if not m:
            continue
        s = t["start"] + m.start(2)
        units.append((s, s + len(m.group(2)), html.unescape(m.group(2)), "attr"))


def jsonld_strings(obj, acc):
    if isinstance(obj, str):
        if HANGUL.search(obj):
            acc.append(obj)
    elif isinstance(obj, list):
        for v in obj:
            jsonld_strings(v, acc)
    elif isinstance(obj, dict):
        for v in obj.values():
            jsonld_strings(v, acc)


def jsonld_translate(obj, tr):
    if isinstance(obj, str):
        return tr.get(obj, obj) if HANGUL.search(obj) else obj
    if isinstance(obj, list):
        return [jsonld_translate(v, tr) for v in obj]
    if isinstance(obj, dict):
        return {k: jsonld_translate(v, tr) for k, v in obj.items()}
    return obj


def read(p):
    with open(p, encoding="utf-8") as f:
        return f.read()


def write(p, s):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)


def source_keys():
    keys = {}
    for page in PAGES:
        text = read(os.path.join(SRC, page))
        for s, e, key, kind in analyze(text):
            line = text.count("\n", 0, s) + 1
            if kind == "jsonld":
                acc = []
                jsonld_strings(json.loads(text[s:e]), acc)
                for a in acc:
                    keys.setdefault(a, []).append(f"{page}:{line} (JSON-LD)")
            else:
                keys.setdefault(key, []).append(f"{page}:{line}" + (" (속성)" if kind == "attr" else ""))
    return keys


def load(lang):
    p = os.path.join(I18N, f"{lang}.json")
    return json.loads(read(p)) if os.path.exists(p) else {}


TAG = re.compile(r"<\s*(/?)\s*([a-zA-Z0-9]+)([^>]*)>")


def tag_sig(s):
    names = sorted((m.group(1) + m.group(2).lower()) for m in TAG.finditer(s))
    hrefs = sorted(re.findall(r'href="([^"]*)"', s))
    return names, hrefs


def code_ok(src, dst):
    """코드 블록: 줄 수가 같고, 원문에서 한글이 없는 줄(명령)은 번역에서도 글자 그대로여야 한다."""
    a, b = src.split("\n"), dst.split("\n")
    return len(a) == len(b) and all(x == y for x, y in zip(a, b) if not HANGUL.search(x))


def check(only=None):
    keys = source_keys()
    ok = True
    for code, *_ in LANGS:
        if code == "ko" or (only and code != only):
            continue
        tr = load(code)
        missing = [k for k in keys if k not in tr]
        unknown = [k for k in tr if k not in keys]
        tags = [k for k in keys if k in tr and (tag_sig(k) != tag_sig(tr[k]) or ("\n" in k and not code_ok(k, tr[k])))]
        dash = [k for k in keys if k in tr and EM_DASH in tr[k]]
        hangul = [k for k in keys if k in tr and HANGUL.search(tr[k])]
        bad = missing or tags or dash or hangul
        ok = ok and not bad
        print(f"{code:8} {len(keys) - len(missing)}/{len(keys)}  태그 불일치 {len(tags)}  줄표 {len(dash)}  한글 남음 {len(hangul)}  모르는 키 {len(unknown)}")
        for k in tags[:3]:
            print("   태그:", k[:90])
    return ok


def rel_asset(value, page_dir, out_dir):
    """docs/ 에 있는 파일(그림·CSS·JS)을 가리키는 상대 경로를 새 위치 기준으로 고친다. 페이지 링크는 그대로 둔다."""
    if re.match(r"^(?:[a-z]+:|#|/|\?)", value):
        return value
    path, sep, frag = value.partition("#")
    target = os.path.normpath(os.path.join(page_dir, path))
    full = os.path.join(DOCS, target)
    if not path or path.endswith("/") or not os.path.isfile(full) or full.endswith(".html"):
        return value
    new = os.path.relpath(full, os.path.join(DOCS, out_dir) if out_dir else DOCS)
    if full.endswith((".css", ".js")):
        # 고친 CSS·JS가 브라우저 캐시에 막히지 않게 내용 해시를 붙인다.
        new += "?v=" + __import__("hashlib").sha1(open(full, "rb").read()).hexdigest()[:8]
    return new + (sep + frag if sep else "")


GLOBE = ('<svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><path fill="none" stroke="currentColor" '
         'stroke-width="1.6" d="M12 2.75a9.25 9.25 0 1 0 0 18.5 9.25 9.25 0 0 0 0-18.5Zm0 0c2.4 2.5 3.6 5.6 3.6 9.25S14.4 18.75 12 21.25'
         'M12 2.75C9.6 5.25 8.4 8.35 8.4 12s1.2 6.75 3.6 9.25M3.2 9h17.6M3.2 15h17.6"/></svg>')


def lang_menu(code, page, depth):
    cur = next(l for l in LANGS if l[0] == code)
    up = "../" * depth
    items = []
    for c, path, hl, _, name, _ in LANGS:
        href = up + path + (page.replace("index.html", "") or "")
        href = href or "./"
        current = ' aria-current="true"' if c == code else ""
        items.append(f'<li><a href="{href}" hreflang="{hl}" lang="{hl}"{current}>{name}</a></li>')
    return (f'<details class="lang-menu">\n        <summary aria-label="{cur[5]}: {cur[4]}">{GLOBE}<span>{cur[4]}</span></summary>\n'
            f'        <ul>\n          ' + "\n          ".join(items) + "\n        </ul>\n      </details>\n      ")


def redirect_script(page, depth):
    """영어(기본) 페이지에서만: 처음 온 사람의 브라우저 언어가 지원 언어면 그 언어 페이지로 보낸다."""
    m = {}
    for c, path, *_ in LANGS:
        if c in ("en",):
            continue
        m[c.lower()] = path
    up = "../" * depth
    sub = page.replace("index.html", "")
    js = ("(function(){try{if(localStorage.getItem('gh-lang'))return;var m=%s;var L=navigator.languages||[navigator.language];"
          "for(var i=0;i<L.length;i++){var l=(L[i]||'').toLowerCase();if(l.indexOf('en')===0)return;"
          "var k=/^zh-(hant|tw|hk|mo)/.test(l)?'zh-hant':l.indexOf('zh')===0?'zh-hans':l.split('-')[0];"
          "if(m[k]){location.replace('%s'+m[k]+'%s'+location.hash);return;}}}catch(e){}})();") % (json.dumps(m), up, sub)
    return f"<script>{js}</script>\n  "


def build_page(page, code, tr):
    text = read(os.path.join(SRC, page))
    lang = next(l for l in LANGS if l[0] == code)
    _, lpath, hl, locale, _, _ = lang
    out_rel = lpath + page
    out_dir = os.path.dirname(out_rel)
    page_dir = os.path.dirname(page)
    depth = out_rel.count("/")
    # 1) 번역
    if code != "ko":
        for s, e, key, kind in reversed(analyze(text)):
            if kind == "jsonld":
                obj = jsonld_translate(json.loads(text[s:e]), tr)
                if isinstance(obj, dict) and "inLanguage" in obj:
                    obj["inLanguage"] = hl
                rep = json.dumps(obj, ensure_ascii=False)
            elif kind == "attr":
                rep = html.escape(tr[key], quote=True)
            else:
                rep = tr[key]
            text = text[:s] + rep + text[e:]
    elif '"inLanguage"' in text:
        pass
    # 2) 언어 정보
    text = re.sub(r'<html lang="[^"]*"', f'<html lang="{hl}"' + (' dir="rtl"' if code in RTL else ""), text, count=1)
    text = re.sub(r'(<meta property="og:locale" content=")[^"]*"', rf'\g<1>{locale}"', text)
    url = BASE + lpath + page.replace("index.html", "")
    text = re.sub(r'(<link rel="canonical" href=")[^"]*"', rf'\g<1>{url}"', text)
    text = re.sub(r'(<meta property="og:url" content=")[^"]*"', rf'\g<1>{url}"', text)
    text = re.sub(r'("@type": "(?:SoftwareApplication|Blog)", "name": [^,]+,.*?"url": ")[^"]*"', rf'\g<1>{url}"', text, count=1)
    alts = "".join(f'  <link rel="alternate" hreflang="{l[2]}" href="{BASE + l[1] + page.replace("index.html", "")}">\n' for l in LANGS)
    alts += f'  <link rel="alternate" hreflang="x-default" href="{BASE + page.replace("index.html", "")}">\n'
    text = text.replace("</head>", alts + "</head>", 1)
    if code == "en":
        text = text.replace("<meta charset=\"utf-8\">", "<meta charset=\"utf-8\">\n  " + redirect_script(page, depth).rstrip(), 1)
    # 3) 언어 고르기
    text = text.replace('<div class="nav-cta">\n      ', '<div class="nav-cta">\n      ' + lang_menu(code, page, depth), 1)
    # 4) 그림·CSS·JS 경로
    text = re.sub(r'((?:href|src|srcset)=")([^"]*)"', lambda m: m.group(1) + rel_asset(m.group(2), page_dir, out_dir) + '"', text)
    write(os.path.join(DOCS, out_rel), text)
    return out_rel


def build():
    if not check():
        print("✗ 번역이 다 갖춰지지 않아 만들지 않습니다")
        return False
    outs = []
    for code, *_ in LANGS:
        tr = load(code) if code != "ko" else {}
        for page in PAGES:
            outs.append(build_page(page, code, tr))
    today = __import__("datetime").date.today().isoformat()
    lines = ['<?xml version="1.0" encoding="UTF-8"?>',
             '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">']
    for page in PAGES:
        sub = page.replace("index.html", "")
        for code, path, hl, *_ in LANGS:
            lines.append(f"  <url><loc>{BASE + path + sub}</loc><lastmod>{today}</lastmod><priority>{'1.0' if not sub else '0.8'}</priority>")
            for c2, p2, h2, *_ in LANGS:
                lines.append(f'    <xhtml:link rel="alternate" hreflang="{h2}" href="{BASE + p2 + sub}"/>')
            lines.append(f'    <xhtml:link rel="alternate" hreflang="x-default" href="{BASE + sub}"/>')
            lines.append("  </url>")
    lines.append("</urlset>")
    write(os.path.join(DOCS, "sitemap.xml"), "\n".join(lines) + "\n")
    print(f"✓ 페이지 {len(outs)}개, sitemap.xml")
    return True


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "check"
    if cmd == "extract":
        keys = source_keys()
        os.makedirs(I18N, exist_ok=True)
        write(os.path.join(I18N, "source.json"), json.dumps({k: {"where": v} for k, v in keys.items()}, ensure_ascii=False, indent=1) + "\n")
        print(f"키 {len(keys)}개, 글자 {sum(len(k) for k in keys)}")
    elif cmd == "missing":
        keys = source_keys()
        tr = load(sys.argv[2])
        print(json.dumps({k: {"where": v} for k, v in keys.items() if k not in tr}, ensure_ascii=False, indent=1))
    elif cmd == "check":
        sys.exit(0 if check(sys.argv[2] if len(sys.argv) > 2 else None) else 1)
    elif cmd == "build":
        sys.exit(0 if build() else 1)
    else:
        print(__doc__)
        sys.exit(2)


if __name__ == "__main__":
    main()
