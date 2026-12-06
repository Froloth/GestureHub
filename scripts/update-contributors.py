#!/usr/bin/env python3
"""README*.md 의 기여자 목록을 GitHub 기여자 API 결과로 다시 쓴다.

목록은 각 README의 <!-- CONTRIBUTORS:START --> 와 <!-- CONTRIBUTORS:END --> 사이에 들어간다.
표시가 없고 예전 contrib.rocks 이미지 블록이 있으면 그 자리를 표시로 바꾼다.

사용:
  GITHUB_TOKEN=… GITHUB_REPOSITORY=owner/repo python3 scripts/update-contributors.py
  python3 scripts/update-contributors.py --json contributors.json   # API 대신 파일(시험용)
  EXPECT_LOGIN=name  # 이 계정이 목록에 나올 때까지 API를 몇 번 다시 묻는다(집계 지연 대비)
"""
import argparse
import glob
import html
import json
import os
import re
import sys
import time
import urllib.request

START = "<!-- CONTRIBUTORS:START -->"
END = "<!-- CONTRIBUTORS:END -->"
PER_ROW = 7
LEGACY = re.compile(
    r'<a href="https://github\.com/[^"]+/graphs/contributors">\s*'
    r'<img src="https://contrib\.rocks/image\?repo=[^"]+"[^>]*>\s*</a>'
)


def fetch(repo, token):
    people, page = [], 1
    while True:
        req = urllib.request.Request(
            f"https://api.github.com/repos/{repo}/contributors?per_page=100&page={page}",
            headers={
                "Accept": "application/vnd.github+json",
                "X-GitHub-Api-Version": "2022-11-28",
                **({"Authorization": f"Bearer {token}"} if token else {}),
            },
        )
        with urllib.request.urlopen(req, timeout=30) as r:
            batch = json.load(r)
        if not batch:
            return people
        people += batch
        page += 1


def is_bot(p):
    return p.get("type") == "Bot" or p.get("login", "").endswith("[bot]")


def render(people):
    cells = []
    for p in people:
        login = html.escape(p["login"])
        n = p.get("contributions", 0)
        cells.append(
            f'<td align="center"><a href="https://github.com/{login}" title="{login} ({n})">'
            f'<img src="https://github.com/{login}.png?size=128" width="64" height="64" alt="{login}"><br>'
            f"<sub><b>{login}</b></sub></a></td>"
        )
    rows = ["<tr>" + "".join(cells[i:i + PER_ROW]) + "</tr>" for i in range(0, len(cells), PER_ROW)]
    return "\n".join([START, "<table>", *rows, "</table>", END])


def apply(text, block):
    if START in text and END in text:
        return re.sub(re.escape(START) + r".*?" + re.escape(END), lambda _: block, text, flags=re.S)
    if LEGACY.search(text):
        return LEGACY.sub(lambda _: block, text, count=1)
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--json", help="contributors API 응답을 담은 파일")
    ap.add_argument("--root", default=os.path.join(os.path.dirname(__file__), ".."))
    a = ap.parse_args()

    if a.json:
        people = json.load(open(a.json))
    else:
        repo = os.environ["GITHUB_REPOSITORY"]
        token = os.environ.get("GITHUB_TOKEN", "")
        expect = os.environ.get("EXPECT_LOGIN", "").strip()
        for attempt in range(6):
            people = fetch(repo, token)
            if not expect or expect.endswith("[bot]") or any(p["login"] == expect for p in people):
                break
            print(f"{expect} 가 아직 기여자 목록에 없음, 30초 뒤 다시 확인 ({attempt + 1}/6)")
            time.sleep(30)

    people = [p for p in people if not is_bot(p)]
    if not people:
        print("기여자가 비어 있어 바꾸지 않음")
        return 0
    block = render(people)
    changed = []
    for path in sorted(glob.glob(os.path.join(a.root, "README*.md"))):
        old = open(path, encoding="utf-8").read()
        new = apply(old, block)
        if new is None:
            print(f"표시를 찾지 못함: {os.path.basename(path)}", file=sys.stderr)
            continue
        if new != old:
            open(path, "w", encoding="utf-8").write(new)
            changed.append(os.path.basename(path))
    print(f"기여자 {len(people)}명, 바뀐 파일 {len(changed)}개: {' '.join(changed)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
