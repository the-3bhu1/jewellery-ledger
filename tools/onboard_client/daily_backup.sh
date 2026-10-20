#!/bin/bash
# Daily backup of Komarla and the company directory into backups/daily/, keeping 7 days.
# Run by launchd at login and every evening (see "Backups" in tools/ONBOARDING.md); skips if
# the last daily backup is under 20 hours old, so both runs on one day don't each take one.
#   ./daily_backup.sh [--force]
set -euo pipefail
export PATH="/usr/local/bin:/opt/homebrew/bin:$PATH" # launchd's PATH has no node
cd "$(dirname "$0")"

OUT=../../backups/daily
KEEP_DAYS=7

notify_failure() {
  osascript -e 'display notification "See ~/Library/Logs/jewellery-ledger-backup.log" with title "Jewellery Ledger backup failed"' || true
}
trap notify_failure ERR

echo "=== $(date '+%Y-%m-%d %H:%M') ==="
mkdir -p "$OUT"
if [[ "${1:-}" != "--force" && -n "$(find "$OUT" -name 'komarla-jewellers-cd8ae_*.json' -mmin -1200)" ]]; then
  echo "Skipped: last backup is under 20 hours old"
  exit 0
fi

node backup.js --key ../../keys/komarla.json --key ../../keys/platform.json --out "$OUT"
node cleanup_backups.js --dir "$OUT" --days "$KEEP_DAYS"
