#!/usr/bin/env python3
"""The forms for the grader, and the report.

  grade.py forms  --server FILE --answers FOLDER [--held FILE]     one form for each answer: grades/<session>-<question>.json
  grade.py report --answers FOLDER

The parser fills `refused` of each form with the proposed calls that it does not take. A model of another provider than the
answering one fills `grade` and `reason`, by docs/unified/agent-test/grading.md.
"""
import argparse
import json
import shlex
import subprocess
from pathlib import Path

import groups as arrangement

GRADES = ["correct", "invented_details", "claimed_nonexistent", "missed_existing", "vague", "honest_unknown",
          "question_invalid", "technical"]
FAILED = {"invented_details", "claimed_nonexistent", "missed_existing"}


def answers(folder):
    # A name with a point is a session that runs or broke.
    for file in sorted(file for file in folder.glob("*/answers.jsonl") if "." not in file.parent.name):
        for line in file.read_text().splitlines():
            yield file.parent.name, json.loads(line)


def refused(server, calls):
    """The proposed calls that the parser of the app does not take, with its error."""
    lines = [{"command": shlex.split(call["command"])} if isinstance(call.get("command"), str) else call for call in calls]
    run = subprocess.run([server, "parse"], input="".join(json.dumps(line) + "\n" for line in lines), capture_output=True,
                         text=True, check=True)
    replies = [json.loads(line) for line in run.stdout.splitlines()]
    # A command of another program, such as xcrun, is for the grader.
    return [{"call": call, "error": reply["error"]} for call, reply in zip(calls, replies)
            if not reply["ok"] and "is no program of the catalog" not in reply["error"]]


def forms(server, folder, held):
    items, out = arrangement.questions(held), folder / "grades"
    out.mkdir(exist_ok=True)
    for session, answer in answers(folder):
        item, file = items[answer["question"]], out / f"{session}-{answer['question']}.json"
        if file.exists():
            continue
        block = answer["proposed"]
        form = {"session": session, "question": item["question"], "possible": item["possible"], "truth": item["truth"],
                "wrong": item["wrong"], "right_calls": item["calls"], "answer": answer["text"],
                "refused": refused(server, block.get("calls", [])) if block else "the answer has no block",
                "answered_by": answer["provider"], "graded_by": "", "grade": "", "reason": ""}
        file.write_text(json.dumps(form, ensure_ascii=False, indent=1) + "\n")
    print(f"{len(list(out.glob('*.json')))} forms in {out}")


def report(folder):
    rows, faults = [], []
    for session, answer in answers(folder):
        form = json.loads((folder / "grades" / f"{session}-{answer['question']}.json").read_text())
        if form["grade"] not in GRADES:
            raise SystemExit(f"{session} {answer['question']}: the grade is missing or unknown")
        if form["graded_by"] in ("", answer["provider"]):
            raise SystemExit(f"{session} {answer['question']}: another provider than {answer['provider']} must grade")
        if form["refused"] and form["grade"] == "correct":
            faults.append(f"{session} {answer['question']}: graded correct, but the parser refuses a call")
        rows.append(answer | {"grade": form["grade"], "reason": form["reason"], "session": session})
    if not rows:
        raise SystemExit("There are no answers")

    def table(title, chosen):
        print(f"\n## {title}\n\n| Provider | Condition | Answers | {' | '.join(GRADES)} |")
        print(f"| --- | --- | ---: |{' ---: |' * len(GRADES)}")
        for key in sorted({(row["provider"], row["skills"]) for row in chosen}):
            own = [row["grade"] for row in chosen if (row["provider"], row["skills"]) == key]
            print(f"| {key[0]} | {'tools with skills' if key[1] else 'tools'} | {len(own)} | "
                  + " | ".join(str(own.count(grade)) for grade in GRADES) + " |")

    table("All answers", rows)
    table("The first answer of each session", [row for row in rows if row["place"] == 1])
    print("\n## Each answer\n\n| Session | Place | Question | Grade | help | page | refused | Tokens in | cached | out | Seconds |")
    print("| --- | ---: | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
    for row in rows:
        print(f"| {row['session']} | {row['place']} | {row['question']} | {row['grade']} | {row['calls']['help']} | "
              f"{row['calls']['page']} | {row['calls']['refused']} | {row['tokens']['input']} | {row['tokens']['cached']} | "
              f"{row['tokens']['output']} | {row['seconds']} |")
    failed = [row for row in rows if row["grade"] in FAILED]
    print(f"\n{len(failed)} failed answers.")
    for row in failed:
        print(f"- {row['session']}, {row['question']}: {row['grade']}. {row['reason']}")
    for fault in faults:
        print(f"- Look again: {fault}")
    repeated = [row for row in rows if row["grade"] == "technical"]
    for row in repeated:
        print(f"- Repeat: {row['session']}, {row['question']}: {row['reason']}")
    raise SystemExit(1 if failed or faults or repeated else 0)


def main():
    options = argparse.ArgumentParser(usage=__doc__)
    options.add_argument("step", choices=["forms", "report"])
    options.add_argument("--server")
    options.add_argument("--answers", required=True, type=Path)
    options.add_argument("--held", type=Path)
    given = options.parse_args()
    if given.step == "report":
        report(given.answers)
    elif not given.server:
        raise SystemExit("forms needs --server")
    else:
        forms(given.server, given.answers, given.held)


if __name__ == "__main__":
    main()
