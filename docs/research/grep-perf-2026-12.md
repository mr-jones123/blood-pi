# bpi's grep tool: one pass over bytes, and how it compares with rg and bgrep (2026-12)

bpi's `grep` tool is a 60-line function in `src/tools.blood` over `pkg/regex` and its own directory
walker; it does not call ripgrep or Blood's `bgrep`. On a 39.8 MB / 4182-file text corpus it took
168.0 ms median; after replacing the per-line scan with one `(?m)` pass over file bytes it takes
98.6 ms median in the same interleaved run (-41%, 1.70x), with allocations down from 564.2K to
15.7K. It is still about 2.4x slower than `bgrep` 0.1.9 (41.0 ms) and `rg` 15.2.0 (43.9 ms), and
the limiter is that it reads and scans on one thread.

## What ran

- Host: Apple M4, macOS 27.0.1; Blood 0.0.19 (`#54f5e63e`); `rg` 15.2.0 (`/opt/homebrew/bin/rg`);
  `bgrep` 0.1.9, macos-arm64 archive from `anoma.ly/release/bgrep/cli/stable.json`, sha256
  `dee688d0...c37d1` (unpacked in `/tmp/bgrep`, not installed).
- Corpus: `/tmp/bpi-corpus`, a copy of `makora/apps` + `makora/packages` keeping `.ts`, `.tsx`,
  `.md`, `.js` and skipping `node_modules`, `dist`, `out`, `.git`: 4182 files, 39.8 MB.
- Tool under test: `./bpi benchgrep --root /tmp/bpi-corpus -p PATTERN` (the `benchgrep`
  subcommand in `src/main.blood` runs the `grep` tool once and prints `ms hits`). `rg --no-config
  PATTERN /tmp/bpi-corpus` and `bgrep PATTERN /tmp/bpi-corpus` are the references.
- Times are whole-process wall from Python `time.perf_counter`, page cache warm, four commands
  alternating in each of 9 rounds; load average 5.3 during the run (machine busy: two `node`
  processes at ~106% CPU).
- A second corpus: `@earendil-works` inside pi 1.11.0's `node_modules` (42 MB), 5 rounds.

## Findings

| Tool | `TODO` median (min-max) | `runTurn` median (min-max) | hits (`TODO` / `runTurn`) |
|---|---|---|---|
| bpi `grep` before | 168.0 ms (162.0-172.1) | 180.1 ms (168.5-190.6) | 23 / 2 |
| bpi `grep` after | 98.6 ms (92.9-100.4) | 104.9 ms (99.0-170.6) | 23 / 2 |
| `rg` 15.2.0 | 43.9 ms (42.8-46.0) | 45.3 ms (43.2-81.1) | 23 / 2 |
| `bgrep` 0.1.9 | 41.0 ms (39.6-42.6) | 41.7 ms (40.6-90.2) | 23 / 2 |

- A quieter run earlier in the session (load 2-3) gave 138.0 -> 67.1 ms (`TODO`) and 130.9 -> 71.3
  ms (`runTurn`); `rg` 37.0 / 37.3, `bgrep` 33.3 / 33.8. The ratio moves with load, so the
  interleaved table above is the number to quote.
- Second corpus (5 rounds, `ExitPlanMode`, 3 hits): bpi 61.0 ms, `rg` 38.0 ms, `bgrep` 34.2 ms.
- `blood profile blood_pi.main --alloc -- benchgrep`: before 564.2K allocations / 109.2 MiB, after
  15.7K / 40.1 MiB. The before profile was dominated by `std.text.lines` (46.4 MiB in 537,080
  allocations), then the whole-file `read_text` copy (38.6 MiB in 4182) and the lines `Vec`
  (22.0 MiB in 4183). After, 38.6 MiB in 4182 is the file reads themselves.
- After profile: 1.008B instructions, 275M cycles, IPC 3.66, regime `COMPUTE_BOUND`, 15.7K allocs.
- `bgrep` versus `rg` on a plain literal scan: 41.0 vs 43.9 ms (`TODO`), 41.7 vs 45.3
  (`runTurn`) - about 6-7% faster in the same run. `apps/bgrep/CHANGELOG.md` claims larger wins
  only for specific modes: "`-z` gzip decompression is up to 1.4x faster than `rg -z`" and "a wide
  `-f` pattern set runs 4.4-5.0x faster on 50k-pattern sets".

## What changed in `src/tools.blood`

- `tool_grep` compiles `(?m)` + pattern and calls `regex.Matcher.find_bytes_at(matcher, data, pos)`
  once per match over `std.sys.Fs.read(full)` bytes, so `^`/`$` still match at line edges and there
  is no per-line `Vec<str>` or per-line `is_match`.
- Line number and line bounds come from `std.bytes.find_byte(data, from, to, '\n')`; only the
  matching line is turned into text (`std.text.from_utf8_lossy`).
- Files with a NUL byte in the first 8192 bytes (`GLOB_BINARY_PROBE`) are skipped. The old code
  skipped any file `read_text` refused as non-UTF-8 (`Malformed`); now non-UTF-8 text is searched and
  shown lossily.
- Behaviour that changed: a pattern containing `\n` can now match across lines (before, each line
  was a separate haystack). Output format, the 100-hit cap and the message strings are unchanged.
- Tests added in `src/tools_tests.blood`: `^` anchor on a non-first line, two matches on one line counted
  once, a binary file skipped.

## What was tried and dropped

- **Threads (mantra 6).** `std.tasks.par_map` over the file list compiles, passes the tests, and is
  the obvious way to reach `rg`-class time. It does not build: `blood build blood_pi.main` rejects
  `src/agent.blood:60` (`Tools.call`) with `worker_violation` - a worker reaches the `Tools` layer, and
  `Tools.Console` (used by `--context repl`) holds a linear interpreter in a `Mutex` that is not
  `Portable + Shareable`. This is the same blocker already recorded for `with_timeout`, the SIGINT
  watcher and parallel tool calls. Reverted to the sequential scan; the limiter is named, not hidden.
- **Smaller binary probe.** `GLOB_BINARY_PROBE` 8192 vs 1024 vs 0 made no measurable difference
  (73-83 ms, within noise).
- **Dropping `(?m)`.** No timing difference (75-98 ms), and it broke the `^` anchor test.

## Not checked

- `blood profile --lines` sampling returned 0 samples (workload too short); the phase split came
  from one instrumented test run (list 18 ms, read all 67-88 ms, scan 59 ms) and is indicative only.
- Corpus is two repos of 40 MB; no test of a multi-GB tree or a cold page cache.
- `-i`, `-F`, glob and ignore-file flags do not exist in the tool; the comparison is one literal
  pattern and one identifier pattern.

## Next, with cost

- Make the interpreter host `Portable + Shareable` (store the `Repl` behind a shareable wrapper, or
  drop the `Mutex` state from `Tools.Console`): 1-2 days, then `par_map` over files should bring
  grep to `rg`-class time and unblocks `with_timeout` and the SIGINT watcher.
- Or shell out to `bgrep` when it is on `PATH` (`bpi` is a process anyway): ~1 hour, buys 41 ms
  here, but adds an external dependency and loses the in-process tool path.


## Update: the tool now runs `bgrep` (same session, after the measurement above)

The `grep` tool no longer scans in process by default. `service Grep { fn scan(pattern, root, sub) }`
in `src/grep.blood` has two layers: `Grep.Bgrep` (one `bgrep --no-config --json -e PATTERN -- SUB`
child, parsed by the pure `parse_bgrep_json`) and `Grep.Builtin` (the byte scan above). `main`
provides `Grep.Bgrep`; if the binary is missing (`std.sys.IoError`) or `BPI_GREP_BIN` points at
nothing, `Grep.Bgrep` falls back to the byte scan, so `bpi` still works without `bgrep`.

- Installed: `bgrep` 0.1.9 at `~/.local/bin/bgrep` (binary sha256 `11bbd2d5...95f70`, from the
  macos-arm64 release archive whose sha256 is `dee688d0...c37d1`). Version override:
  `BPI_GREP_BIN=/path/to/bgrep`.
- Measured after the switch (9 interleaved whole-process rounds, load 4.13, same corpus, same
  harness; `bpi(fallback)` is `BPI_GREP_BIN=/nonexistent/bgrep`):

| Tool | `TODO` median (min-max) | `runTurn` median (min-max) | hits |
|---|---|---|---|
| bpi `grep` via `bgrep` | 37.8 ms (36.8-79.4) | 37.6 ms (37.2-38.2) | 23 / 2 |
| bpi `grep` builtin fallback | 69.0 ms (68.2-76.7) | 69.4 ms (68.8-70.1) | 23 / 2 |
| `rg` 15.2.0 | 37.3 ms (35.3-38.0) | 37.5 ms (35.9-38.0) | 23 / 2 |
| `bgrep` 0.1.9 (CLI) | 34.5 ms (30.8-35.2) | 34.5 ms (33.7-35.3) | 23 / 2 |

- Against the session baseline (168.0 ms before any change) this is 4.4x; against the built-in
  fallback in the same run, 1.83x. It is now level with `rg` (37.8 vs 37.3 ms) and ~3 ms behind
  `bgrep` run directly, which is the child process plus JSON parsing.
- Tests: 48 pass (`blood test`); `blood check` ok; `blood lint` clean for the package's files.
  New: `parse_bgrep_json` on a recorded 6-line sample, malformed records skipped, `Grep.Bgrep` on a
  real `TempDir` file, a subdirectory search keeping root-relative paths, and a `std.Tape` test
  that arbitrary bytes never trap the parser.
- Known behaviour: a pattern refused by `regex` still answers `bad pattern <pattern>` (checked
  before the scan); a `bgrep` exit code 2 answers the child's stderr as the failure text.
  `bgrep` prints paths without line numbers in text mode and with `line_number` in `--json`; the
  tool's output format `${path}:${line}: ${text}` is unchanged.


## Update 2: bgrep only (decision)

`Grep.Builtin` and `builtin_scan` are deleted; `Grep.Bgrep` is the only implementation of
`service Grep` and a missing binary now fails with `bgrep not found: install it (brew install
anomalyco/tap/bgrep) or set BPI_GREP_BIN` instead of falling back. `GLOB_BINARY_PROBE` and
`has_nul` went with the byte scan. The three grep tests moved from `MemFs` to real `TempDir`
files (bgrep cannot see a virtual file system) and compare sorted rows, because bgrep's default
order is the walker's, not sorted; the other `Tools.Local` tests provide `Grep.Bgrep` with
`std.sys.Env.Empty` where they still use `MemFs`.

Measured after the change: `./bpi benchgrep --root /tmp/bpi-corpus -p TODO` 34-37 ms (23 hits),
`-p runTurn` 37 ms (2 hits); with `BPI_GREP_BIN=/nonexistent/bgrep` the tool answers
`bgrep not found: ...`. `blood test`: 48 pass, `blood check` ok, `blood lint` clean for the
package's files.
