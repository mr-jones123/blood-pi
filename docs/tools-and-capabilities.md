# Tools, images, capabilities, supervisor, budgets, C API

Everything added after the original harness: the richer `read` tool, image attachments, the
model-capability table, tool scoping, the process supervisor, budget tests and the C library.

## `read` tool: paging and images

`tool_read` (`src/tools.blood`) takes `path`, `offset` (1-based first line, default 0 = start) and
`limit` (max lines, default 0 = all). With offset/limit the selected lines are joined with `\n`
and a hint is appended when more remain: `[lines A-B of N; continue with offset X]`; an offset
past the end returns `offset N is past the end of <path> (M lines)`. The default (no paging)
is unchanged: UTF-8 text clipped to 6000 bytes.

**Images**: `tool_read` reads bytes with `std.sys.Fs.read` and sniffs magic bytes
(`image_mime_of`: PNG, JPEG, GIF, WebP, BMP). When the file is an image:

1. `image.normalize(bytes, image.Limits { max_width, max_height, max_base64_bytes })` from
   `pkg/image` runs it: images that fit come back `Unchanged`; larger ones are resized (3/4 steps,
   up to 32 attempts) and re-encoded as JPEG/PNG within budget. `DecodeError`, `Unsupported` and
   `SizeError` become readable tool errors.
2. The bytes are base64-encoded with `std.enc.base64_str` into a `data:` URL and returned as
   `ImagePart { mime, data_url }` on `ToolOutcome.images` (text: `image <mime>, N bytes`).
3. `Message.ToolResult` carries `images: Vec<ImagePart>` (default `[]`, serialized in sessions).
4. `request_json` (`src/openai.blood`) keeps the `role: tool` text message and appends a
   `role: user` message: `{"role":"user","content":[{"type":"image_url","image_url":{"url":"data:..."}}]}`.
   Without images the request JSON is unchanged.
5. Non-image binary still fails as `… is not UTF-8 text`.

Comparison against pi 1.11.0's `read` (offset/limit, 2000-line/50 KiB cap, images as attachments)
is in `docs/research/read-tool-compare-2026-12.md`.

## Model-capability table

`ModelCaps` + `caps_of(provider, model)` in `src/providers.blood`, sourced from pi's
`models-store.json` (`input`, `reasoning`, `contextWindow`, `maxTokens`,
`inputLimits.images.resize`):

- `deepseek/deepseek-flash`: images on, reasoning on, 1 000 000 context, 384 000 max output,
  image limits 2000×2000 / 4 718 592 base64 bytes / jpegQuality 80.
- anything else → `default_caps()`: text-only assumed, same image limits.

The caps reach `read` via `local_call_with(call, root, caps)`,
`Tools.LocalScoped(names, caps)` and `Tools.Console(repl, context_repl, names, caps)`; `main`
computes `caps_of(args.provider, ep.model)` and threads it through `run_with_tools`. The
`images` flag is recorded for a future warning when a text-only model is sent an image.

## Tool scope (`--tools`)

`--tools all`, `--tools none`, or a comma list (`--tools read,grep,find`). Unknown names are
rejected at CLI parse with exit 2. `tool_specs_selected(context_repl, names)` filters the menu
sent to the model; `Tools.LocalScoped` / `Tools.Console` refuse calls to tools outside the list
with `tool X is not enabled`. `repl` only runs with `--context repl`.

## Process supervisor (`src/supervisor.blood`)

- `LineLog`: byte-capped log that evicts the oldest bytes.
- `RunState`: pure running/stop/exit state with `request_stop`, `mark_finished`, `stop_requested`.
- `supervise(mut cmd, root, log_cap) -> SuperChild`: spawns in its own process group via
  `std.sys.SpawnOptions.piped()`.
- `drain_ready(mut s)`: non-blocking poll of ready stdout into the log.
- `stop(move s) -> SuperOutcome`: `IoChild.abort` kills the whole process group, reaps, marks
  `stopped: true`.
- `reap(move s) -> SuperOutcome`: drains remaining stdout into the log, waits, returns exit code
  and log.

Tests: real child capture (`printf hello`), log cap eviction, and stopping a `sleep 30` process
group in < 1.5 s. Not yet wired into the TUI's run cancellation.

## Resource budgets (`src/budget_tests.blood`)

`@budget`-enforced test wrappers; a violation traps and fails the test:

- `trim_ws`: `max_heap_allocs: 0, max_buffer_copies: 0`
- loop machine replay: `max_steps: 10_000, max_heap_allocs: 0`
- `decode_chunk_into` into a reused buffer: `max_heap_allocs: 4`

## C library (`src/capi.blood`)

```sh
blood build blood_pi --emit cdylib --emit-header /tmp/bpi.h -o /tmp/libbpi.dylib
```

Exports (symbols allowed by `Ffi { symbols: ["bpi_*"] }` in `package.blood`):

| Symbol | Signature |
|---|---|
| `bpi_capi_version` | `uint32_t bpi_capi_version(void)` → 1 |
| `bpi_tool_count` | `uint32_t bpi_tool_count(void)` → 7 |
| `bpi_trimmed_len` | `uint32_t bpi_trimmed_len(const uint8_t*, size_t)` |

Verified from Python ctypes: version 1, tool count 7, `bpi_trimmed_len("  hi  ")` = 2.

## Footer usage and session titles

`OpenAi`, `Anthropic` and `Codex` streams now normalize provider usage into `Usage { input, output,
cache_read, cache_write }`; `AssistantMessage` carries it and `run_agent` emits a `usage` event per
model response. `pricing_of(provider, model)` in `src/providers.blood` holds the known per-million
token rates. The TUI footer accumulates `↑input ↓output RcacheRead CHhit% $cost used/window` and
shows `model (thinking)`.

On a new `--session`, `run_once` asks the model for a short title from the first prompt and emits a
`title` event; the title is stored in `<session>.title` and loaded when the TUI or a later run reopens
that session.
