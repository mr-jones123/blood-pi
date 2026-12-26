#!/bin/sh
# Install a prebuilt bpi binary from GitHub Releases.
#
#   curl -fsSL https://raw.githubusercontent.com/mr-jones123/blood-pi/HEAD/scripts/install.sh | sh
#
# Set BPI_REPO=owner/repo to point at another repository, or BPI_VERSION=v0.1.0
# to pin a release (default: latest). Installs into ~/.local/bin unless BPI_BIN_DIR is set.
set -eu

repo="${BPI_REPO:-mr-jones123/blood-pi}"
version="${BPI_VERSION:-latest}"
bin_dir="${BPI_BIN_DIR:-$HOME/.local/bin}"
os=$(uname -s)
arch=$(uname -m)
case "$os/$arch" in
  Darwin/arm64) platform=darwin-arm64 ;;
  Linux/x86_64|Linux/amd64) platform=linux-x86_64 ;;
  Linux/aarch64|Linux/arm64) platform=linux-arm64 ;;
  *) echo "bpi: no prebuilt binary for $os/$arch" >&2; exit 1 ;;
esac

asset="bpi-${platform}.tar.gz"
if [ "$version" = "latest" ]; then
  base="https://github.com/${repo}/releases/latest/download"
else
  base="https://github.com/${repo}/releases/download/${version}"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

echo "Downloading ${base}/${asset}"
curl -fsSL "$base/$asset" -o "$tmp/$asset"
curl -fsSL "$base/$asset.sha256" -o "$tmp/$asset.sha256"

sum=$(cut -d ' ' -f 1 "$tmp/$asset.sha256")
if command -v sha256sum >/dev/null 2>&1; then
  actual=$(sha256sum "$tmp/$asset" | cut -d ' ' -f 1)
else
  actual=$(shasum -a 256 "$tmp/$asset" | cut -d ' ' -f 1)
fi
if [ "$sum" != "$actual" ]; then
  echo "bpi: checksum mismatch for $asset" >&2
  exit 1
fi

tar -xzf "$tmp/$asset" -C "$tmp"
mkdir -p "$bin_dir"
cp "$tmp/bpi-$platform/bpi" "$bin_dir/bpi"
chmod +x "$bin_dir/bpi"

echo "Installed $bin_dir/bpi"
"$bin_dir/bpi" --version >/dev/null 2>&1 || true
case ":$PATH:" in
  *":$bin_dir:"*) ;;
  *) echo "Add $bin_dir to PATH to run bpi from any shell." ;;
esac
echo "Optional: install bgrep (used by the grep tool): brew install anomalyco/tap/bgrep"
