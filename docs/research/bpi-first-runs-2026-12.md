# bpi: first runs of a headless coding-agent harness in Blood (2026-12)

bpi is a headless pi-shaped coding agent written in Blood 0.0.19: one binary, an OpenAI-compatible
SSE client, a turn loop, six tools, JSONL events and sessions, and an optional persistent Python
interpreter for context management. On this machine it completes three live tasks against a local
1.7B model through ollama, and its 41 tests pass with no sockets and no model. It is not a port of
pi and does not talk to hosted providers yet: TLS is wired but no https endpoint was exercised.

## What ran

- Host: Apple M4, macOS 27.0.1. Compiler: `blood 0.0.19 (#54f5e63e)`.
- Endpoint: ollama at `http://localhost:11434/v1` (cleartext, `allow_http: true`,
  `allow_private_ips: true` in `StreamConfig`).
- Model: `hf.co/the-Xy/makora-dreamer-1.7b-GGUF:Q8_0`. The model pi's `~/.pi/agent/models.json`
  names for ollama (`qwen3.5-9b-64k:latest`) is not installed here, which is why no head-to-head
  against pi 1.11.0 is reported.
- Build and checks: `blood build blood_pi.main -o ./bpi`, `blood check`, `blood test`,
  `blood lint`, `blood bench -k decode`, `blood test -k arbitrary --fuzz 2s`.
- Live runs (from `/Users/xy/Programming/Self-Projects/blood-pi`):

```
./bpi run --tools none -p 'say hi in five words'
./bpi run --root /tmp/bpi-e2e2 --max-turns 8 -p 'create a file hello.blood that prints hi, then run it and tell me what it printed'
./bpi run --context repl --root /tmp/bpi-e2e2 --max-turns 6 -p 'Use the repl tool and run this python: print(llm("Name one color in one word")) then tell me what it returned.'
```

## Findings

- `blood test`: 41 pass, 0 fail (`openai_tests`, `provider_tests`, `agent_tests`, `tools_tests`,
  `repl_tests`, `loop_model_tests`).
- `blood check`: `ok: check`. `blood lint`: no findings in the project's files; only advice from the
  vendored `tls` package remains.
- Decoder cost: `bench_decode_chunk` 193.6 ns/iter median, 198.7 ns/iter p95, 1.8 MiB RSS; a second
  run gave 214.5 ns and one run under load gave 954.9 ns. Heap allocations per chunk: 0, shown two
  ways: a `@budget(max_heap_allocs: 0)` wrapper over `decode_chunk_into`, and 100 decodes in a row
  with `std.perf.heap_allocs()` unchanged.
- Fuzz: 25,244 cases of `blood test -k arbitrary --fuzz 2s`, no trap (the decoder fails `std.json.Bad`
  and succeeds on some inputs, never crashes).
- Loop model (`src/loop_model_tests.blood`): `verify.spec<LoopModel, ...>.try_explore` -> `Proved`
  (invariants: never waiting for tools with none pending, never finished with pending tools, never
  past `max_turns`); a variant that decrements pending by two is `Violated` on
  `awaiting-tools-with-none-pending`.

| Run | Turns | Tool calls | Wall | Outcome |
|---|---|---|---|---|
| A `say hi in five words` | 1 | 0 | 7 s | `Hello! How are you doing?` |
| B create and run `hello.blood` | 3 | 2 (write, bash) | 27 s | file written, `hi` printed, reported |
| C `--context repl` with `llm()` | 2 | 1 (repl) | 8 s | sub-call answered `Red`, reported |

Run A includes process start and the model's cold load in ollama; the two 7-8 s runs are dominated
by that, not by harness work (the decoder path is ~0.2 us per SSE chunk).

## What was not checked

- pi 1.11.0 on the same three tasks: needs the same model in `~/.pi/agent/models.json` and pulled in
  ollama. Not done.
- `--context repl` blob handles end to end with a model: unit tests cover `Repl.define_blob` and
  reading `blob_1`; no live run produced a result over `BLOB_THRESHOLD` (2000 bytes) and read it back.
- https providers: `http.tls.Live` is provided, but only cleartext localhost was exercised.
- Windows, WASM target, and the parallel-tool and signal-watcher paths (see the deviations below).

## Deviations from the approved plan

- **CLI subcommand enum**: `@derive(cli.Command)` on an enum with a payload variant failed in 0.0.19
  with `[expand] rejected derive_attr: generator ... encode: malformed` (`Command_for_Command`), so
  the CLI was one `@derive(cli.Command)` struct with a positional `command`. **Fixed in 0.0.21**; the
  CLI is now `enum Command { Run(RunArgs), Benchgrep(BenchArgs) }` (`src/main.blood`), `bpi <COMMAND>`
  with a usage error on a bare `bpi`, and four parse tests in `main_tests.blood`.
- **`walk` dependency dropped**: `pkg/walk` was replaced by a 25-line `list_files` walker over
  `std.sys.Fs.list`, which also removed `ffi: Ffi {}` from `package.blood` (6 deps instead of 7).
- **No `with_timeout` around tool calls**: `with_timeout` runs the body on a worker, and a scope with a
  fork requires every service reached in it to be shareable. `Tools.Console` holds a linear
  interpreter inside a `Mutex`, which is not `Shareable`, so the wrapper was removed
  (`worker_violation`). `bash` keeps its own `std.sys.timeout` (`timeout_ms`, default 30000).
- **No SIGINT watcher in the final binary**: a watcher fork cancelling a `CancelSource` token was
  built and verified by hand (SIGINT produced
  `{"type":"error","message":"bpi: transport failed: POST ... cancelled"}` and exit), but it lives in
  the same `scope` as the tool host and hits the same `worker_violation` once `Tools.Console` is in
  scope. The cancel token is still threaded into `Transport.Live` (`open_with_cancel`,
  `for_each_sse_with_cancel`); Ctrl-C now terminates the process by default.
- **Parallel tool calls not implemented**: tool calls run sequentially. `par_map` over calls needs a
  shareable `Tools` service; the same blocker as above.

## Evidence

| Change | Evidence | Impact |
|---|---|---|
| SSE decoder is allocation-free per chunk | `src/openai_tests.blood` `@budget(max_heap_allocs: 0)` and the 100-chunk loop | the streaming path allocates only the transcript |
| Streams survive arbitrary byte splits | `src/provider_tests.blood` "any split of an SSE fixture decodes to the same message" (8 seeds) | no dependency on chunk boundaries |
| Interpreter keeps state and can call `llm()` | `src/repl_tests.blood` 6 tests | the RLM half works |
| Loop protocol holds | `src/loop_model_tests.blood` `Proved` / `Violated` | the turn machine is checked, not just tested |

## Next, with cost in days

- Provider breadth (Anthropic Messages, OpenAI responses): 1-2 days each; one SSE decoder already
  handles the OpenAI shape.
- `--context repl` blob end-to-end run and a comparison against plain truncation on a 3-file task:
  1 day.
- Shareable tool host (interpreter behind a `Shared`), which unlocks `with_timeout` per tool call, the
  SIGINT watcher and parallel tool calls: 1-2 days, blocked on making the interpreter host
  `Portable + Shareable`.
- pi head-to-head: minutes once the model is pulled and added to pi's `models.json`.


## Toolchain 0.0.21 (2026-12-24)

`package.blood` pins `toolchain: "0.0.21"` and `package.lock` re-pins the 7 packages from
`refs/tags/v0.0.19` (2d107f1) to `refs/tags/v0.0.21` (37743b7). With 0.0.21: `blood check` ok,
`blood test` 52 pass (48 + 4 CLI parse tests), `blood lint` 0 findings in the package's files,
`blood build` ok, `blood bench -k decode` 186.5 ns/iter (0.0.19: 193.6), `./bpi benchgrep
--root /tmp/bpi-corpus -p TODO` 33 ms 23 hits (unchanged), live ollama run works.

The two blockers recorded above: the `cli.Command` enum derive is fixed; `with_timeout` around
`Tools.call` with `Tools.Console` provided still fails with the same `worker_violation`
(checked by patching a copy at `/tmp/bpi-021`), so `with_timeout`, the SIGINT watcher and
parallel tool calls stay out.
