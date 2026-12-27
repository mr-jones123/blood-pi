# bpi

A coding agent written in Blood 0.0.21: one native binary, one OpenAI-compatible model endpoint
(ollama, deepseek), seven tools plus a persistent Python interpreter, JSONL events on stdout,
JSONL sessions on disk, and a red TUI. Package `blood_pi` (entry `blood_pi.main`), built by
`blood build blood_pi.main -o ./bpi`.

Beyond the original harness it now has: a warm in-process search index (`bpi search`), a `read`
tool with line paging and image attachments resized via `pkg/image`, a model-capability table,
tool scoping (`--tools list`), a process supervisor, `@budget` regression tests, C-ABI exports,
and `bpi login` (OAuth PKCE for Anthropic Claude and OpenAI Codex).

Docs for the new pieces:

- `docs/search-index.md` — `bpi search` warm workspace index and its measurements
- `docs/tools-and-capabilities.md` — read paging/images, model caps, tool scope, supervisor, budgets, C API
- `docs/login.md` — `bpi login` OAuth flows and what is still missing
- `docs/sandbox-and-audits.md` — kernel Seatbelt sandbox, sandboxed subagents and audit commands
- `docs/research/read-tool-compare-2026-12.md` — pi vs bpi `read` comparison

## Quick start

```sh
export PATH="$HOME/.blood/bin:$PATH"
cd blood-pi
blood check && blood test
blood build blood_pi.main -o ./bpi

# one prompt, events as JSON lines on stdout (default provider: ollama)
./bpi run -p "create hello.blood that prints hi, run it, report the output" --root /tmp/work

# DeepSeek: key from DEEPSEEK_API_KEY (or --api-key)
./bpi run --provider deepseek -p "say hi in five words"
./bpi run --provider deepseek --model deepseek-v4-pro -p "say hi in five words"

bpi providers                     # the provider table

# Check for or install the latest GitHub release (verifies SHA-256 first)
bpi update --check
bpi update

# Interactive chat (also the default: bare `bpi` opens the TUI)
bpi
bpi tui
bpi tui --demo
bpi tui --style 2 --provider deepseek

# a session you can continue
./bpi run --session s.jsonl -p "first"
./bpi run --session s.jsonl -p "follow up"

# keep big tool results out of the transcript: they become blob_N in the interpreter
./bpi run --context repl -p "read big.txt and summarise its first 40 lines"

# time the grep tool against a directory
./bpi benchgrep --root /tmp/bpi-corpus -p TODO     # prints e.g. "34 ms hits=23"

# warm in-process search (see docs/search-index.md)
./bpi search --root /tmp/bpi-corpus --pattern TODO

# restrict tools to an allowlist
./bpi run --tools read,grep,find -p "find the retry helper"

# Onboarding: choose a default provider/model (saved to ~/.config/bpi/config.json)
./bpi setup

# OAuth login (see docs/login.md)
./bpi login --provider anthropic
./bpi login --provider openai-codex

# Sandboxed audit subagents (see docs/sandbox-and-audits.md)
./bpi review --root ./project
./bpi security-audit --root ./project --out security.md
./bpi test-audit --projects /Users/xy/Programming/Self-Projects
```

`--provider` chooses the endpoint (`ollama` by default, or `deepseek`, `openrouter`, `glm`,
`anthropic`, `openai-codex`; `bpi providers` prints the table). `--base-url`, `--model` and `--api-key` override the provider's values when non-empty.
In the TUI, type `/` for commands or `@` at the start of a word to find a project file.
Use the arrow keys to select a match, `Tab` to insert it, or `Esc` to close the list.
Selecting a file inserts its relative path into your draft; it does not send the prompt or attach the file contents.
Use `/settings` or `Ctrl-G` to change the model and thinking effort for the current session.
`Enter` applies settings changes; `Esc` cancels them.

`bpi setup` stores a default provider and model; `run` and `tui` use them, explicit flags win, and
Ollama remains the fallback. `--base-url` can point OAuth providers at a local fixture/proxy:

| Provider | Base URL | Default model | Key |
|---|---|---|---|
| `ollama` | `http://localhost:11434/v1` | `hf.co/the-Xy/makora-dreamer-1.7b-GGUF:Q8_0` | none |
| `deepseek` | `https://api.deepseek.com` | `deepseek-flash` (also `deepseek-v4-pro`) | `DEEPSEEK_API_KEY` |
| `openrouter` | `https://openrouter.ai/api/v1` | `openrouter/auto` (also `z-ai/glm-5.4`, `deepseek/deepseek-v4.1-flash`) | `OPENROUTER_API_KEY` |
| `glm` | `https://api.z.ai/api/paas/v4` | `glm-5.4` (also `glm-5.3`, `glm-5.3-flashx`) | `ZAI_API_KEY` |
| `anthropic` | `https://api.anthropic.com` | `claude-sonnet-5` | `bpi login --provider anthropic` |
| `openai-codex` | `https://chatgpt.com/backend-api` | `gpt-6.1-sol` | `bpi login --provider openai-codex` |

Other defaults: `--max-turns 8`, `--root .`, `--tools all`, `--context full`. `--tools` takes
`all`, `none`, or a comma list (`read,write,edit,bash,grep,find,repl`); allowed tools are the
only ones in the model's menu and the tool host refuses any other call. A missing key or an unknown provider exits 2 with a message naming what to set.

`grep` needs `bgrep` 0.1.9 on `PATH` (`~/.local/bin/bgrep` here; `brew install
anomalyco/tap/bgrep`) or `BPI_GREP_BIN=/path/to/bgrep`. It is the only grep backend; a missing
binary fails the call with a message saying so.

## Install and release

Prebuilt binaries are published to GitHub Releases by `.github/workflows/release.yml` (macOS
arm64, Linux x86-64, Linux arm64): install with `scripts/install.sh` or download an archive and
verify its `.sha256` — see `docs/releasing.md`. Pushing a `v*` tag builds, runs `blood check` +
`blood test` and creates the release.

```sh
BPI_REPO=mr-jones123/blood-pi sh scripts/install.sh
```

## How it works

```mermaid
flowchart LR
  P[prompt] --> L[loop]
  L --> M[model stream]
  M -- text --> E[JSONL events]
  M -- tool calls --> T[tools]
  T --> L
  T -. repl tool .-> R[python interpreter]
  R -- llm_query --> M
```

1. `main` parses `bpi run` flags, provides services, loads the session and appends the prompt.
2. The loop sends the transcript and tool menu to `Llm` (OpenAI-compatible `/chat/completions`,
   `stream: true`), which reads SSE through `Transport` and folds deltas into one
   `AssistantMessage` (text + tool calls).
3. Each tool call runs in `--root` through `Tools`, its result capped at 8000 bytes enters the
   transcript, and the loop asks again until the model answers with no tool call or
   `--max-turns` is reached.
4. Every step is one JSON line on stdout; `--session` rewrites the transcript as JSONL after
   the run.

### Events (stdout, one JSON object per line)

```json
{"type":"text","delta":"Hi"}
{"type":"reasoning","delta":"We need"}          <- DeepSeek reasoning_content, streamed only
{"type":"tool_call","id":"c1","name":"read","args":"{\"path\":\"a.txt\"}"}
{"type":"tool_result","id":"c1","name":"read","text":"...","ok":true}
{"type":"error","message":"bpi: endpoint answered 500: ..."}
{"type":"done","turns":2,"text":"final answer","stop":"done"}
```

`stop` is `done` or `max_turns`.

### Session file (JSONL, one message per line)

A message is tagged by `role`: `system`, `user`, `assistant` (`text`, `tool_calls`),
`tool_result` (`call_id`, `name`, `text`).

### Tools

| Tool | Arguments | Notes |
|---|---|---|
| `read` | `path`, `offset`, `limit` | UTF-8 text (clipped to 6000 bytes) or an image (png/jpeg/gif/webp/bmp) normalized via `pkg/image` to ≤2000×2000 / 5 MiB and attached as a data URL |
| `write` | `path`, `text` | creates or replaces |
| `edit` | `path`, `old`, `new` | replaces every occurrence; `old` must exist |
| `bash` | `command`, `timeout_ms` (default 30000) | `bash -c` in `--root`; reports exit code, stdout, stderr; non-zero exit is `ok:false` |
| `grep` | `pattern`, `path` (subdir) | `bgrep --no-config --json`, 100 hits, 6000 bytes; output `path:line: text` |
| `find` | `contains` | files under `--root` whose relative path contains the string, sorted, capped at 200 |
| `repl` | `code` | only with `--context repl`: Python in a persistent interpreter, `print` captured; `llm(prompt)` asks the model (4 sub-calls per session) |

Tool paths are relative to `--root` (absolute paths pass through). Tool calls run one at a time.

### Context mode `repl`

With `--context repl` a `python3` child stays alive for the run. `llm(prompt)` inside Python
writes a control frame on stdout, the harness answers it with one recursive model call (no
tools), and the interpreter keeps its namespace between calls. A tool result over 2000 bytes is
stored as `blob_N` in that namespace and the transcript gets the handle text instead.

## Files

| File | Holds |
|---|---|
| `package.blood` | name `blood_pi`, entry `blood_pi.main`, `toolchain: "0.0.21"`, deps `http`, `http.tls`, `regex`, `tui`, `image`, `ffi: Ffi { symbols: ["bpi_*"] }`, grants, `test_deps: verify` |
| `src/main.blood` | `Command { Run, Benchgrep, Search, Login, Setup, Review, SecurityAudit, TestAudit, Providers, Update, Tui }` CLI, service wiring, `run_cmd`, `run_oauth_provider`, `run_with_tools`, `run_once`, `setup_cmd`, `update_cmd`, `spawn_repl`, `bench_grep`, `search_cmd` |
| `src/llm.blood` | `ToolCall`, `AssistantMessage`, `Message` (with `ImagePart` on tool results), `ToolSpec`, `ChatRequest`, `LlmError`, `service Llm` |
| `src/openai.blood` | SSE chunk decoder (`decode_chunk_into`, `Assembler`), request JSON (image parts as a follow-up `user` message), layer `Llm.OpenAi` |
| `src/transport.blood` | `service Transport`; `Transport.Live` (`pkg/http` stream, cancel token), `Replay`, `Refuse`; sends `Authorization` only when a key is set |
| `src/update.blood` | `parse_version`/`is_newer`, release JSON asset parsing, SHA-256 verification, atomic executable replacement for `bpi update` |
| `src/providers.blood` | `Provider` table (`ollama`, `deepseek`, `openrouter`, `glm`, `anthropic`, `openai-codex`), `models_for`, `provider_named`, `resolve_endpoint`, `provider_lines`, `ModelCaps` + `caps_of`/`default_caps` (capability table) |
| `src/anthropic.blood` | Anthropic Messages request JSON, SSE events, layer `Llm.Anthropic` (OAuth Bearer + `anthropic-beta: oauth-2025-04-20`) |
| `src/codex.blood` | Codex Responses request JSON, SSE events, layer `Llm.Codex` (ChatGPT account header, client version, routing hint) |
| `src/config.blood` | `BpiConfig`, `load_config`/`save_config`, `effective_choice`, `config_path` |
| `src/tui_app.blood` | the TUI: `Palette` (three red styles), `TuiState`/`TuiMsg`, `tui_apply`, `tui_key`, `tui_event`, worker that spawns `bpi run`, `draw_tui`, `run_tui` |
| `src/agent.blood` | the turn loop `run_agent`, `Event` emission, result cap |
| `src/loop_model.blood` | `pkg/verify` `Model` of the loop protocol (used by its test) |
| `src/tools.blood` | `service Tools`, `local_call` / `local_call_with`, the six tools (read with paging + image normalisation), `image_mime_of`, `tool_selection`, `tool_specs_selected`, `Tools.LocalScoped(names, caps)` |
| `src/grep.blood` | `service Grep`, `Grep.Bgrep` (bgrep child), `parse_bgrep_json` |
| `src/search_index.blood` | `SearchIndex` warm in-process index: `build`, `search`, `refresh`; `bpi search` |
| `src/supervisor.blood` | process supervisor: `LineLog`, `RunState`, `supervise`, `drain_ready`, `stop`, `reap` |
| `src/sandbox.blood` | kernel Seatbelt policy/profile, sandboxed bash/Python commands, child environment snapshots |
| `src/subagent.blood` | disposable worktree preparation, project scanning, sandboxed audit subagent runner |
| `src/capi.blood` | `@export` C-ABI functions (`bpi_capi_version`, `bpi_tool_count`, `bpi_trimmed_len`) |
| `src/oauth.blood` | `bpi login` OAuth: provider table, PKCE S256, authorize URL, loopback callback + state check, paste fallback, token bodies/parsing, 0600 token store, refresh/`ensure_access` |
| `src/events.blood` | `Event` enum, `event_line` |
| `src/session.blood` | `load_session`, `save_session`, title sidecar `load_session_title`/`save_session_title` |
| `src/title.blood` | model-generated session titles: `title_prompt`, `clean_session_title`, `generate_session_title` |
| `src/repl.blood` | `Repl` (python child, frames, `llm()`), `Lines` reader, layer `Tools.Console(repl, context_repl, names, caps)` |
| `src/*_tests.blood` | tests beside the code they cover; `src/main_tests.blood` tests the CLI parse |
| `docs/research/` | measurements and deviations (links below) |

Everything is one Blood namespace, `blood_pi`; no file imports, names resolve by package.

## Warm search index (`bpi search`)

`bpi search --root DIR --pattern PAT` loads the directory's text files once into an
in-memory `SearchIndex` (text + line offsets) and answers searches in-process instead of
spawning `bgrep` per call. `--queries FILE --reps N [--refresh]` measures a query workload;
`--dump FILE` writes every query's hits. `SearchIndex.refresh` reloads only files whose
length or mtime changed, and adds new or drops deleted ones; call it when the tree may have
changed (a full pass costs ~1.5 ms on the 516-file corpus).

Measured on a frozen 516-file / 17 MB corpus and 20 queries, 3 interleaved rounds:
bgrep-spawn median 6.00 ms/query (sum 154 ms) vs index 0.89 ms (sum 20.6 ms) — 6.7x;
build 17 ms warm, 91 ms cold; query + refresh 2.36 ms (2.5x); peak RSS 46 MB vs 8.5 MB.
All 20 hit sets matched `bgrep` exactly, and refresh picks up edits, additions and removals.

### Tool scope

`--tools` accepts `all`, `none`, or a comma list (`--tools read,grep,find`). The menu sent to the
model lists only the allowed tools, and the tool host refuses any other call
(`tool X is not enabled`); `repl` only runs with `--context repl`.

### OAuth login and native providers (`bpi login`, `bpi setup`)

`bpi login --provider anthropic` (Claude Pro/Max) or `--provider openai-codex` (ChatGPT) runs the
browser OAuth code flow copied from oh-my-pi's provider rules: PKCE S256 (`std.crypto.sha256` +
base64url), a random state, the provider's authorize URL, and a loopback listener bound before
the browser opens (`localhost:54545/callback` for Anthropic, `localhost:1455/auth/callback` for
Codex). The callback path and state are matched exactly; missing or mismatched state returns 400
and the login keeps waiting. If the listener cannot bind or the browser redirect does not arrive
within three minutes, you can paste the full redirect URL (state still required). The token
request is JSON for Anthropic and form-encoded for Codex; the response is parsed
(access/refresh/expires, Anthropic `account`, Codex `id_token` JWT claims) and saved as
`$HOME/.config/bpi/auth/<provider>.json` with mode 0600.

`ensure_access` refreshes tokens within five minutes of expiry (Anthropic JSON refresh to
`platform.claude.com` with the Claude Code scope set; Codex form refresh with
`refresh_reason=proactive_expiry`), preserving fields the refresh response omits and falling
back to the stored access token when refresh fails. `bpi run --provider anthropic|openai-codex`
and `bpi tui` call the native `Llm.Anthropic` / `Llm.Codex` layers with those tokens. `bpi setup`
picks a default provider and model, offers login when that provider needs it, and writes
`~/.config/bpi/config.json`; `run`/`tui` honor saved defaults while explicit flags win.

Local fixtures verify request serialization, SSE parsing, tool calls, error paths, setup config,
and authenticated `run` requests for both adapters against a local HTTP endpoint. Live
verification is separate: see `docs/login.md` for what has and has not been checked with real
accounts.

### Model capabilities

`caps_of(provider, model)` in `src/providers.blood` is a small model-capability table (vision,
reasoning, context window, max output, image resize limits), sourced from pi's
`models-store.json`: `deepseek-flash` has images, reasoning, 1 000 000 context, 384 000 max
output, 2000×2000 / 4 718 592 base64-byte image limits. Unknown models get `default_caps()`
(text-only, same image limits). `read` passes these limits to `image.normalize` via
`local_call_with` / `Tools.LocalScoped(names, caps)`.

### Process supervisor

`src/supervisor.blood` runs one child in its own process group with a byte-capped log:
`supervise`, `drain_ready` (non-blocking poll), `stop` (aborts the whole group, reaps, returns
promptly) and `reap` (waits, returns exit code and log). Tests cover real child capture, log
eviction, and stopping a `sleep 30`.

### Resource budgets

`src/budget_tests.blood` wraps hot helpers in `@budget(...)`: `trim_ws` must allocate and copy
nothing, the loop machine replay must stay inside 10,000 steps and zero allocations, and
`decode_chunk_into` into a reused buffer must stay within 4 allocations. A violation traps and
fails the test.

### C library

`blood build blood_pi --emit cdylib --emit-header /tmp/bpi.h -o /tmp/libbpi.dylib` exports
`bpi_capi_version`, `bpi_tool_count` and `bpi_trimmed_len` (`src/capi.blood`); loaded with Python
ctypes it returned version 1, 7 tools, and trimmed length 2 for `"  hi  "`.

## Tests and checks

```sh
blood test                      # 99 tests
blood test -k arbitrary --fuzz 2s   # fuzzed decoder/parser properties
blood check
blood lint                      # no findings in this package's files
blood bench -k decode           # bench_decode_chunk, ~190 ns/iter, 0 allocs
./bpi benchgrep --root /tmp/bpi-corpus -p TODO
```

Tests run without sockets, without a model and without bgrep where they do not need them:
`Transport.Replay`/`Refuse` feed recorded or synthetic SSE, `Llm.Scripted` replays fixed
answers, `std.sys.MemFs` backs filesystem tools, `std.tasks.Tasks.Deterministic` drives
timeouts. Grep tests use real temp directories because `bgrep` reads the real filesystem.

## Sandbox and audit commands (see docs/sandbox-and-audits.md)

`bpi review`, `bpi security-audit` and `bpi test-audit` (and the TUI slash commands `/review`,
`/security-audit`, `/test-audit`) run parallel `bpi run` subagents, each in its own disposable
git worktree (or a read-only policy outside git) with one sandbox policy per subagent. Each target's shell commands
run through `/usr/bin/sandbox-exec` with writes restricted to the worktree/temp/git metadata and network denied; the
original project is untouched and worktrees are cleaned up after the run. `--projects DIR` audits every main git
project directly under `DIR`, e.g. `/Users/xy/Programming/Self-Projects`. The same sandbox wraps the `bash` tool and
Python REPL for normal `bpi run`/TUI execution. See `docs/sandbox-and-audits.md`.

## Limits and known gaps

- **Sequential tools, no per-tool timeout wrapper, no SIGINT cancel.** `with_timeout` and a
  watcher `fork` both fail with `worker_violation`: a worker reaches the `Tools` layer, and
  `Tools.Console` (the `repl` host) holds a linear interpreter in a `Mutex` that is not
  `Portable + Shareable`. `bash` enforces its own `timeout_ms`; the cancel token is wired into
  `Transport.Live` but nothing cancels it yet.
- **https** is exercised against `https://api.deepseek.com` through `http.tls.Live` (streaming,
  tool calls, reasoning deltas). Blood's TLS is pre-alpha and unaudited; live Anthropic inference
  has not been completed from this checkout, and a live Codex request authenticated but hit the
  account's usage limit (`429 usage_limit_reached`). Native adapters are covered by local
  fixtures — see `docs/login.md`.
- **OAuth login (`bpi login`)** supports Anthropic and Codex browser flows with a loopback
  callback, exact state validation, paste fallback, refresh, and stored-credential inference.
  Device-code flow and Antigravity (`agy`) delegation are still missing, and a full interactive
  browser login has not been completed with a real account in this environment. Credential
  directory permissions are the process umask; the token file itself is chmod 0600.
- **Images**: `read` attaches one image per call resized via `pkg/image` by `caps_of`; only
  `deepseek-flash` has a known row (the `images` flag is not yet used to warn on text-only models).
- **Search index**: `bpi search` exists and is 6.7x faster than spawning `bgrep`, but the agent's
  `grep` tool still spawns `bgrep`; wiring an indexed `Grep` layer is next.
- **Process supervisor** is a module with tests; the TUI's turn cancellation does not use it yet.
- **`grep` is `bgrep` only** (100 hits, 6000 bytes, no `-i`/`-F`/glob flags yet).
- **`--context repl` blob handles** are unit-tested (`blob_1` set and read back); no live run
  has crossed the 2000-byte threshold yet. `llm()` sub-calls get no tools and no further repl.
- **Not checked:** Windows, WASM, a head-to-head against pi on the same model, multi-GB trees,
  cold page caches.
- The default provider is ollama with a local 1.7B GGUF when no `bpi setup` config exists;
  `reasoning` deltas are streamed but never stored in the transcript or session.

## Research notes

- `docs/research/bpi-first-runs-2026-12.md` — first runs, test numbers, deviations forced by
  Blood 0.0.19 and what 0.0.21 changed.
- `docs/research/grep-perf-2026-12.md` — grep: own byte scan, 2x rewrite, `bgrep` adoption and
  the interleaved numbers against `rg` and `bgrep`.
- `docs/research/read-tool-compare-2026-12.md` — pi 1.11.0 vs bpi `read` (paging, truncation, images).
- `docs/search-index.md`, `docs/tools-and-capabilities.md`, `docs/login.md` — the new features above.


## TUI (`bpi`, `bpi tui`)

Bare `bpi` (no arguments) opens the TUI; `bpi tui` is the explicit subcommand. `--help`,
`--version` and all other subcommands behave as before. The editor and transcript support
Pi-style editing: **Ctrl-U** deletes to line start, **Ctrl-K** to line end, **Ctrl-A/Ctrl-E**,
**Home/End**, **Delete**, and bracketed **paste** (sanitized and inserted at the caret).
**Mouse drag** selects transcript text, highlights it, and copies on release (OSC 52 plus
`pbcopy` when available); **Alt-C**, **Ctrl-Shift-C** and **Super-C** copy the active selection,
**Ctrl-C** copies it instead of quitting, and **Esc** clears it. The mouse wheel scrolls the
transcript. `bpi tui` puts a scrollable conversation above the editor. The footer shows the
workspace, status, model and thinking level. `--demo` previews a three-turn coding session.
Prompts and model turns are grouped in borderless, shaded blocks. Each model turn gets
an accent from a repeating six-color palette. Write and edit calls
show the proposed code, with the tool result below it. The TUI asks `bpi run` for
`--turn-events` so multiple tools in one model response share a color. Without that flag
the headless JSONL format is unchanged.

Flags: `--provider`, `--model`, `--base-url`, `--api-key`, `--root`, `--tools`, `--context`,
`--max-turns`, `--session` (default `/tmp/bpi-tui-<pid>.jsonl`), `-s/--style`, `--demo`.

Run `./bpi tui` for the welcome screen. Type a prompt or press `→` on an empty line to
insert the suggested prompt for editing. `--demo` opens directly on a sample conversation.
`Tab` cycles the red palettes (`--style 1` Ember, `2` Crimson, `3` Wine).

Press **Ctrl-G** to open setup. Use **↑/↓** or **Tab** to switch fields and **←/→**
to cycle models or thinking levels. Suggestions are examples, not a list of installed models.
On Model, **Ctrl-U** clears the name so you can type an exact ID for your current provider.
**Enter** applies to future prompts in this TUI session; **Esc** cancels. The footer
shows the working folder, model and thinking level. `auto` leaves reasoning to the provider;
`low`, `medium` and `high` send `reasoning_effort` (requires model support). Headless runs
accept the same levels via `bpi run --thinking`.

**Enter** sends the prompt. **Shift+Enter** or **Ctrl+J** adds a line on terminals that report
those keys separately from Enter. **↑/↓** move between prompt lines or browse sent prompts at
the boundaries; moving past the newest entry restores your draft. Use **PgUp/PgDn** or the wheel
to scroll the transcript. **Ctrl-C** quits when there is no active selection. Type `/review`, `/security-audit` or `/test-audit`
in the editor to launch sandboxed audit subagents from the TUI: each defaults to the current folder,
or takes a path (`/review ./project`) or audit flags (`/security-audit --projects ../`), and streams
its report into the transcript.

How it runs: the TUI process never calls the model itself. A worker task takes prompts from a
channel and spawns `bpi run --session <file> ... -p <prompt>` (the same binary, through
`std.sys.Process.self_path()`), reads its JSONL event lines, and sends `TuiMsg` values to the UI
over a channel plus a terminal wake. Everything about providers, tools, `--context repl` and
sessions is therefore the `bpi run` behaviour; the TUI only draws. `tui` comes from `pkg/tui` +
`pkg/terminal` (the manifest has `ffi: Ffi { symbols: ["bpi_*"] }`, the `tui` dep and its grant).

Draw tests use `tui.TestApp` headless (`src/tui_app_tests.blood`): all three palettes render,
turn colors follow model boundaries, deltas coalesce, keys edit/submit/quit, and event lines map
to messages.
