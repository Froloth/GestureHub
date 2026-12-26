# Checking the unified package

Use a clean checkout with the baseline toolchain, SwiftLint and access to the pinned SwiftPM packages. Set `reference` to the absolute path of the frozen `unified-baseline` folder. Run the following from the repository root.

```sh
UNIFIED_BASELINE="$reference" scripts/check.sh 1
```

The argument selects the stage (default 1). The runner forwards the reference through `EYEBUILD_PASS_ENV`. Its eyebuild purpose is `unified-check-` plus the first 16 hex digits of SHA-256 of the physical working directory as printed by `pwd -P`, including the newline. Each worktree has its own scratch directories. The last line gives the evidence path. Save that folder before clearing build output. An earlier run moves to `previous.*/evidence`.

The runner records the stage, commit, tree, branch, status and change fingerprints. It compares the start and end snapshots and fails on a change. It records the final exit code in `check-status.txt`. Run from an idle checkout. Changes made and reverted between snapshots cannot be detected.

## What runs

- Check manifest edges, source imports and original gesturectl dispatch names. Build debug products twice, build MacControl explicitly, and discover every test.
- Run each old suite in a separate process. Modules outside the existing groups run in `additional/unified.json`. A missing, skipped or failed result there fails verification. Browser-only exclusions never apply to the unified group.
- Run the optimized Swiftail build and tests alongside the independent debug and standalone work. The two lanes have separate scratch, home and temporary directories. The optimized build requests six jobs and the unsigned generic iOS build requests four. After both lanes join, run SwiftailControlTests alone with `--no-parallel`. No test is retried: a failure or an absent result is fatal.
- Compare legacy test and contract evidence, then byte-compare command captures. Run every `scripts/checks/*.sh` in lexical order from the repository root with the stage as its first argument. The scripts inherit `EYEBUILD_DIR`. Each runs even if another hook fails. The import hook checks all Swiftail sources and tests with upstream SwiftLint rules and typechecks PhysicalRunner against the simulator SDK. GestureKit already builds the bundled SimHelper in its tests. TerminalUI and TerminalDriver sources and tests share the strict browser lint rules. The root manifest stays outside lint. The Linux job is not measured here.

## Frozen evidence

Keep these siblings outside the checkout. The originals in the first directory are read-only.

```text
unified-baseline/
  compare.sh
  tests/
  contracts/
unified-baseline-additional/
  TerminalUI.json
  Swiftail.json
  Swiftail-0.1.6.json
```

Stage 1 used `TerminalUI.json` and `Swiftail.json` from the accepted run in `unified-stage1/evidence/additional/original/`. These files came from Git archives of TerminalUI `a9a501c` and Swiftail 0.1.4 (`93622cb`). Keep the stage 1 originals for branches that still compare against them.

This branch compares `additional/Swiftail.json` from the candidate with the read-only `Swiftail-0.1.6.json` generated from a separate Git archive of Swiftail 0.1.6 (`76f1509`). TerminalUI still uses its stage 1 original. To provision another machine, copy all three files. The comparison script checks the SHA-256 digests of the selected originals before comparing individual IDs and statuses. Never refresh an original from the candidate.

Swiftail uses `-Xswiftc -O` with debug test selection, matching the archived original. Optimized discovery must match debug discovery. Optional Go tools and account-backed gates have no tools or credentials set. Release-only measurements stay disabled.

The frozen comparison tool reads the five legacy suites. The wrapper checks names and statuses in all seven frozen suites. The stage and ported lists in `docs/unified/allowed/` together must match the differences exactly, including multiplicity. Order does not matter. Use the literal comparison lines. Status changes that the frozen script would overlook are written as `STATUS <suite> <test> <old> -> <new>` in `differences.txt`. Never allow new failures, lost coverage, invalid statuses or missing evidence. Stage 1 requires the same IDs. Later stages can add passing tests. A new test that needs a device or a screen is skipped here: add its line `NEW_SKIPPED <suite> <test>` to `docs/unified/allowed/live.txt` in the commit that adds the test, and show its live run in the report of its stage. From stage 2 on, exactly the new tests in that list must be skipped. A stale allowance fails. See `omissions.txt` for skipped and unexecuted cases and `metrics.json` for commands, times and load averages.

## Parser coverage and exclusions

Regenerate only from the original frozen executables after reviewing dispatch for side effects.

```sh
eyebuild run recording -- python3 -B scripts/record-commands.py "$reference" docs/unified/commands.json
```

Each command records argument vectors, exit codes, output string indices and reasons for omissions. The browser probes include `help <path>`, redirects, invalid numbers, surplus fixed-arity arguments and near-miss options. Variadic commands could act on another positional. The native host starts before help parsing. Never replay against installed apps.

Since stage 3b each command of `gesturectl` has its own help and its own errors, from the catalog. `docs/unified/contracts/commands-changes.tsv` names each part of a probe that differs from the recording of stage 1, with the ids that cause it, and `docs/unified/commands.json` is the recording that later stages compare with. A probe still proves only the text and the exit code, not that the command does its work. Two merged lanes join `commands.json` by the expanded texts, because the file holds indices into one list of strings. The static checker compares literal cases and command branches with the original Git revision, including delegated pointer and enum names. It does not check reachability or semantics.

mac-cu has no generic help or error route. Only mode settings have a local parser. The historical help fixture is a source observation, verified without starting a client. The Mac MCP probe calls the original handler and uses a protected target. Requests are limited to initialization, listing, an unknown method and a refusal. Browser tests use a nonexistent browser path or the package's fake browser. WebKit window tests, desktop automation, plugin-host cases and live scripts remain excluded.
