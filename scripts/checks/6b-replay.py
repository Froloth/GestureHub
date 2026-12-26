#!/usr/bin/env python3
"""Replay recorded browserctl probes (commands.json + 6b-extra-probes.json) and verify stage 6b checks."""
import argparse
import itertools
import json
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RECORDING = ROOT / "docs/unified/commands.json"
EXTRA = Path(__file__).resolve().with_name("6b-extra-probes.json")
SCHEMA_FIXTURE = ROOT / "Tests/Fixtures/schema-v2.json"

# Extra parser-only probes covering ArgumentParser behaviors used by AutomatedChromeCLI
# that docs/unified/commands.json does not cover. Recorded ONLY from the frozen original binary.
# Each entry is (name, argv) or (name, argv, extra_env_dict).
EXTRA_VECTORS = [
    ("short_h_open", ["open", "-h"]),
    ("short_h_session", ["session", "-h"]),
    ("short_h_session_open", ["session", "open", "-h"]),
    ("short_h_help", ["help", "-h"]),
    ("short_h_after_pos", ["open", "value", "-h"]),
    ("short_h_combo", ["open", "value", "-hx"]),
    ("version_open", ["open", "--version"]),
    ("version_session", ["session", "--version"]),
    ("version_session_open", ["session", "open", "--version"]),
    ("version_install_bare", ["install", "--version"]),
    ("version_install_val_unk", ["install", "--version", "131.0.0.0", "--unknown-option"]),
    ("version_install_eq_unk", ["install", "--version=131.0.0.0", "--unknown-option"]),
    ("missing_req_opt", ["route", "add", "value"]),
    ("missing_req_opt_unk", ["route", "add", "value", "--unknown-option"]),
    ("missing_arg2_drag", ["drag", "src"]),
    ("missing_arg2_type", ["type", "target"]),
    ("missing_arg2_cookie_set", ["cookie", "set", "name"]),
    ("missing_arg2_storage_set", ["storage", "set", "key"]),
    ("missing_arg2_viewport", ["emulate", "viewport", "100"]),
    ("missing_variadic_select", ["select", "target"]),
    ("missing_variadic_upload", ["upload", "target"]),
    ("enum_mutex_resume", ["session", "resume", "--headed", "--headless"]),
    ("enum_mutex_relaunch", ["session", "relaunch", "--headed", "--headless"]),
    ("enum_val_headed", ["session", "resume", "--headed=bad"]),
    ("enum_val_headless", ["session", "relaunch", "--headless=bad"]),
    ("enum_dup_relaunch", ["session", "relaunch", "--headed", "--headed"]),
    ("uncond_neg_dy", ["scroll", "--dy", "-50", "--unknown-option"]),
    ("uncond_neg_all", ["scroll", "--dx", "-10.5", "--dy", "-20", "--x", "-1", "--y", "-2", "--unknown-option"]),
    ("uncond_dash_val", ["scroll", "--dx", "--json"]),
    ("uncond_dashdash", ["scroll", "--dx", "--"]),
    ("uncond_neg_bad", ["scroll", "--dx", "-abc"]),
    ("normal_neg_int", ["click", "bad", "--timeout-ms", "-50"]),
    ("normal_neg_int_eq", ["click", "bad", "--timeout-ms=-50"]),
    ("normal_opt_next_flag", ["click", "bad", "--session", "--json"]),
    ("normal_opt_dashdash", ["open", "--session", "--", "a"]),
    ("eq_invalid_int", ["open", "value", "--timeout-ms=abc"]),
    ("eq_empty_str", ["open", "--session=", "--unknown-option"]),
    ("eq_uncond_neg", ["scroll", "--dy=-50", "--unknown-option"]),
    ("eq_uncond_bad", ["scroll", "--dy=abc"]),
    ("eq_neg_double", ["emulate", "viewport", "1", "1", "--scale=-2.5", "--unknown-option"]),
    ("sp_neg_double", ["emulate", "viewport", "1", "1", "--scale", "-2.5", "--unknown-option"]),
    ("eq_unknown", ["open", "value", "--unknown=1"]),
    ("eq_near", ["open", "value", "--sesion=1"]),
    ("dashdash_surplus", ["open", "--", "value", "surplus"]),
    ("dashdash_viewport_bad", ["emulate", "viewport", "--", "abc", "1"]),
    ("dashdash_viewport_neg", ["emulate", "viewport", "--", "-10", "abc"]),
    ("nodashdash_viewport_neg", ["emulate", "viewport", "-10", "1"]),
    ("dashdash_help_as_pos", ["click", "--", "--help"]),
    ("dashdash_only", ["open", "--"]),
    ("dashdash_after_val", ["open", "a", "--"]),
    ("repeat_opt_unk", ["session", "open", "--allow-domain", "a.com", "--allow-domain", "b.com", "--unknown-option"]),
    ("repeat_opt_missing", ["session", "open", "--allow-domain"]),
    ("repeat_header_missing", ["route", "add", "value", "--action", "block", "--header"]),
    ("repeat_cat_missing", ["trace", "start", "--categories"]),
    ("dup_scalar_opt", ["click", "bad", "--session", "a", "--session", "b"]),
    ("dup_bool_flag", ["click", "bad", "--json", "--json"]),
    ("dup_req_opt", ["route", "add", "value", "--action", "block", "--action", "mock", "--unknown-option"]),
    ("unk_subcmd_root", ["bogus"]),
    ("unk_2_subcmd_root", ["bogus", "extra"]),
    ("near_subcmd_root", ["opne"]),
    ("unk_subcmd_group", ["session", "bogus"]),
    ("unk_2_subcmd_group", ["session", "bogus", "extra"]),
    ("near_subcmd_group", ["session", "opn"]),
    ("unk_short_root", ["-x"]),
    ("unk_short_leaf", ["open", "value", "-x"]),
    ("unk_short_eq", ["open", "a", "-x=1"]),
    ("unk_short_before_pos", ["open", "-x"]),
    ("unk_short_group", ["daemon", "-x"]),
    ("unk_short_scroll_x", ["scroll", "-x"]),
    ("near_short_scroll_dx", ["scroll", "-dx"]),
    ("help_group_bogus", ["help", "session", "bogus"]),
    ("help_leaf_extra", ["help", "open", "extra"]),
    ("help_help_help", ["help", "help", "--help"]),
    ("help_sub_unk", ["help", "open", "--unknown-option"]),
    ("int_float", ["open", "value", "--timeout-ms", "1.5"]),
    ("int_overflow", ["open", "value", "--timeout-ms", "99999999999999999999999"]),
    ("int_empty", ["open", "value", "--timeout-ms", ""]),
    ("double_empty", ["scroll", "--dy", ""]),
    ("double_nan", ["scroll", "--dy", "NaN", "--unknown-option"]),
    ("double_inf", ["scroll", "--dy", "inf", "--unknown-option"]),
    ("near_dist2", ["open", "value", "--sessio", "unused"]),
    ("near_dist3", ["open", "value", "--sessi", "unused"]),
    ("near_dist4", ["open", "value", "--sess", "unused"]),
    ("near_dist5", ["open", "value", "--ses", "unused"]),
    ("near_timeout1", ["open", "value", "--timeout-m", "1"]),
    ("near_timeout2", ["open", "value", "--timout-ms", "1"]),
    ("near_head", ["session", "relaunch", "--head"]),
    ("near_heade", ["session", "relaunch", "--heade"]),
    ("near_heades", ["session", "relaunch", "--heades"]),
    ("near_acton", ["route", "add", "value", "--acton", "block"]),
    ("near_nomatch", ["open", "value", "--zzzzzz"]),
    ("near_help_excluded", ["open", "value", "--hel"]),
    ("near_version_excluded", ["open", "value", "--versio"]),
    ("near_daemon_ver", ["daemon", "--versio"]),
    ("near_root_ver", ["--versio"]),
    ("near_transp", ["open", "value", "--jnos"]),
    ("near_short_none", ["open", "value", "-j"]),
    ("opt_before_pos_badint", ["open", "--timeout-ms", "abc", "value"]),
    ("opt_before_pos_unk", ["open", "--unknown-option", "value"]),
    ("help_after_badint", ["open", "--timeout-ms", "abc", "--help"]),
    ("ver_after_badint", ["open", "--timeout-ms", "abc", "--version"]),
    ("route_badstat_before_req", ["route", "add", "value", "--status", "abc"]),
    ("viewport_2bad", ["emulate", "viewport", "abc", "def"]),
    ("surplus_2_args", ["open", "a", "b", "c"]),
    ("unk_2_opts", ["open", "a", "--aaaaaaa", "--bbbbbbb"]),
    ("neg_pos_after_val", ["click", "a", "-1"]),
    ("single_dash_surplus", ["open", "-", "surplus"]),
    ("single_dash_viewport", ["emulate", "viewport", "-", "1"]),
    # Built-in flag precedence, empty `--name=`, `-opt=val`, invalid `---`/`-=`, help subcommand, width.
    ("ver_then_help_root", ["--version", "--help"]),
    ("open_ver_help", ["open", "value", "--version", "--help"]),
    ("open_help_badint", ["open", "https://x.io", "--help", "--timeout-ms", "abc"]),
    ("click_h_missing", ["click", "css=a", "-h", "--session"]),
    ("viewport_bad_help", ["emulate", "viewport", "abc", "600", "--help"]),
    ("viewport_bad_ver", ["emulate", "viewport", "abc", "600", "--version"]),
    ("open_ver_json1", ["open", "https://x.io", "--version", "--json=1"]),
    ("open_eq_empty_url", ["open", "--session=", "badurl"]),
    ("click_json_eq_empty", ["click", "bad", "--json="]),
    ("scroll_dy_eq_empty", ["scroll", "--dy=", "-50", "--unknown-option"]),
    ("open_single_dash_eq_h", ["open", "val", "-header=X:1"]),
    ("install_single_dash_eq_c", ["install", "-channel=x"]),
    ("route_single_dash_eq", ["route", "add", "p", "--action", "block", "-header=X:1"]),
    ("open_single_dash_eq_empty", ["open", "val", "-header="]),
    ("open_short_h_eq", ["open", "val", "-h=1"]),
    ("open_long_help_eq", ["open", "val", "--help=1"]),
    ("open_ver_eq1", ["open", "value", "--version=1"]),
    ("open_single_help", ["open", "-help"]),
    ("three_dashes_root", ["---foo"]),
    ("three_dashes_leaf", ["open", "---foo"]),
    ("dash_eq_root", ["-=x"]),
    ("dash_eq_leaf", ["open", "-=x"]),
    ("dash_eq_after_dashdash", ["open", "--", "-=x", "surplus"]),
    ("three_dashes_after_dd", ["open", "--", "---foo", "surplus"]),
    ("help_flag_open", ["help", "--help", "open"]),
    ("help_h_session_open", ["help", "-h", "session", "open"]),
    ("help_open_help_ver", ["help", "open", "--help", "--version"]),
    ("help_open_unk_ver", ["help", "open", "--unknown-option", "--version"]),
    ("help_unk_help_open", ["help", "--unknown-option", "--help", "open"]),
    ("help_route_add_header", ["help", "route", "add", "-header"]),
    ("help_install_channel", ["help", "install", "-channel"]),
    ("help_open_help_eq1", ["help", "open", "--help=1"]),
    ("help_open_help_eq1_ver", ["help", "open", "--help=1", "--version"]),
    ("help_open_h_eq1", ["help", "open", "-h=1"]),
    ("help_open_hh", ["help", "open", "-hh"]),
    ("help_open_help_single_eq1", ["help", "open", "-help=1"]),
    ("session_dashdash_only", ["session", "--"]),
    ("root_dashdash_only", ["--"]),
    ("session_dd_close", ["session", "--", "close"]),
    ("open_unk_help", ["open", "value", "--unknown-option", "--help"]),
    ("bogus_help", ["bogus", "--help"]),
    ("cookie_bogus_help", ["cookie", "bogus", "--help"]),
    ("scroll_dx_bare", ["scroll", "--dx"]),
    ("scroll_dy_h", ["scroll", "--dy", "-h"]),
    ("select_ab_unk", ["select", "target", "a", "b", "--unknown-option"]),
    ("upload_ab_unk", ["upload", "target", "a", "b", "--unknown-option"]),
    ("help_version", ["help", "--version"]),
    ("click_session_dash", ["click", "bad", "--session", "-"]),
    ("cols120_open", ["open", "--help"], {"COLUMNS": "120"}),
    ("cols120_session", ["session", "--help"], {"COLUMNS": "120"}),
    ("cols120_help", ["help"], {"COLUMNS": "120"}),
    ("cols60_connect", ["connect", "--help"], {"COLUMNS": "60"}),
    ("cols60_events", ["events", "--help"], {"COLUMNS": "60"}),
]


def unpack_vector(item):
    if len(item) == 2:
        return item[0], item[1], {}
    return item[0], item[1], dict(item[2])


def probe_env(home, extra_env=None):
    env = dict(
        HOME=home,
        CFFIXED_USER_HOME=home,
        TMPDIR=home + "/",
        PATH="/usr/bin:/bin:/usr/sbin:/sbin",
        LANG="en_US.UTF-8",
        GESTUREHUB_NO_AUTO_LAUNCH="1",
        MAC_CU_NO_GESTUREHUB_LAUNCH="1",
        GESTUREHUB_STATE_DIR=home + "/state",
        BROWSERHUB_HOME=home + "/bh",
        BROWSERHUB_NO_PORTAL="1",
        BROWSERHUB_AUTOMATED_CHROME=home + "/absent",
        BROWSERHUB_CFT_MANIFEST_URL="file://" + home + "/nonexistent.json",
    )
    if extra_env:
        env.update(extra_env)
    return env


def run_probe(binary, argv, extra_env=None):
    with tempfile.TemporaryDirectory() as home:
        proc = subprocess.run(
            [binary, *argv],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            env=probe_env(home, extra_env=extra_env),
            cwd=home,
            timeout=15,
        )
    if proc.returncode < 0:
        raise RuntimeError(f"signal {-proc.returncode} for {argv}")
    return proc.returncode, proc.stdout, proc.stderr


def record_extra(baseline_root):
    binary = Path(baseline_root).resolve() / "src/BrowserHub/.build/debug/browserctl"
    if not binary.is_file():
        sys.exit(f"Frozen baseline browserctl not found: {binary}")
    strings = {}
    probes = {}
    for item in EXTRA_VECTORS:
        name, argv, extra_env = unpack_vector(item)
        code, stdout, stderr = run_probe(binary, argv, extra_env=extra_env)
        row = {
            "args": argv,
            "exit": code,
            "stdout": strings.setdefault(stdout.decode(), len(strings)),
            "stderr": strings.setdefault(stderr.decode(), len(strings)),
        }
        if extra_env:
            row["env"] = extra_env
        probes[name] = row
    EXTRA.write_text(json.dumps({"strings": list(strings), "probes": probes}, ensure_ascii=False, indent=2) + "\n")
    print(f"Recorded {len(probes)} extra probes from frozen baseline to {EXTRA.name}")


def load_extra_probes():
    if not EXTRA.is_file():
        sys.exit(f"Missing required extra probes file: {EXTRA}")
    extra = json.loads(EXTRA.read_text())
    expected_map = {name: (argv, extra_env) for name, argv, extra_env in map(unpack_vector, EXTRA_VECTORS)}
    recorded_map = {
        name: (entry["args"], dict(entry.get("env") or {}))
        for name, entry in extra["probes"].items()
    }
    if recorded_map != expected_map:
        missing = sorted(set(expected_map) - set(recorded_map))
        unexpected = sorted(set(recorded_map) - set(expected_map))
        changed = sorted(k for k in set(expected_map) & set(recorded_map) if expected_map[k] != recorded_map[k])
        sys.exit(f"6b-extra-probes.json out of sync with EXTRA_VECTORS: missing={missing} unexpected={unexpected} changed={changed}")
    return extra


def command_of_page(text):
    """The command that a help page is about, from its usage line. None for any other text."""
    if not text.startswith("OVERVIEW: "):
        return None
    usage = text.partition("\nUSAGE: ")[2].partition("\n")[0].split()
    return " ".join(itertools.takewhile(lambda word: word[0] not in "<[(", usage)) if usage else None


def words(data):
    return b" ".join(data.split())


def matches(want, got, extra_env):
    """The same text. A help page for another width has the same words, wrapped at that width."""
    if want == got or not (extra_env.get("COLUMNS") and want.startswith(b"OVERVIEW: ")):
        return want == got
    widest = max((len(line) for line in got.decode().splitlines() if not line.startswith("USAGE: ")), default=0)
    return words(want) == words(got) and widest <= int(extra_env["COLUMNS"])


def load_probes(prefix=None):
    expected = []
    rec = json.loads(RECORDING.read_text())
    strings = rec["strings"]
    pages = {command_of_page(text): text for text in strings}
    recorded = {tuple(entry["args"]): strings[entry["stdout"]] for cmd, row in rec["commands"].items()
                if cmd.startswith("browserctl") for kind, entry in row.items() if kind != "omitted"}
    for cmd, row in rec["commands"].items():
        if not cmd.startswith("browserctl"):
            continue
        if prefix and not cmd.startswith(prefix):
            continue
        for kind, entry in row.items():
            if kind == "omitted":
                continue
            expected.append((
                f"commands.json:{cmd}:{kind}",
                entry["args"],
                {},
                entry["exit"],
                strings[entry["stdout"]].encode(),
                strings[entry["stderr"]].encode(),
            ))
    if not prefix or prefix == "6b-extra":
        extra = load_extra_probes()
        ex_strings = extra["strings"]
        for name, entry in extra["probes"].items():
            # The help of a command is one text wherever it is printed. The recording has it, and commands-changes.tsv
            # the reason of each change, so the frozen text of the original stands only for a call without a recording.
            frozen = ex_strings[entry["stdout"]]
            page = recorded.get(tuple(entry["args"]), pages.get(command_of_page(frozen) or "", frozen))
            expected.append((
                f"6b-extra:{name}",
                entry["args"],
                dict(entry.get("env") or {}),
                entry["exit"],
                page.encode(),
                ex_strings[entry["stderr"]].encode(),
            ))
    return expected


def replay(binary, prefix=None):
    expected = load_probes(prefix=prefix)
    min_expected = len(expected)
    if not prefix:
        rec = json.loads(RECORDING.read_text())
        rec_count = sum(
            len([k for k in row if k != "omitted"])
            for cmd, row in rec["commands"].items()
            if cmd.startswith("browserctl")
        )
        extra_count = len(load_extra_probes()["probes"])
        min_expected = rec_count + extra_count
    ran = 0
    mismatches = []
    for label, argv, extra_env, want_exit, want_out, want_err in expected:
        got_exit, got_out, got_err = run_probe(binary, argv, extra_env=extra_env)
        ran += 1
        if got_exit != want_exit or not matches(want_out, got_out, extra_env) or got_err != want_err:
            mismatches.append((label, argv, want_exit, got_exit, want_out, got_out, want_err, got_err))
    print(f"Replayed {ran} browserctl probes (expected at least {min_expected}).")
    if mismatches:
        print(f"Total mismatches: {len(mismatches)} (showing up to 20)", file=sys.stderr)
        for label, argv, we, ge, wo, go, wr, gr in mismatches[:20]:
            print(f"MISMATCH {label} argv={argv}", file=sys.stderr)
            if we != ge:
                print(f"  exit: want={we} got={ge}", file=sys.stderr)
            if wo != go:
                print(f"  stdout want={wo[:240]!r}\n  stdout got ={go[:240]!r}", file=sys.stderr)
            if wr != gr:
                print(f"  stderr want={wr[:240]!r}\n  stderr got ={gr[:240]!r}", file=sys.stderr)
        sys.exit(1)
    if ran < min_expected:
        sys.exit(f"Probe count {ran} is smaller than recording {min_expected}")


def verify_command_help_path(binary, path):
    code, out, err = run_probe(binary, [*path, "--help"])
    expected_usage = f"\nUSAGE: browserctl {' '.join(path)}".encode()
    has_exact_usage = (expected_usage + b" ") in out or (expected_usage + b"\n") in out
    if code != 0 or not out.startswith(b"OVERVIEW:") or not has_exact_usage or err:
        return False, f"Command {path} failed --help check: exit={code} has_exact_usage={has_exact_usage}"
    return True, ""


def check_schema(binary):
    code, stdout, stderr = run_probe(binary, ["schema"])
    if code != 0 or stderr:
        sys.exit(f"browserctl schema failed: exit={code} stderr={stderr!r}")
    want = SCHEMA_FIXTURE.read_bytes()
    if stdout != want:
        sys.exit("browserctl schema output differs from Tests/Fixtures/schema-v2.json")
    doc = json.loads(stdout.decode())
    methods = [c["method"] for c in doc["commands"]]
    if not methods:
        sys.exit("schema-v2.json contains no commands")
    cli_commands = {
        "session.open": ["session", "open"], "session.list": ["session", "list"],
        "session.close": ["session", "close"], "session.resume": ["session", "resume"],
        "session.relaunch": ["session", "relaunch"], "session.connect": ["connect"],
        "daemon.status": ["daemon", "status"], "daemon.stop": ["daemon", "stop"],
        "page.open": ["open"], "page.snapshot": ["snapshot"], "page.click": ["click"],
        "page.fill": ["fill"], "page.type": ["type"], "page.press": ["press"],
        "page.hover": ["hover"], "page.select": ["select"], "page.drag": ["drag"],
        "page.scroll": ["scroll"], "page.wait": ["wait"], "page.eval": ["eval"],
        "page.screenshot": ["screenshot"], "page.get": ["get"], "page.back": ["back"],
        "page.forward": ["forward"], "page.reload": ["reload"], "page.upload": ["upload"],
        "page.pdf": ["pdf"], "tab.list": ["tab", "list"], "tab.new": ["tab", "new"],
        "tab.switch": ["tab", "switch"], "tab.close": ["tab", "close"],
        "dialog.status": ["dialog", "status"], "dialog.accept": ["dialog", "accept"],
        "dialog.dismiss": ["dialog", "dismiss"], "cookie.list": ["cookie", "list"],
        "cookie.set": ["cookie", "set"], "cookie.delete": ["cookie", "delete"],
        "cookie.clear": ["cookie", "clear"], "storage.list": ["storage", "list"],
        "storage.get": ["storage", "get"], "storage.set": ["storage", "set"],
        "storage.delete": ["storage", "delete"], "storage.clear": ["storage", "clear"],
        "download.list": ["download", "list"], "download.wait": ["wait"],
        "network.list": ["network", "list"], "network.clear": ["network", "clear"],
        "network.har": ["network", "har"], "console.list": ["console", "list"],
        "console.clear": ["console", "clear"], "console.capture": ["console", "capture"],
        "route.add": ["route", "add"], "route.list": ["route", "list"],
        "route.remove": ["route", "remove"], "route.clear": ["route", "clear"],
        "emulate.viewport": ["emulate", "viewport"], "emulate.ua": ["emulate", "ua"],
        "emulate.reset": ["emulate", "reset"], "events.list": ["events"],
        "events.subscribe": ["events"], "control.requestHuman": ["request-human"],
        "control.takeover": ["takeover"], "control.handback": ["handback"],
        "control.waitHumanDone": ["wait"], "control.status": ["tui"],
        "control.humanInput": ["tui"], "page.screencast": ["tui"],
        "trace.start": ["trace", "start"], "trace.stop": ["trace", "stop"],
        "record.start": ["record", "start"], "record.stop": ["record", "stop"],
        "record.status": ["record", "status"], "hello": None,
    }
    missing = [m for m in methods if m not in cli_commands]
    if missing:
        sys.exit(f"Unmapped schema methods: {missing}")
    checked_paths = set()
    for path in cli_commands.values():
        if path is None:
            continue
        key = tuple(path)
        if key in checked_paths:
            continue
        checked_paths.add(key)
        ok, reason = verify_command_help_path(binary, path)
        if not ok:
            sys.exit(reason)
    # Counterproof: a missing subcommand such as `console bogus` must fail the USAGE path check.
    bogus_ok, _ = verify_command_help_path(binary, ["console", "bogus"])
    if bogus_ok:
        sys.exit("Schema check counterproof failed: bogus path ['console', 'bogus'] was accepted")
    print(f"Schema check passed: {len(methods)} methods verified across {len(checked_paths)} CLI paths (bogus path rejected).")


def measure_mcp_startup(binary, baseline_binary=None):
    payload = (
        json.dumps({
            "jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "lat", "version": "1"}},
        }) + "\n" + json.dumps({"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}}) + "\n"
    ).encode()

    def sample(exe):
        times = []
        for _ in range(5):
            with tempfile.TemporaryDirectory() as home:
                t0 = time.perf_counter()
                proc = subprocess.run(
                    [exe, "mcp"],
                    input=payload,
                    capture_output=True,
                    env=probe_env(home),
                    cwd=home,
                    timeout=15,
                )
                elapsed_ms = (time.perf_counter() - t0) * 1000.0
                if proc.returncode != 0:
                    sys.exit(f"{exe} mcp failed with {proc.returncode}: {proc.stderr!r}")
                lines = [json.loads(line) for line in proc.stdout.splitlines()]
                if [r["id"] for r in lines] != [1, 2]:
                    sys.exit(f"Unexpected mcp response from {exe}")
                times.append(elapsed_ms)
        times.sort()
        return times[len(times) // 2], times

    cand_med, cand_all = sample(binary)
    limit = 20.0
    if baseline_binary and Path(baseline_binary).is_file():
        base_med, base_all = sample(baseline_binary)
        if base_med > 13.4:
            limit = 20.0 * (base_med / 13.4)
        print(
            f"browserctl mcp startup median: candidate={cand_med:.2f}ms (all={[round(x, 2) for x in cand_all]}), "
            f"baseline={base_med:.2f}ms (all={[round(x, 2) for x in base_all]}), limit={limit:.2f}ms"
        )
    else:
        print(f"browserctl mcp startup median: candidate={cand_med:.2f}ms (limit={limit:.2f}ms)")
    if cand_med > limit:
        sys.exit(f"browserctl mcp startup {cand_med:.2f}ms exceeded limit {limit:.2f}ms")


def counterproof(binary):
    """Prove the replay check fails with exactly one expected mismatch for help, error text, and exit code."""
    cases = [
        (
            "changed_help_line",
            "browserctl open",
            "commands.json:browserctl open:help",
            'if [ "$1" = "open" ] && [ "$2" = "--help" ]; then\n'
            '  "$REAL_BIN" "$@" | sed "s/Navigate to a URL/Navigate to a changed URL/"\n'
            '  exit ${PIPESTATUS[0]}\n'
            'fi\n',
        ),
        (
            "changed_page_elsewhere",
            "6b-extra",
            "6b-extra:short_h_open",
            'if [ "$1" = "open" ] && [ "$2" = "-h" ]; then\n'
            '  "$REAL_BIN" "$@" | sed "s/Navigate to a URL/Navigate to a changed URL/"\n'
            '  exit ${PIPESTATUS[0]}\n'
            'fi\n',
        ),
        (
            "changed_error_text",
            "browserctl open",
            "commands.json:browserctl open:near",
            'if [ "$1" = "open" ] && [ "$2" = "value" ] && [ "$3" = "--sesion" ]; then\n'
            '  err=$("$REAL_BIN" "$@" 2>&1)\n'
            '  rc=$?\n'
            '  printf "%s\\n" "${err//Did you mean/Perhaps you meant}" >&2\n'
            '  exit $rc\n'
            'fi\n',
        ),
        (
            "changed_exit_code",
            "browserctl open",
            "commands.json:browserctl open:missing",
            'if [ "$1" = "open" ] && [ "$2" = "--session" ] && [ "$#" -eq 2 ]; then\n'
            '  "$REAL_BIN" "$@"\n'
            '  exit 64\n'
            'fi\n',
        ),
    ]
    real_bin = str(Path(binary).resolve())
    for label, prefix, expected_mismatch, hook in cases:
        with tempfile.TemporaryDirectory() as tmp:
            wrapper = Path(tmp) / "browserctl-defect"
            wrapper.write_text(f"#!/bin/bash\nREAL_BIN={json.dumps(real_bin)}\n{hook}exec \"$REAL_BIN\" \"$@\"\n")
            wrapper.chmod(0o755)
            proc = subprocess.run(
                [sys.executable, "-B", __file__, "replay", str(wrapper), "--prefix", prefix],
                capture_output=True,
                text=True,
                timeout=30,
            )
            if proc.returncode == 0:
                sys.exit(f"Counterproof failed: planted defect {label} was not caught")
            mismatch_lines = [line for line in proc.stderr.splitlines() if line.startswith("MISMATCH ")]
            if len(mismatch_lines) != 1 or not mismatch_lines[0].startswith(f"MISMATCH {expected_mismatch} "):
                sys.exit(
                    f"Counterproof {label} expected exactly 1 mismatch for {expected_mismatch}, "
                    f"got {mismatch_lines!r}\nstderr={proc.stderr}"
                )
            print(f"Counterproof passed: planted defect {label} triggered exact mismatch {expected_mismatch}.")


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="action", required=True)
    rec = sub.add_parser("record-extra")
    rec.add_argument("baseline_root")
    rep = sub.add_parser("replay")
    rep.add_argument("binary")
    rep.add_argument("--prefix")
    sch = sub.add_parser("schema")
    sch.add_argument("binary")
    lat = sub.add_parser("latency")
    lat.add_argument("binary")
    lat.add_argument("--baseline")
    cp = sub.add_parser("counterproof")
    cp.add_argument("binary")
    args = ap.parse_args()
    if args.action == "record-extra":
        record_extra(args.baseline_root)
    elif args.action == "replay":
        replay(args.binary, prefix=args.prefix)
    elif args.action == "schema":
        check_schema(args.binary)
    elif args.action == "latency":
        measure_mcp_startup(args.binary, baseline_binary=args.baseline)
    elif args.action == "counterproof":
        counterproof(args.binary)


if __name__ == "__main__":
    main()
