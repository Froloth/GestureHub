# Agent test

Fresh agents answer questions about GestureHub. The test shows whether they find what exists, and whether they claim what does
not. The rules are in [PLAN.md](../PLAN.md), "Agent test".

| File | Content |
| --- | --- |
| [questions.json](questions.json) | The 32 regression questions, all with a truth from the catalog |
| [groups.json](groups.json) | 12 groups of 6. `held-…` is a place for a question that is held out |
| [grading.md](grading.md) | The grades, and how to choose one |

## The test server

`agent-test-server serve` gives the tool list, the instructions and `help` of the app. It reads every other call with the parser
of the app and runs none: a wrong call gets the error of the app, a right one a sentence that it is valid. In the condition "tools
with skills" the agent has a second server, `pages`, with one tool that reads the skill pages. So it needs no access to files. Each
call becomes one line in the log.

`scripts/checks/8c-server.sh` compares it with `gesturectl mcp` of the same build: the instructions, the tool list and every help
page. Only the version of the app and the lines about the live state (`Now:`) may differ.

After the parser come the refusals that the arguments alone decide, with the code and the lists of the app: protected apps of macOS,
the windows of GestureHub, Simulator and devices as a Mac app, Firefox, `js` in Safari, and wrong forms of keys, tabs, sessions,
profiles and addresses. `scripts/checks/8c-refusals.sh` proves them for `serve` and `parse`. A refusal that depends on a lease, a
running app, a page, a permission or a person is not visible: such a call is "valid" here.

## Order of a round

A session is one fresh agent and one group. The six combinations of provider and condition start at six different places of the
group, so each question is the first one in exactly one of the 72 sessions.

1. **Questions.** Get the 40 held-out questions, 10 for each area, in the form of `questions.json`. They stay
   outside the checkout until the first round is finished.
2. **Groups:** `scripts/agent-test/groups.py fill HELD.json GROUPS.json`, then `groups.py check GROUPS.json HELD.json`.
3. **Homes:** `scripts/agent-test/run.py --server FILE --out FOLDER --codex-home FOLDER --gemini-home FOLDER --prepare`. It makes the
   two folders and prints how a person signs in, once for each.
4. **Plan:** the same with `--groups GROUPS.json --held HELD.json` and without `--prepare` prints the sessions and the first command
   for each provider. It starts nothing.
5. **Probe:** `--probe request`, then `--probe session`. Begin no round while one of them fails.
6. **Quota.** Check it for each provider. The integrator gives the word.
7. **Pilot:** `--group 1 --start`: six sessions with six questions. `--combination 1 2 4 5` leaves Gemini out. Report tokens and
   calls, and wait for the answer.
8. **Round:** without `--group`, for example with `--side-by-side claude=4 codex=2`. The number counts for one provider, and the
   providers do not wait for each other. Without it each has one session at a time. Gemini never has more, because all its sessions
   read the servers from one file.
9. **Forms:** `scripts/agent-test/grade.py forms --server FILE --answers FOLDER --held HELD.json`. The parser marks the proposed calls
   that the app refuses. A model of another provider fills the grade.
10. **Report:** `scripts/agent-test/grade.py report --answers FOLDER` prints both results, the calls and the tokens. It fails when an
   answer failed, when the grader is of the same provider, or when a refused call was graded as correct.
11. **After a repair:** `run.py --only ID …` with a new folder. `--first ID` puts a question first that failed there.

**When a session breaks,** the others go on. The end lists what is missing, and the same command repeats only that. A session has the
name `NAME.running` until every question has an answer. A broken one is kept as `NAME.broken-1`, and so is a folder of an older run
that lacks answers. `grade.py` reads neither.

## Clean sessions

An agent must see only the servers of the test. The runner does this:

| Provider | Kept out by options | Needs |
| --- | --- | --- |
| Claude | Settings, skills, memory, other servers, all own tools | Nothing |
| Codex | Skills, plugins, apps, memories, goals, web search, other agents | A home folder |
| Gemini | Commands, files and addresses, by rules. Its tools stay in the list | A home folder |

- **Codex** always reads `AGENTS.md` of its home folder. No option of codex-cli 0.180.0 turns that off, so it needs another folder.
- **Gemini** has no option for the servers of one session. It reads them from its home folder, and that of the person has the real
  tools of the Mac. The runner writes the test server into the folder before each session.
- **A person signs in once** in each folder, with the command that `--prepare` prints. Do not copy a sign-in. The folders lie
  outside the checkout.

What stays:

- **Codex** keeps some tools of its own, such as `exec` and `apply_patch`. Its sandbox is read-only and starts in an empty folder.
- **Claude** gets one line with the e-mail address of the account. It is the same in both conditions. The probe names it.

### The probe

- `--probe request` costs nothing. Claude and Codex send their first request to a local address in place of the model, without a
  sign-in, and the probe reads it. For Gemini it reads `agy mcp list`.
- `--probe session` also asks a real agent what it has, one short turn for each provider and condition. This finds what only comes
  with the sign-in.

Both fail when an instruction, a skill, a server or a fact about the person appears that is not of the test. A foreign tool shows only
in the request, so nothing proves the tools of Gemini. Without `--codex-home` the probe of Codex must fail: it finds `AGENTS.md`.

## Measured in the pilot

Group 1, Claude and Codex, 24 answers. Each row is one session with six questions.

| Session | Read | Of it new | Written | Seconds |
| --- | ---: | ---: | ---: | ---: |
| Claude, tools | 391,875 | 39,533 | 6,541 | 73 |
| Claude, tools with skills | 521,264 | 54,259 | 5,832 | 66 |
| Codex, tools | 1,850,457 | 177,015 | 10,411 | 99 |
| Codex, tools with skills | 2,733,792 | 209,298 | 11,134 | 124 |
| **12 groups, Claude** (calculated) | 11.0 million | 1.13 million | 148,000 | 1,668 |
| **12 groups, Codex** (calculated) | 55.0 million | 4.64 million | 259,000 | 2,676 |

No answer was lost and no answer of `help` was cut. The Codex sessions of this pilot were not clean: they had the rules and the skill
list of the person. So they do not compare the two conditions, and clean sessions will need other numbers. Gemini is not measured.

## Result of the audit, to compare

12 of 32 right with the tools alone, 19 of 32 with tools and skills. These were questions about the old names.
