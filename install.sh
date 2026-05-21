#!/usr/bin/env bash
# Install council-of-claudes by symlinking `coc` into ~/.local/bin
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${COC_INSTALL_DIR:-$HOME/.local/bin}"

mkdir -p "$TARGET_DIR"

ln -sfn "$REPO_DIR/bin/coc" "$TARGET_DIR/coc"
chmod +x "$REPO_DIR"/bin/coc-*
chmod +x "$REPO_DIR"/bin/coc
chmod +x "$REPO_DIR"/prompts/task-wrapper.sh
chmod +x "$REPO_DIR"/install.sh

echo "✓ symlinked $TARGET_DIR/coc -> $REPO_DIR/bin/coc"
echo
echo "Verify your PATH includes $TARGET_DIR:"
echo "  command -v coc"
echo
echo "Requirements check:"
for tool in tmux jq claude; do
  if command -v "$tool" >/dev/null 2>&1; then
    echo "  ✓ $tool found ($(command -v "$tool"))"
  else
    echo "  ✗ $tool NOT FOUND - install it before using coc"
  fi
done
