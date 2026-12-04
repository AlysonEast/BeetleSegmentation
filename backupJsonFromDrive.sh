#!/bin/bash
#
# Back up every .json annotation file on the BeetleSegmentation Google Drive
# to OSC. Nothing is ever deleted, on either side:
#   - "rclone copy" only reads from Drive and never deletes anything there.
#   - Local files are never deleted. If a student changes a .json on Drive,
#     the older local copy is moved into previous_versions/<timestamp>/
#     before the new one is written, so every version is kept.
#
# Usage:
#   bash backupJsonFromDrive.sh
#   DRY_RUN=1 bash backupJsonFromDrive.sh        # list what would be copied
#   BACKUP_ROOT=/fs/ess/PAS2136/... bash backupJsonFromDrive.sh

set -euo pipefail

REMOTE="${REMOTE:-BeetleSegmentation}"
BACKUP_ROOT="${BACKUP_ROOT:-./drive_json_backup}"
CURRENT="$BACKUP_ROOT/current"                    # latest copy of every .json, same folders as on Drive
STAMP=$(date +%Y%m%d_%H%M%S)
VERSIONS="$BACKUP_ROOT/previous_versions/$STAMP"  # older copies replaced in this run
LOG="$BACKUP_ROOT/logs/rclone_json_backup_$STAMP.log"

mkdir -p "$CURRENT" "$BACKUP_ROOT/logs"

extra=()
[[ "${DRY_RUN:-0}" == 1 ]] && extra+=(--dry-run)

rclone copy "$REMOTE:" "$CURRENT" \
  --include "*.json" \
  --include "*.JSON" \
  --backup-dir "$VERSIONS" \
  --verbose \
  --log-file="$LOG" \
  "${extra[@]}"

n_total=$(find "$CURRENT" -type f -iname "*.json" | wc -l)
n_changed=0
[[ -d "$VERSIONS" ]] && n_changed=$(find "$VERSIONS" -type f | wc -l)

echo "Backup done: $CURRENT ($n_total .json files)"
echo "Older versions kept this run: $n_changed (in $VERSIONS)"
echo "Log: $LOG"
