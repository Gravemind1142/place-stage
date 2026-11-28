#!/usr/bin/env bash
# Installs Lute (and Rojo, for the integration test's fixture) at the versions pinned in
# foreman.toml into $TOOLS_BIN, and adds it to PATH. Used by CI and the release workflow;
# `foreman install` works locally too.
set -euo pipefail

: "${TOOLS_BIN:?}"
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
foreman_toml="$repo_root/foreman.toml"

pinned_version() {
  # e.g. lute = { github = "luau-lang/lute", version = "=1.0.1-nightly.20261120" }
  sed -n "s/^$1 *=.*version *= *\"=\{0,1\}\([^\"]*\)\".*/\1/p" "$foreman_toml"
}

case "$RUNNER_OS" in
  Linux) os=linux ;;
  macOS) os=macos ;;
  Windows) os=windows ;;
  *) echo "::error::unsupported runner OS $RUNNER_OS"; exit 1 ;;
esac
case "$RUNNER_ARCH" in
  X64) arch=x86_64 ;;
  ARM64) arch=aarch64 ;;
  *) echo "::error::unsupported runner architecture $RUNNER_ARCH"; exit 1 ;;
esac

mkdir -p "$TOOLS_BIN"
echo "$TOOLS_BIN" >> "$GITHUB_PATH"
export PATH="$TOOLS_BIN:$PATH"

install_zip() { # name url
  local tmp
  tmp="$(mktemp -d)"
  echo "Installing $1 from $2"
  curl --fail --silent --show-error --location --retry 3 --output "$tmp/tool.zip" "$2"
  unzip -o -q "$tmp/tool.zip" -d "$TOOLS_BIN"
  chmod +x "$TOOLS_BIN/$1"* || true
  rm -rf "$tmp"
}

lute_version="$(pinned_version lute)"
install_zip lute "https://github.com/luau-lang/lute/releases/download/v$lute_version/lute-$os-$arch.zip"
lute --version

if [ "${INSTALL_ROJO:-}" = "true" ]; then
  rojo_version="$(pinned_version rojo)"
  install_zip rojo "https://github.com/rojo-rbx/rojo/releases/download/v$rojo_version/rojo-$rojo_version-$os-$arch.zip"
  rojo --version
fi
