#!/usr/bin/env bash
# Bootstrap PikaMachineSetup on a fresh PikaOS install.
# Installs only git+curl if missing, clones/updates the repo, links `pika`
# into ~/.local/bin, then runs init + doctor. It does NOT apply changes:
# review with `pika apply --dry-run` first.
set -euo pipefail

REPO_URL="${PIKA_REPO_URL:-https://github.com/MewFoundation/PikaMachineSetup.git}"
DEST="${PIKA_DEST:-$HOME/PikaMachineSetup}"

if ! command -v git >/dev/null 2>&1 || ! command -v curl >/dev/null 2>&1; then
  echo "[bootstrap] installing git + curl (sudo apt-get)"
  sudo apt-get update
  sudo apt-get install -y git curl ca-certificates
fi

if [ -d "$DEST/.git" ]; then
  echo "[bootstrap] updating $DEST"
  git -C "$DEST" pull --ff-only
else
  echo "[bootstrap] cloning $REPO_URL -> $DEST"
  git clone "$REPO_URL" "$DEST"
fi

mkdir -p "$HOME/.local/bin"
ln -sf "$DEST/pika" "$HOME/.local/bin/pika"
chmod +x "$DEST/pika"
echo "[bootstrap] pika linked at ~/.local/bin/pika (ensure ~/.local/bin is on PATH)"

"$DEST/pika" init
"$DEST/pika" doctor || true
echo
echo "[bootstrap] next steps:"
echo "  1. edit ~/.config/pika/pika.conf (GIT_NAME, GIT_EMAIL, PROFILE)"
echo "  2. pika apply --dry-run     # see exactly what would happen"
echo "  3. pika apply               # converge the machine (backups taken)"
