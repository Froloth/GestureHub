"""Names in hand-written text: actions, parameters, values, flags, calls, paths and links.

Nothing here copies a name of the catalog. The words come from `agent-test-server vocabulary`, and its `parse` reads every
call and every command.
"""
import json
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SKILL = ROOT / "skills/gesturehub"
QUESTIONS = ROOT / "docs/unified/agent-test/questions.json"

# Ordinary words with a hyphen. A name of a feature does not belong here.
ENGLISH = {
    "hand-written", "half-done", "sign-in", "sign-ins", "left-hand", "right-hand",
    "full-screen", "process-local", "command-line", "real-device", "physical-devices",
}
# Programs that are not of GestureHub, and what belongs to Apple. Their words are not in the catalog.
FOREIGN = re.compile(r"(xcrun|python3|simctl|NSPOSIXErrorDomain|FBSOpenApplicationServiceErrorDomain|XPC_EXIT_REASON\w*)\b")
LITERAL_SOURCES = ["Sources", "MacPilot/mac-computer-use/skills/mac-computer-use/scripts/mac-cu-src"]


class Vocabulary:
    def __init__(self, data):
        self.entries = {entry["name"]: entry for entry in data["entries"]}
        served = [entry for entry in data["entries"] if entry["served"] and entry["kind"] in ("action", "document")]
        self.actions = {entry["name"] for entry in served if entry["kind"] == "action"} | {"help"}
        self.tools = {entry["tool"] for entry in data["entries"] if entry["served"]} | {"help"}
        fields = [field for entry in data["entries"] for field in entry["fields"]]
        new = [field for entry in served for field in entry["fields"] if field["served"]]
        self.values = {}
        for field in new:
            self.values.setdefault(field["name"], set()).update(field["values"])
        self.options = {option for field in fields for option in field["options"]} | {"--help", "-h"}
        self.options |= {option for options in data["common"].values() for option in options}
        # An option that is itself an entry, such as `mac-cu --mode`.
        self.commands = data["commands"]
        words = [use["words"] for use in self.commands]
        self.options |= {word for path in words for word in path if word.startswith("--")}
        self.programs = {use["program"] for use in self.commands} | {"mac-cu"}
        self.names = set(self.values) | {value for values in self.values.values() for value in values}
        self.names |= {entry["action"] for entry in served} | self.tools | self.programs
        self.names |= {word for path in words for word in path} | set(data["settings"])
        self.old = {old: field["name"] for field in fields for old in field["old"] + field["oldValues"]}
        self.old |= {old: entry["name"] for entry in data["entries"] for old in entry["old"]}
        self.text = data["text"]
        self.tokens = set(re.findall(r"[A-Za-z0-9_.-]*[A-Za-z0-9_]", data["text"]))
        self.tokens |= {part for token in self.tokens for part in token.split(".")}

    def word(self, word):
        """What is wrong with one name, or None."""
        if word in self.names or word in self.options:
            return None
        if word.startswith("-"):
            return f"{word} is no option of a command"
        if word in self.old:
            return f"{word} is an old name of {self.old[word]}"
        if word in self.tokens:
            return None
        return f"{word} is not in the catalog"


class Parser:
    """Collects the calls of all pages, and asks once."""

    def __init__(self, server):
        self.server, self.calls = server, []

    def add(self, place, call):
        self.calls.append((place, call))

    def errors(self):
        lines = "".join(json.dumps(call) + "\n" for _, call in self.calls)
        run = subprocess.run([self.server, "parse"], input=lines, capture_output=True, text=True, check=True)
        answers = [json.loads(line) for line in run.stdout.splitlines()]
        assert len(answers) == len(self.calls), "The server did not answer each call"
        return [f"{place}: {json.dumps(call, ensure_ascii=False)}: {answer['error']}"
                for (place, call), answer in zip(self.calls, answers) if not answer["ok"]]


def in_sources(text, cache={}):
    """A message of the program that is quoted. `.*` stands for what changes."""
    if "all" not in cache:
        files = [path for folder in LITERAL_SOURCES for path in sorted((ROOT / folder).rglob("*.swift"))]
        cache["all"] = "\n".join(path.read_text(errors="replace") for path in files)
    return all(part.strip() in cache["all"] for part in text.split(".*"))


def check_code(span, place, words, parser, folder):
    """What is wrong with a text in backticks."""
    span = re.sub(r"\s*\n\s*", " ", span).strip()
    call = re.fullmatch(r"(\w+) (\{.*\})", span)
    if call:
        try:
            arguments = json.loads(call.group(2))
        except ValueError as error:
            return [f"{place}: {span}: {error}"]
        parser.add(place, {"tool": call.group(1), "arguments": arguments})
        return []
    first = span.split(" ")[0]
    if first in words.programs and " " in span and not span.startswith("help"):
        parts = shlex.split(span)
        if parts[-1] == "--help":
            path = parts[1:-1]
            found = any(use["program"] == first and use["words"][:len(path)] == path for use in words.commands)
            return [] if found else [f"{place}: {span}: no such command"]
        if len(parts) >= 3 and all(not p.startswith("-") for p in parts[1:]):
            if any(use["program"] == first and use["words"] == parts[1:] for use in words.commands):
                return []
        parser.add(place, {"command": parts})
        return []
    if FOREIGN.match(span) or span.startswith(("~", "/", "http", "<")):
        return []
    fragment = re.fullmatch(r'"?(\w+)"?:\s*(.+)', span)
    if fragment:
        key, value = fragment.group(1), json.loads(fragment.group(2))
        wrong = [words.word(key)] if key not in words.values else []
        if isinstance(value, str) and words.values.get(key) and value not in words.values[key]:
            wrong.append(f"{value} is no value of {key}")
        return [f"{place}: {span}: {text}" for text in wrong if text]
    if re.fullmatch(r"[A-Za-z_]+ [a-z_]+", span) and first in words.tools:
        if span in words.actions:
            return []
        return [f"{place}: {span}: no action of the tool list"]
    if re.fullmatch(r"-{0,2}[A-Za-z0-9_.-]+", span):
        if re.search(r"\.(txt|json|md|py|sh)$", span):
            return [] if span in words.text or in_sources(span) else [f"{place}: {span}: no file of the program"]
        if not span.startswith("-") and span not in words.old and in_sources(f'"{span}"'):
            return []
        wrong = [text for part in span.split(".") if (text := words.word(part))] if words.word(span) else []
        return [f"{place}: {text}" for text in wrong]
    if re.fullmatch(r"[\w.-]+(/[\w.-]+)+", span):
        return [] if (ROOT / span).exists() or (folder / span).exists() else [f"{place}: {span}: no such path"]
    if span in words.text or in_sources(span):
        return []
    return [f"{place}: {span}: neither in the catalog nor a message of the program"]


def check_page(path, words, parser):
    text, name, found = path.read_text(), path.name, []
    front = re.match(r"---\n.*?\n---\n", text, re.S)
    body = text[front.end():] if front else text
    line_of = lambda index: (front.group().count("\n") if front else 0) + body.count("\n", 0, index) + 1
    plain = list(body)

    def blank(match):
        for index in range(*match.span()):
            if plain[index] != "\n":
                plain[index] = " "

    for match in re.finditer(r"```\w*\n(.*?)```|`([^`]+)`", body, re.S):
        found += check_code(match.group(1) or match.group(2), f"{name}:{line_of(match.start())}", words, parser, path.parent)
        blank(match)
    for match in re.finditer(r"\[([^\]]*)\]\(([^)\s]+)\)", body):
        target, _, anchor = match.group(2).partition("#")
        if match.group(1) == Path(target).stem:
            blank(match)
        if target.startswith("http"):
            continue
        file = (path.parent / target) if target else path
        if not file.exists():
            found.append(f"{name}:{line_of(match.start())}: {target}: the link leads nowhere")
        elif anchor and anchor not in {re.sub(r"[^\w -]", "", head).strip().lower().replace(" ", "-")
                                       for head in re.findall(r"^#+ (.+)$", file.read_text(), re.M)}:
            found.append(f"{name}:{line_of(match.start())}: {anchor}: no such heading")
    for match in re.finditer(r"(?<![\w-])(--?[a-z][\w-]*|[A-Za-z0-9]+(?:[_-][A-Za-z0-9]+)+)", "".join(plain)):
        word = match.group(1)
        if word in ENGLISH or word.startswith("-") and not word.startswith("--"):
            continue
        if (wrong := words.word(word)) and words.word(word.lower()):
            found.append(f"{name}:{line_of(match.start())}: in a sentence: {wrong}")
    return found


def lost_links(folder):
    """The links of the generated pages that lead nowhere."""
    pages = sorted((folder / "catalog").rglob("*.md"))
    return [f"{page.relative_to(folder)}: {target}: the link leads nowhere" for page in pages
            for target in re.findall(r"\]\(([^)\s]+\.md)\)", page.read_text()) if not (page.parent / target).exists()]


def check(folder, server, words):
    parser, found = Parser(server), lost_links(folder)
    pages = [folder / "SKILL.md"] + sorted((folder / "references").glob("*.md"))
    for page in pages:
        found += check_page(page, words, parser)
    calls = len(parser.calls)
    return found + parser.errors(), len(pages), calls


def check_questions(server, words):
    parser, found, ready = Parser(server), [], 0
    for item in json.loads(QUESTIONS.read_text())["questions"]:
        if item["status"] == "open":
            continue
        ready += 1
        for call in item["calls"]:
            parser.add(item["id"], call)
        for name in item["entries"]:
            entry = words.entries.get(name)
            if not entry:
                found.append(f"{item['id']}: {name} is no entry")
            elif item["possible"] == (entry["kind"] == "unsupported"):
                found.append(f"{item['id']}: possible is {item['possible']}, but {name} is {entry['kind']}")
        for match in re.finditer(r"\w+(?:_\w+)+", item["truth"]):
            if words.word(match.group()):
                found.append(f"{item['id']}: {words.word(match.group())}")
    return found + parser.errors(), ready, len(parser.calls)


# Each text is wrong in one way, and the check must find the word.
PLANTED = {
    "`gesturectl tap 0.5 0.9 --strength 3`": "--strength",
    "Give --strength for a hard press.": "--strength",
    "The action wait_until_gone waits for it.": "wait_until_gone",
    "Use the force-press action.": "force-press",
    "`app {\"action\":\"ui_appearance\",\"token\":\"T\",\"mode\":\"dark\"}`": "mode",
    "`inspect wait_gone`": "wait_gone",
    "`input double_click`": "double_click",
    "`reset_all`": "reset_all",
    "`\"fail\":\"slow\"`": "slow",
    "`scripts/no-such-script.sh`": "no-such-script",
    "[page](references/nothing.md)": "nothing.md",
}


def main(server):
    data = json.loads(subprocess.run([server, "vocabulary"], capture_output=True, text=True, check=True).stdout)
    if data["problems"]:
        raise SystemExit("\n".join(["FAIL the joined catalog has problems"] + data["problems"]))
    words = Vocabulary(data)
    found, pages, calls = check(SKILL, server, words)
    wrong, ready, truths = check_questions(server, words)
    if found + wrong:
        raise SystemExit("\n".join(["FAIL names"] + found + wrong))
    with tempfile.TemporaryDirectory() as folder:
        copy = Path(folder) / "gesturehub"
        shutil.copytree(SKILL, copy)
        page = copy / "SKILL.md"
        page.write_text(page.read_text() + "\n" + "\n\n".join(PLANTED) + "\n")
        victim = next(iter(sorted((copy / "catalog/browser").glob("*.md"))))
        victim.unlink()
        seen = "\n".join(check(copy, server, words)[0])
        missed = [text for text, word in (PLANTED | {"a page that is gone": f"browser/{victim.name}"}).items()
                  if word not in seen]
        if missed or len(seen.splitlines()) <= len(PLANTED):
            raise SystemExit("\n".join(["FAIL the check does not find a planted fault"] + missed + [seen]))
    print(f"PASS {pages} pages with {calls} calls and {ready} questions with {truths} calls have only names of the catalog; "
          f"{len(PLANTED) + 1} planted faults are found")


if __name__ == "__main__":
    main(sys.argv[1])
