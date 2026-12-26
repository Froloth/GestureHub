"""Every command of the shell is in a page of the skill.

The commands come from the built programs, not from the catalog that wrote the pages.
"""
import re
import subprocess
import sys
from pathlib import Path

SKILL = Path(__file__).resolve().parents[2] / "skills/gesturehub"


def listed(program):
    """The commands of the overview: the words before the arguments, and the text after them."""
    text = subprocess.run([program, "--help"], capture_output=True, text=True, check=True).stdout
    # The overview starts after the line about `--help --all`. Notes follow the last command.
    lines = text[text.index("--help --all"):].splitlines()[1:]
    found = {}
    for line in lines:
        match = re.fullmatch(r"(-{0,2}[a-z][\w-]*(?: -{0,2}[a-z][\w-]*)*)((?: [\[<].*?[\]>](?:\.\.\.)?)*)  (\S.*)", line)
        if match:
            found[match.group(1)] = line
    return found


def missing(program, commands, pages):
    """A command counts when a page has its line, or names it as a call of the program."""
    return [words for words, line in commands.items()
            if line not in pages and not re.search(rf"\b{program} {re.escape(words)}(?![\w-])", pages)]


def main(folder):
    pages = "\n".join(path.read_text() for path in sorted(SKILL.rglob("*.md")))
    counts, found = [], []
    for program, least, planted in (("gesturectl", 150, "pointer"), ("browserctl", 100, "dialog accept")):
        commands = listed(Path(folder) / program)
        if len(commands) < least:
            raise SystemExit(f"FAIL only {len(commands)} commands of {program} were read")
        found += [f"{program} {words}: no page names it" for words in missing(program, commands, pages)]
        without = pages.replace(commands[planted], "").replace(f"{program} {planted}", "")
        if missing(program, commands, without) != [planted]:
            raise SystemExit(f"FAIL the check does not see that {program} {planted} is gone")
        counts.append(f"{len(commands)} of {program}")
    if found:
        raise SystemExit("\n".join(["FAIL commands without a page"] + found))
    print(f"PASS the pages name every command: {', '.join(counts)}. A command that is taken out is found")


if __name__ == "__main__":
    main(sys.argv[1])
