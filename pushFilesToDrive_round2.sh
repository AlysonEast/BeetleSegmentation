#!/bin/bash
# Push one_image_per_species_round2 to Google Drive, same rclone remote as round 1.
# Lands in a folder named one_image_per_species_round2 at the remote's root.

set -e

REMOTE="BeetleSegmentation"
LOCAL_DIR="./one_image_per_species_round2"

rclone copy "$LOCAL_DIR" "$REMOTE:one_image_per_species_round2" \
  --include "*.png" \
  --include "round2_manifest.csv" \
  --exclude "*" \
  --verbose \
  --log-file="rclone_send_round2.log"
