#!/bin/bash

# Exit if any command fails
set -e

# Set remote name and path
REMOTE="BeetleSegmentation"

# Set local destination
LOCAL_DIR="./" 

# Use rclone to copy only new or updated files
rclone copy "$LOCAL_DIR" "$REMOTE:" \
  --max-depth 2 \
  --include "*.png" \
  --exclude "*" \
  --verbose \
  --log-file="rclone_send.log"
