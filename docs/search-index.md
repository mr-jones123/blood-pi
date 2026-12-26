# Warm workspace search (`bpi search`)

`SearchIndex` (`src/search_index.blood`) loads a directory tree once into memory so repeated
searches do not spawn a `bgrep` process or re-read files from disk.

## How it works

- **Build**: `SearchIndex.build(root)` walks `root` (skipping `.git`, `.blood`, `node_modules`,
  `target`), reads each UTF-8 text file with `std.sys.Fs.read_text`, and stores
  `IndexedFile { path, text, len, modified_ns, lines }` where `lines` is the byte offset of every
  line start (used to map a match offset to its 1-based line).
- **Search**: `SearchIndex.search(pattern)` compiles `regex.Matcher`, runs `regex.find_all` over
  the in-memory text, maps each match to its line, keeps one hit per line, and returns
  `Vec<GrepHit>` (same shape as `Grep.Bgrep`: path, 1-based line, line text).
- **Refresh**: `SearchIndex.refresh()` re-walks the tree and keeps files whose length and mtime
  are unchanged; changed or new files are re-read, deleted files are dropped. It returns how many
  files were reloaded.

## CLI

```sh
./bpi search --root DIR --pattern TODO                 # one search: build time + µs + hits
./bpi search --root DIR --pattern TODO --show-hits     # print path:line: text
./bpi search --root DIR --queries queries.txt --reps 3 # per-query median µs (measurement mode)
./bpi search --root DIR --queries queries.txt --reps 3 --refresh  # include refresh cost
./bpi search --root DIR --queries queries.txt --dump hits.txt     # all hits per query (@@ index blocks)
```

Output lines: `build N ms files=N`, then per query `<µs> us hits=<n> | <pattern>`; with
`--refresh` a final `refresh <µs> us total`.

## Measured result

Frozen workload: 516 files / 17 MB corpus, 20 queries, 3 interleaved rounds, quiet machine.

| Path | Median per query | 20-query sum |
|---|---|---|
| Baseline: `bpi benchgrep` (spawns `bgrep` per call) | 6.00 ms | 154 ms |
| Reference: `rg` spawn per call (pi's grep engine) | 9.74 ms | — |
| Warm index `SearchIndex.search` | **0.89 ms** | 20.6 ms |
| Warm index + `refresh` before each query | 2.36 ms | — |

- 6.7× faster per query (7.5× on the workload sum); build 17–18 ms warm, 85–91 ms cold.
- Refresh costs ~1.47 ms per pass (516 `lstat`), so refresh only when the tree may have changed.
- Peak RSS 46 MB for the indexed process vs 8.5 MB for one `benchgrep`.
- **Correctness:** all 20 hit sets identical to `bgrep`; refresh is unit-tested for edits,
  additions and removals.

Measurements and scripts: `/tmp/bpi-hill/` (`compare.py`, `harness.py`, `queries.txt`,
`reference_hits.json`, `compare.json`); decision log `decision.tsv`.

## Status

The index is a `SearchIndex` API plus the `bpi search` command; the agent's `grep` tool still
spawns `bgrep` per call. Wiring an indexed `Grep` layer (refresh at turn start) is the next step.
