#!/bin/sh
# Installs the newest clam release:
#   curl -fsSL https://getclam.sh/install.sh | sh
# Later updates come from `clam update`, which checks each release's signature.
set -eu

server="https://getclam.sh/download"
root="$HOME/.clam"
bin="$HOME/.local/bin"

if [ "$(uname -s)" != Darwin ]; then
    echo "clam runs on macOS only." >&2
    exit 1
fi
if [ -e "$root/current" ]; then
    echo "clam is already installed. Run \`clam update\` to get the newest version."
    exit 0
fi

version="$(curl -fsSL "$server/latest")" || {
    echo "download failed: $server/latest" >&2
    exit 1
}
case "$version" in
    "" | *[!0-9.]*)
        echo "Unexpected version from $server/latest: $version" >&2
        exit 1
        ;;
esac

folder="$root/versions/$version"
mkdir -p "$folder" "$bin"
# Without pipefail only tar's status counts, but tar fails on a missing or cut-off archive.
# Running the binary also catches a truncated one. The folder goes, so a rerun starts clean.
if ! curl -fsSL "$server/clam-$version.tar.gz" | tar -xzf - -C "$folder" || ! "$folder/clam" version >/dev/null 2>&1; then
    rm -rf "$folder"
    echo "download failed: $server/clam-$version.tar.gz" >&2
    exit 1
fi
ln -sfn "versions/$version" "$root/current"
ln -sf "$root/current/clam" "$bin/clam"

echo "Installed clam $version in $bin/clam."
case ":$PATH:" in
    *":$bin:"*) ;;
    *) echo "Add $bin to your PATH, for example: echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.zshrc" ;;
esac
