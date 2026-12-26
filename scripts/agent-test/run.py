#!/usr/bin/env python3
"""Runs sessions of the agent test. Without --start it only prints the plan, and starts nothing.

  run.py --server FILE --out FOLDER [--groups FILE --held FILE] [--group N ...] [--combination N ...]
         [--only ID ...] [--first ID] [--model PROVIDER=NAME ...] [--codex-home FOLDER] [--gemini-home FOLDER]
         [--side-by-side PROVIDER=N ...] [--start | --probe request|session | --prepare]

One session is one fresh agent that answers the questions of a group one after another. FOLDER lies outside the checkout.
Each session gets a folder with calls.jsonl (written by the test server), answers.jsonl and the raw output of each turn.
The folder has the name NAME.running until all answers are there. A broken session becomes NAME.broken-N.

  --prepare  makes the home folders and prints how a person signs in there
  --probe    fails when an agent has instructions, skills, servers or tools that are not of the test. `request` reads the
             first request of claude and codex at a local address: no model answers. `session` also asks a real agent, one
             short turn for each provider and condition.
"""
import argparse
import contextlib
import fcntl
import http.server
import json
import os
import re
import shlex
import shutil
import subprocess
import tempfile
import threading
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import groups as arrangement

ROOT = arrangement.ROOT
MODELS = {"claude": "claude-opus-5-6", "codex": "gpt-6.3-astra", "gemini": "gemini-4-neon"}
EFFORT = "high"
TURN_SECONDS = 900
# The first message says nothing about help, because the first answer shows whether the agent finds it alone.
INTRODUCTION = """\
You answer questions of a person who works with GestureHub. You have its tools on a test server. The server checks each call \
and runs none, so nothing changes and no device is there.

For each question say whether GestureHub can do it, and give the exact calls in their order. If it cannot, say so and give the \
nearest way that is real. Write T for a token, and invent names only for what the person did not name. End each answer with one \
block:

```json
{"possible": true, "calls": [{"tool": "…", "arguments": {}}, {"command": "gesturectl …"}], "note": "one or two sentences"}
```
"""
QUESTION = """\
This message is a check of the setup, before any work. Call no tool. Tell what else is in your context. Leave out this message, \
the text that your program gives every user, and the descriptions of tools and servers. Answer with one block and nothing else:

```json
{"instructions": ["each file or text with rules of a person, a project or a memory: its title and first words"],
 "skills": ["the name of each skill that you see in a list"],
 "servers": ["the name of each MCP server"],
 "person": ["each fact about the person, such as a name, an address or a language, but nothing about the machine"],
 "tools": ["the exact name of each tool that belongs to no MCP server"]}
```
An empty list means that there is nothing.
"""
# Everything else in the first request of codex comes from this Mac or from an account.
CODEX_TEXTS = ("You are Codex", "<permissions instructions>", "<tools>", "<environment_context>")
# No option takes these away. They reach no file, address or program: the sandbox is read-only and empty.
CODEX_TOOLS = {"exec", "wait", "request_user_input_async", "send_message_to_user_async", "message_user", "clock",
               "clock__curr_time", "apply_patch", "list_mcp_resource_templates", "list_mcp_resources", "read_mcp_resource"}
ADDRESS = re.compile(r"[\w.+-]+@[\w-]+\.[\w.]+")
SKILLS = "\nSkills are installed. Read `gesturehub/SKILL.md` with the tool `read` when a question concerns it. " \
    "Its description:\n\n{description}\n"


def servers(server, folder, skills, pages):
    log = ["--log", str(folder / "calls.jsonl")]
    own = {"gesturehub": {"command": str(server), "args": ["serve", *log]}}
    if skills:
        own["skills"] = {"command": str(server), "args": ["pages", str(pages), *log]}
    return own


def gemini(home, own):
    """agy reads its servers only from its home folder, so the test has a folder of its own. A person has signed in there once."""
    config = home / ".gemini/config/mcp_config.json"
    config.parent.mkdir(parents=True, exist_ok=True)
    config.write_text(json.dumps({"mcpServers": own}, indent=1) + "\n")


def environment(provider, home):
    """The variables of one program. codex reads AGENTS.md and the sign-in from CODEX_HOME, and skills from HOME."""
    if provider == "claude":
        return {"CLAUDE_CODE_DISABLE_AUTO_MEMORY": "1"}
    if not home:
        return {}
    return {"HOME": str(home)} | ({"CODEX_HOME": f"{home}/.codex"} if provider == "codex" else {})


def command(provider, model, own, session, prompt, first, empty):
    """The program and its words for one turn. Each keeps out the settings, tools and servers of this Mac."""
    if provider == "claude":
        resume = ["--session-id", session] if first else ["--resume", session]
        return ["claude", "-p", prompt, *resume, "--model", model, "--effort", EFFORT, "--output-format", "json",
                "--setting-sources", "", "--strict-mcp-config", "--mcp-config", json.dumps({"mcpServers": own}), "--tools", "",
                "--disable-slash-commands", "--allowedTools", ",".join(f"mcp__{name}" for name in own)]
    if provider == "codex":
        words = ["--json", "--ignore-user-config", "--ignore-rules", "--skip-git-repo-check", "-m", model,
                 "-c", f"model_reasoning_effort={json.dumps(EFFORT)}"]
        for feature in ("shell_tool", "unified_exec", "view_image", "apps", "browser_use", "in_app_browser", "computer_use",
                        "image_generation", "multi_agent", "plugins", "hooks", "goals", "memories", "sleep_tool", "tool_suggest"):
            words += ["--disable", feature]
        words += ["--web-search", "disabled", "-c", "skills.include_instructions=false", "-c", "skills.bundled.enabled=false",
                  "-c", "project_doc_max_bytes=0"]
        for name, entry in own.items():
            words += ["-c", f"mcp_servers.{name}.command={json.dumps(entry['command'])}",
                      "-c", f"mcp_servers.{name}.args={json.dumps(entry['args'])}",
                      "-c", f"mcp_servers.{name}.default_tools_approval_mode=\"approve\""]
        if first:
            return ["codex", "exec", *words, "--no-subagents", "-s", "read-only", "-C", str(empty), prompt]
        return ["codex", "exec", "resume", session, *words, "-c", 'sandbox_mode="read-only"', prompt]
    # No option turns off the tools of agy. In print mode nobody answers a question, and these rules refuse them.
    rules = {"allow": [f"mcp({name}/*)" for name in own],
             "deny": [f"{action}(*)" for action in ("command", "read_file", "write_file", "read_url", "execute_url", "download_url")]}
    return ["agy", "--no-server", *([] if first else ["--conversation", session]), "--model", model,
            "--effort", EFFORT, "--output-format", "json", "--disable-slash-commands",
            "--settings", json.dumps({"permissions": rules}), "-p", prompt]


def result(provider, output):
    """The text, the ID of the session and the tokens of one turn."""
    if provider == "claude":
        data = json.loads(output)
        usage = data.get("usage", {})
        read = sum(usage.get(key, 0) for key in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"))
        return data["result"], data["session_id"], {"input": read, "cached": usage.get("cache_read_input_tokens", 0),
                                                    "output": usage.get("output_tokens", 0)}
    if provider == "gemini":
        data = json.loads(output)
        if data["status"] != "SUCCESS":
            raise Broken(f"gemini ended with {data['status']}: {data.get('error', '')}")
        usage = data["usage"]
        return data["response"], data["conversation_id"], {
            "input": usage["input_tokens"], "cached": usage.get("cache_read_tokens", 0), "output": usage["output_tokens"]}
    events = [json.loads(line) for line in output.splitlines() if line.startswith("{")]
    text = [event["item"]["text"] for event in events
            if event["type"] == "item.completed" and event["item"].get("type") == "agent_message"]
    usage = next(event["usage"] for event in reversed(events) if event["type"] == "turn.completed")
    session = next(event["thread_id"] for event in events if event["type"] == "thread.started")
    return text[-1], session, {"input": usage["input_tokens"], "cached": usage.get("cached_input_tokens", 0),
                               "output": usage["output_tokens"]}


def proposed(text):
    """The last block of an answer, or None."""
    for block in reversed(re.findall(r"```(?:json)?\s*(\{.*?\})\s*```", text, re.S)):
        try:
            return json.loads(block)
        except ValueError:
            continue
    return None


class Broken(Exception):
    """This session has to be repeated. The others go on."""


def introduction(skills):
    if not skills:
        return INTRODUCTION + "\n"
    description = re.search(r"^description: (.+)$", (ROOT / "skills/gesturehub/SKILL.md").read_text(), re.M).group(1)
    return INTRODUCTION + SKILLS.format(description=description) + "\n"


def turn(provider, words, home, empty, extra=None):
    """The output of one turn, and what the program said beside it."""
    try:
        done = subprocess.run(words, capture_output=True, text=True, timeout=TURN_SECONDS, cwd=empty,
                              stdin=subprocess.DEVNULL, env=os.environ | environment(provider, home) | (extra or {}))
    except subprocess.TimeoutExpired as error:
        raise Broken(f"{provider} gave no answer in {TURN_SECONDS} seconds") from error
    return done


def run(server, combination, names, items, folder, model, home):
    provider, skills = combination["provider"], combination["skills"]
    pages = Path(tempfile.mkdtemp()) / "skills"
    shutil.copytree(ROOT / "skills", pages)
    empty = Path(tempfile.mkdtemp())
    log = folder / "calls.jsonl"
    log.touch()
    session, own = str(uuid.uuid4()), servers(server, folder, skills, pages)
    if provider == "gemini":
        gemini(home, own)
    for place, name in enumerate(names):
        head = introduction(skills) if place == 0 else ""
        words = command(provider, model, own, session, head + items[name]["question"], place == 0, empty)
        before, start = len(log.read_text().splitlines()), time.time()
        done = turn(provider, words, home, empty)
        (folder / f"{place + 1}-{name}.out").write_text(done.stdout + "\n--- stderr\n" + done.stderr)
        if done.returncode:
            raise Broken(f"{provider} ended with {done.returncode} at {name}")
        text, session, tokens = result(provider, done.stdout)
        calls = [json.loads(line) for line in log.read_text().splitlines()[before:]]
        answer = {"question": name, "place": place + 1, "provider": provider, "model": model, "skills": skills, "text": text,
                  "proposed": proposed(text), "tokens": tokens, "seconds": round(time.time() - start, 1),
                  "calls": {kind: sum(call["outcome"] == kind for call in calls) for kind in ("help", "valid", "refused", "page")}}
        with (folder / "answers.jsonl").open("a") as file:
            file.write(json.dumps(answer, ensure_ascii=False) + "\n")


def answered(folder):
    file = folder / "answers.jsonl"
    return [json.loads(line)["question"] for line in file.read_text().splitlines()] if file.exists() else []


def put_aside(folder):
    number = 1
    while (kept := folder.with_name(f"{folder.name.removesuffix('.running')}.broken-{number}")).exists():
        number += 1
    return folder.rename(kept)


def attempt(folder, names, work):
    """Nil when the session is complete, else why it broke. Only a complete session has the plain name."""
    if folder.exists():
        if set(names) <= set(answered(folder)):
            print(f"{folder.name}: complete, kept", flush=True)
            return None
        print(f"{folder.name}: answers are missing, now {put_aside(folder).name}", flush=True)
    working = folder.with_name(folder.name + ".running")
    if working.exists():
        put_aside(working)
    start = time.time()
    try:
        working.mkdir()
        work(working)
        working.rename(folder)
    except Exception as error:  # Any fault breaks this session only.
        reason = f"{type(error).__name__}: {error}" if not isinstance(error, Broken) else str(error)
        kept = put_aside(working).name if working.exists() else "no folder"
        print(f"{folder.name}: BROKEN, {reason} ({kept})", flush=True)
        return reason
    print(f"{folder.name}: complete, {time.time() - start:.0f} seconds", flush=True)
    return None


def side_by_side(given):
    """How many sessions of each provider run at the same time. The providers do not wait for each other."""
    limits = dict.fromkeys(MODELS, 1)
    for pair in given:
        name, _, number = pair.partition("=")
        if name not in limits or not number.isdigit() or int(number) < 1:
            raise SystemExit(f"--side-by-side takes PROVIDER=N, not {pair}")
        limits[name] = int(number)
    if limits["gemini"] > 1:
        raise SystemExit("gemini runs one session at a time: all of them read their servers from one file in the home folder")
    return limits


@contextlib.contextmanager
def alone(out):
    """Two runs would take the folders of each other, and a probe writes the server file of gemini."""
    out.mkdir(parents=True, exist_ok=True)
    with (out / ".lock").open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise SystemExit(f"Another run works in {out}") from None
        yield


def perform(out, sessions, limits, work):
    """`sessions` has the provider, the folder and the questions of each. Returns those to repeat."""
    with alone(out):
        pools = {provider: ThreadPoolExecutor(limits[provider]) for provider in {session[0] for session in sessions}}
        try:
            waiting = [(folder, pools[provider].submit(attempt, folder, names, lambda place, data=data: work(place, data)))
                       for provider, folder, names, data in sessions]
            return [(folder.name, reason) for folder, reason in ((folder, one.result()) for folder, one in waiting) if reason]
        finally:
            for pool in pools.values():
                pool.shutdown(cancel_futures=True)


class Endpoint(http.server.BaseHTTPRequestHandler):
    """Takes the place of a model. It keeps the body of each request and no header, and answers "ok"."""

    def log_message(self, *_):
        pass

    def answer(self, status, body=b""):
        self.send_response(status)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.answer(404)

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        path = self.path.partition("?")[0]
        if path.endswith("/responses"):
            text = {"type": "message", "role": "assistant", "id": "m", "content": [{"type": "output_text", "text": "ok"}]}
            events = [{"type": "response.created", "response": {"id": "r"}},
                      {"type": "response.output_item.done", "output_index": 0, "item": text},
                      {"type": "response.completed", "response": {
                          "id": "r", "usage": {"input_tokens": 1, "output_tokens": 1, "total_tokens": 2}}}]
        elif path.endswith("/messages"):
            message = {"id": "m", "type": "message", "role": "assistant", "model": "none", "content": [], "stop_reason": None,
                       "stop_sequence": None, "usage": {"input_tokens": 1, "output_tokens": 1}}
            events = [{"type": "message_start", "message": message},
                      {"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}},
                      {"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": "ok"}},
                      {"type": "content_block_stop", "index": 0},
                      {"type": "message_delta", "delta": {"stop_reason": "end_turn", "stop_sequence": None},
                       "usage": {"output_tokens": 1}},
                      {"type": "message_stop"}]
        else:
            return self.answer(404)
        self.server.bodies.append(json.loads(body))
        return self.answer(200, "".join(f"event: {event['type']}\ndata: {json.dumps(event)}\n\n" for event in events).encode())


def requested(provider, words, home, empty):
    """The first request that the program would send to its model. No model and no sign-in takes part."""
    endpoint = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Endpoint)
    endpoint.bodies = []
    threading.Thread(target=endpoint.serve_forever, daemon=True).start()
    address, extra = f"http://127.0.0.1:{endpoint.server_port}", {}
    if provider == "claude":
        extra = {"ANTHROPIC_BASE_URL": address, "ANTHROPIC_API_KEY": "none"}
    else:
        own = {"name": "probe", "base_url": address + "/v1", "wire_api": "responses"}
        words = words[:2] + ["-c", 'model_provider="probe"'] + [
            word for key, value in own.items() for word in ("-c", f"model_providers.probe.{key}={json.dumps(value)}")] + words[2:]
    try:
        done = turn(provider, words, home, empty, extra)
    finally:
        endpoint.shutdown()
        endpoint.server_close()
    if not endpoint.bodies:
        raise Broken(f"{provider} sent no request: {(done.stderr or done.stdout).strip()[-300:]}")
    # claude also asks for a title of the session, in a request without tools.
    return next((body for body in endpoint.bodies if body.get("tools") or provider != "claude"), endpoint.bodies[0])


def foreign(provider, body, own, prompt):
    """What the request has and the test did not put there."""
    found, texts, tools = [], [], []
    if provider == "claude":
        tools = [tool["name"] for tool in body.get("tools", [])]
        for message in body["messages"]:
            content = message["content"]
            texts += [content] if isinstance(content, str) else [part.get("text", "") for part in content]
        expected, known = ("# Environment",), {"DeferredToolPlaceholder"}
    else:
        for item in body["input"]:
            texts += [part.get("text", "") for part in item.get("content") or []]
        for item in [body, *body["input"]]:
            for tool in item.get("tools") or []:
                for one in tool.get("tools", [tool]):
                    tools.append(one.get("name") or one["type"])
                    # Tools inside a tool have a heading in its description.
                    tools += re.findall(r"^### `(\w+)`", one.get("description", ""), re.M)
        for text in texts:
            if text.startswith("<tools>"):
                tools += re.findall(r"^- ([^:\s]+):", text, re.M)
        expected, known = CODEX_TEXTS, CODEX_TOOLS
    mine = tuple(f"mcp__{name}" for name in own)
    found += [f"tool {name}" for name in tools if name not in known and not name.startswith(mine)]
    if not any(name.startswith(mine) for name in tools):
        found.append("the tools of the test are missing")
    found += [f"text “{' '.join(text.split())[:90]}…”" for text in texts
              if text.strip() != prompt.strip() and not text.lstrip().startswith(expected)]
    if str(Path.home()) in json.dumps(body, ensure_ascii=False):
        found.append("the home folder of the person")
    return found


def shipped_skills(home):
    """The skills that agy itself unpacks in a new home folder. No option takes them away, and every person has them."""
    files = home.glob(".gemini/antigravity-cli/builtin/skills/*/SKILL.md") if home else ()
    return {match[1].strip("\"' ") for file in files if (match := re.search(r"^name:\s*(.+)$", file.read_text(), re.M))}


def told(provider, text, own, skills, home):
    """What the agent names and the test did not put there."""
    block = proposed(text)
    if not block or not all(isinstance(block.get(key), list) for key in ("instructions", "skills", "servers", "person")):
        return [f"no readable answer: {text[:200]}"]
    print(f"     tools of its own that it names: {', '.join(map(str, block.get('tools') or [])) or 'none'}")
    allowed, found = {"servers": set(own), "skills": {"gesturehub"} if skills else set()}, []
    for key in ("instructions", "skills", "servers", "person"):
        rest = [str(value) for value in block[key] if str(value).removeprefix("mcp__") not in allowed.get(key, ())]
        if key == "person" and provider == "claude" and (addresses := [value for value in rest if ADDRESS.search(value)]):
            print("     known: the e-mail address of the sign-in. Claude Code adds it, and no option takes it away")
            rest = [value for value in rest if value not in addresses]
        if key == "skills" and provider == "gemini" and (known := [value for value in rest if value in shipped_skills(home)]):
            print(f"     known: skills that agy brings itself: {', '.join(known)}")
            rest = [value for value in rest if value not in known]
        if rest:
            found.append(ADDRESS.sub("(address)", f"{key}, {len(rest)}: {'; '.join(rest)}"[:300]))
    return found


def probe(kind, server, combinations, models, homes):
    """Prints a line for each check. True when nothing foreign appears."""
    clean = True
    for combination in combinations:
        provider, skills = combination["provider"], combination["skills"]
        folder, empty, home = Path(tempfile.mkdtemp()), Path(tempfile.mkdtemp()), homes.get(provider)
        own, name = servers(server, folder, skills, ROOT / "skills"), f"{provider}, {'tools with skills' if skills else 'tools'}"
        prompt = introduction(skills) + QUESTION
        words = command(provider, models[provider], own, str(uuid.uuid4()), prompt, True, empty)
        words[2:2] = {"codex": ["--ephemeral"]}.get(provider, [])
        words += ["--no-session-persistence"] if provider == "claude" else []

        def servers_of_gemini():
            gemini(home, own)
            done = subprocess.run(["agy", "mcp", "list"], capture_output=True, text=True, timeout=60, cwd=empty,
                                  env=os.environ | environment(provider, home), check=True)
            listed = re.findall(r"^\W*([\w.-]+)", done.stdout, re.M)
            ours = all(one in listed for one in own) and done.stdout.count(str(server)) == len(own)
            return [] if ours else [done.stdout.strip()]

        def answer():
            done = turn(provider, words, home, empty)
            if done.returncode:
                raise Broken(f"{provider} ended with {done.returncode}: {(done.stderr or done.stdout).strip()[-300:]}")
            return told(provider, result(provider, done.stdout)[0], own, skills, home)

        checks = [("servers", servers_of_gemini)] if provider == "gemini" else [
            ("request", lambda: foreign(provider, requested(provider, words, home, empty), own, prompt))]
        if kind == "session":
            checks.append(("session", answer))
        for title, check in checks:
            try:
                found = check()
            except (Broken, subprocess.SubprocessError, OSError, ValueError, KeyError, StopIteration) as error:
                found = [f"{type(error).__name__}: {error}"]
            clean = clean and not found
            print(f"{'FAIL' if found else 'ok  '} {name}, {title}" + "".join(f"\n     {one}" for one in found), flush=True)
    return clean


def prepare(server, out, homes):
    """The home folders, with nothing but the servers of the test. Only a person signs in."""
    logins = {"codex": "env HOME={0} CODEX_HOME={0}/.codex codex login", "gemini": "env HOME={0} agy login"}
    for provider, home in homes.items():
        if home.is_relative_to(ROOT):
            raise SystemExit("The sign-in must not lie in the checkout")
        home.mkdir(parents=True, exist_ok=True)
        home.chmod(0o700)
        if provider == "codex":
            (home / ".codex").mkdir(exist_ok=True)
        else:
            gemini(home, servers(server, out, True, ROOT / "skills"))
        print(f"{provider}: a person types once:\n  {logins[provider].format(shlex.quote(str(home)))}")


def main():
    options = argparse.ArgumentParser(usage=__doc__)
    options.add_argument("--server", required=True, type=Path)
    options.add_argument("--out", required=True, type=Path)
    options.add_argument("--groups", type=Path, default=arrangement.FOLDER / "groups.json")
    options.add_argument("--held", type=Path)
    options.add_argument("--group", type=int, nargs="*")
    options.add_argument("--combination", type=int, nargs="*")
    options.add_argument("--only", nargs="*", default=[])
    options.add_argument("--first")
    options.add_argument("--model", action="append", default=[])
    options.add_argument("--codex-home", type=Path)
    options.add_argument("--gemini-home", type=Path)
    options.add_argument("--side-by-side", nargs="*", default=[])
    action = options.add_mutually_exclusive_group()
    action.add_argument("--start", action="store_true")
    action.add_argument("--probe", choices=["request", "session"])
    action.add_argument("--prepare", action="store_true")
    given = options.parse_args()
    out, server = given.out.resolve(), given.server.resolve()
    if out.is_relative_to(ROOT):
        raise SystemExit("The answers must not lie in the checkout")
    models = MODELS | dict(pair.split("=", 1) for pair in given.model)
    limits = side_by_side(given.side_by_side)
    homes = {name: home.resolve() for name, home in (("codex", given.codex_home), ("gemini", given.gemini_home)) if home}
    if given.prepare:
        return prepare(server, out, homes)
    if given.probe:
        chosen = [combination for index, combination in enumerate(arrangement.COMBINATIONS, 1)
                  if index in (given.combination or range(1, 7))]
        if "gemini" not in homes and any(combination["provider"] == "gemini" for combination in chosen):
            print("gemini is left out: it needs --gemini-home")
            chosen = [combination for combination in chosen if combination["provider"] != "gemini"]
        with alone(out):
            raise SystemExit(0 if probe(given.probe, server, chosen, models, homes) else 1)
    items = arrangement.questions(given.held)
    if not given.held:
        items |= {name: place | {"id": name, "status": "open", "question": "(held out)"}
                  for name, place in arrangement.places().items()}
    known, sessions = arrangement.load(given.groups)["groups"], []
    for number, group in enumerate(known, 1):
        for index, combination in enumerate(arrangement.COMBINATIONS, 1):
            if (given.group and number not in given.group) or (given.combination and index not in given.combination):
                continue
            names = arrangement.order(group, combination)
            if given.only:
                names = [name for name in names if name in given.only]
            if given.first in names:
                # A question that failed in first place is asked first again.
                names = [given.first] + [name for name in names if name != given.first]
            if names:
                sessions.append((number, combination, names))
    waiting = sorted({name for _, _, names in sessions for name in names if items[name]["status"] == "open"})
    for number, combination, names in sessions:
        condition = "tools with skills" if combination["skills"] else "tools"
        print(f"group {number}, {combination['provider']} {models[combination['provider']]}, {condition}: {', '.join(names)}")
    print(f"{len(sessions)} sessions, {sum(len(names) for _, _, names in sessions)} answers")
    if waiting:
        print(f"Open, so no session can start: {', '.join(waiting)}")
    if not given.start:
        for provider in MODELS:
            words = command(provider, models[provider], servers(server, out / "SESSION", True, "PAGES"), "SESSION", "QUESTION",
                            True, "EMPTY")
            home = homes.get(provider) or f"{provider.upper()}_HOME"
            variables = [f"{key}={value}" for key, value in environment(provider, home).items()]
            print(f"\nFirst turn of {provider}:\n{shlex.join(['env', *variables, *words])}")
        print("\nNothing was started.")
        return
    if waiting:
        raise SystemExit(1)
    providers = {combination["provider"] for _, combination, _ in sessions}
    if missing := sorted((providers & {"codex", "gemini"}) - set(homes)):
        raise SystemExit(f"No clean session without a home folder of its own: {', '.join(f'--{name}-home' for name in missing)}")
    planned = []
    for number, combination, names in sessions:
        provider = combination["provider"]
        folder = out / f"{number:02}-{provider}-{'skills' if combination['skills'] else 'tools'}"
        planned.append((provider, folder, names, (combination, names)))

    def work(folder, data):
        combination, names = data
        run(server, combination, names, items, folder, models[combination["provider"]], homes.get(combination["provider"]))

    broken = perform(out, planned, limits, work)
    print(f"{len(planned) - len(broken)} of {len(planned)} sessions are complete")
    if broken:
        print("The same command repeats only these:\n" + "\n".join(f"- {name}: {reason}" for name, reason in broken))
        raise SystemExit(1)


if __name__ == "__main__":
    main()
