# Releasing and installing `bpi`

`bpi` ships as prebuilt binaries attached to GitHub Releases (`.github/workflows/release.yml`).
There is no central Blood registry involved — version is the Git tag, assets are per-host archives.

## Cutting a release

```sh
git tag v0.1.0
git push origin v0.1.0
```

Pushing a `v*` tag runs the **release** workflow (`workflow_dispatch` also builds without
publishing). It is a matrix over:

| Runner | Target triple | Archive |
|---|---|---|
| `macos-14` | `aarch64-apple-darwin` | `bpi-darwin-arm64.tar.gz` |
| `ubuntu-22.04` | `x86_64-unknown-linux-gnu` | `bpi-linux-x86_64.tar.gz` |
| `ubuntu-24.04-arm` | `aarch64-unknown-linux-gnu` | `bpi-linux-arm64.tar.gz` |

Each job:

1. installs Blood with the official installer (`~/.blood/bin`) — the manifest pins
   `toolchain: "0.0.21"`, so that compiler version is fetched;
2. builds `bgrep` from `anomalyco/blood` tag `v0.0.21` (`apps/bgrep`, entry `bgrep.main`) so the
   grep tests have it on `PATH`;
3. runs `blood check` and `blood test`;
4. builds the binary: `blood build blood_pi.main -o bpi`;
5. packs `bpi-<platform>/` (binary, `README.md`, `docs/`) into a `.tar.gz` and writes a
   `.tar.gz.sha256` beside it.

A final job downloads all artifacts and creates the GitHub release with `gh release create
"$tag" dist/* --generate-notes`. Release assets are named without the version, so the installer's
`releases/latest/download` URL works.

## Installing

Easiest: run the install script from your fork/repo (replace `mr-jones123`):

```sh
curl -fsSL https://raw.githubusercontent.com/mr-jones123/blood-pi/HEAD/scripts/install.sh | sh
```

It detects Darwin arm64 / Linux x86-64 / Linux arm64, downloads the archive and its `.sha256`,
verifies the checksum, and copies `bpi` to `~/.local/bin` (`BPI_BIN_DIR` overrides; `BPI_REPO`
and `BPI_VERSION` override repository/version).

Manual install:

```sh
tag=v0.1.0
curl -fsLO "https://github.com/mr-jones123/blood-pi/releases/download/$tag/bpi-darwin-arm64.tar.gz"
curl -fsLO "https://github.com/mr-jones123/blood-pi/releases/download/$tag/bpi-darwin-arm64.tar.gz.sha256"
shasum -a 256 -c bpi-darwin-arm64.tar.gz.sha256
tar -xzf bpi-darwin-arm64.tar.gz
install bpi-darwin-arm64/bpi ~/.local/bin/bpi
```

## Updating an installed binary

`bpi update --check` asks GitHub for the latest release and reports whether it is newer than the
running version. `bpi update` downloads the archive and its `.sha256` asset, verifies the archive
with SHA-256, checks that the extracted binary runs, and atomically replaces the resolved running
executable. It never downgrades. `BPI_UPDATE_RELEASE_URL` can point release metadata at a mirror.

## Runtime requirements on the target machine

- **Linux x86-64**: x86-64-v3 CPU (AVX2); **Linux arm64**: Armv8.2 with dot product
  (`BLOOD_CPU=generic` at build time relaxes this but no archive is built that way).
- **`bgrep`** on `PATH` (or `BPI_GREP_BIN`) for the `grep` tool: `brew install anomalyco/tap/bgrep`
  on macOS; the binary is not bundled in the archive.
- **`python3`** only for `--context repl`.
- **`curl` and `tar`** for `bpi update` (also used by `scripts/install.sh`).
- Model endpoint: ollama locally or `DEEPSEEK_API_KEY` for DeepSeek; no key is baked into the
  binary. OAuth tokens (`bpi login`) live in `$HOME/.config/bpi/auth/`.

## Local dry run

```sh
blood build blood_pi.main -o bpi
scripts/install.sh   # after a release exists
```
