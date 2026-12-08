#!/usr/bin/env bash
# eject.sh — idempotent force-encrypt + shred.
# Use when a crash (or kill -9) left a decrypted scratch dir behind.
# No-op if no scratch is found.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

AGE_BIN="$SCRIPT_DIR/vendor/linux-x64/age"
CONFIG_DIR="$SCRIPT_DIR/config"

cleanup_stale_new "$CONFIG_DIR"

# Search all plausible scratch locations — but only ones that belong to THIS
# config (tagged by run.sh) and whose run.sh is no longer running. Saving a
# stale or foreign scratch would overwrite good state.
my_recipient="$(cat "$CONFIG_DIR/recipient.pub")"
candidates=()
for d in /dev/shm/claude-dropin.* "$CONFIG_DIR/scratch"; do
  [[ -d "$d" ]] || continue
  pid="${d##*.}"
  if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
    echo "==> Skipping $d — its session (pid $pid) is still running. Exit Claude first." >&2
    continue
  fi
  if [[ "$(cat "$d/.dropin-recipient" 2>/dev/null)" != "$my_recipient" ]]; then
    echo "==> Skipping $d — not tagged as belonging to this config. Left untouched." >&2
    continue
  fi
  if [[ ! -d "$d/claude" ]]; then
    echo "==> Skipping $d — no claude/ dir (empty or partial). Left untouched." >&2
    continue
  fi
  candidates+=("$d")
done

if [[ ${#candidates[@]} -eq 0 ]]; then
  echo "Nothing to eject — no recoverable scratch dir for this config." >&2
  exit 0
fi

# If several, save only the most recently modified; leave the rest for manual review.
newest="$(ls -dt "${candidates[@]}" | head -1)"
if [[ ${#candidates[@]} -gt 1 ]]; then
  echo "==> Found ${#candidates[@]} scratch dirs; saving the newest ($newest)." >&2
  echo "    Others left in place: $(printf '%s ' "${candidates[@]}" | sed "s#$newest##")" >&2
fi

echo "==> Encrypting $newest → $CONFIG_DIR/claude.age" >&2
if ! encrypt_blob "$AGE_BIN" "$CONFIG_DIR" "$newest"; then
  echo "ERROR: encrypt failed — $newest left in place, claude.age untouched." >&2
  exit 1
fi
shred_dir "$newest"
echo "==> Ejected $newest" >&2
