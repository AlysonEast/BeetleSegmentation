#!/bin/bash

# Source directory containing species folders
SRC="/fs/ess/PAS2136/CarabidImaging/Output/cropped_images"

# Destination directory for one image per species
DEST="./one_image_per_species"

# Create destination directory if it doesn't exist
mkdir -p "$DEST"

# Keep track of species we've already processed
declare -A seen

# Loop through directories in sorted order
for dir in "$SRC"/*/; do
    # Remove trailing slash and get directory name
    dirname=$(basename "$dir")

    # Species name is everything before the first "-"
    species="${dirname%%-*}"

    # Skip if we've already processed this species
    if [[ -n "${seen[$species]}" ]]; then
        continue
    fi

    # Find the first PNG image in the directory
    first_image=$(find "$dir" -maxdepth 1 -type f -name "*.png" | sort | head -n 1)

    # Copy it if one exists
    if [[ -n "$first_image" ]]; then
        cp "$first_image" "$DEST/"
        seen[$species]=1
        echo "Copied $(basename "$first_image")"
    else
        echo "No PNG found in $dirname"
    fi
done

echo "Done!"
echo "Images copied to: $DEST"
