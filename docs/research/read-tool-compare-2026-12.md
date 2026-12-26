# read tool: pi 1.11.0 vs bpi (2026-12)

Comparison of the `read` tool definitions read from the installed pi bundle
(`@earendil-works/pi-coding-agent/dist/bundle/chunks/chunk-MQWENWES.js`, `createReadToolDefinition`)
and bpi's `src/tools.blood` (`tool_read`).

| aspect | pi 1.11.0 | bpi before | bpi now |
|---|---|---|---|
| parameters | `path`, `offset` (1-based first line), `limit` (line count) | `path` | `path`, `offset`, `limit` |
| paging hint | description tells the model to continue with `offset` | none | trailing `[lines A-B of N; continue with offset X]` |
| truncation | 2000 lines or 50 KiB, whichever first | 6000-byte clip of the whole file | same 6000-byte clip on the chosen slice |
| content | text + images (jpg/png/gif/webp/bmp) as attachments | UTF-8 text | UTF-8 text or an image (png/jpeg/gif/webp/bmp ≤5 MB) as a base64 data URL attachment |
| missing file | lookup error | `could not read <path>` | `could not read <path>` |
| bad offset | clamps/selects empty | — | `offset N is past the end of <path> (M lines)` |
| default output | raw selected text | raw text clipped | raw text clipped (unchanged when no offset/limit) |

## What changed in bpi

`ReadArgs` gained `offset` and `limit` (both default 0 = current behaviour): `offset` is 1-based,
`limit` is max lines; lines are joined with `\n` and a continuation hint is appended when more
lines remain. The tool description advertises both parameters.
Test: `test "read pages through a file with offset and limit"` in `src/tools_tests.blood`
(offset 2 limit 2 → `two\nthree\n[lines 2-3 of 4; continue with offset 4]`, offset 4 → `four`,
offset 9 → `offset 9 is past the end ...`).

## Images (added after the first comparison)

`tool_read` sniffs magic bytes (PNG, JPEG, GIF, WebP, BMP), base64-encodes the file with
`std.enc.base64_str` into a `data:` URL, and returns it as an `ImagePart` on `ToolOutcome`
(the text says `image image/png, N bytes`). The agent loop carries it on
`Message.ToolResult.images`; `request_json` keeps the tool message text and appends a
following `role: user` message whose content is `[{"type":"image_url","image_url":{"url":"data:..."}}]`.
Images over 5 MB are refused; the default (no images) request JSON is unchanged.

## Still different

- pi resizes images to model input limits before attaching; bpi attaches the bytes as-is
  (`pkg/image` could resize later).
- pi's 2000-line/50 KiB cap versus bpi's 6000-byte `MAX_OUT` clip (bpi's tool output budget is
  smaller; the clip applies after paging).
