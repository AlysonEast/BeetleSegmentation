#!/bin/bash
#
# Build one_image_per_species_round2:
#   1. Keep every image already used for annotation (from ./one_image_per_species),
#      EXCEPT species listed in replace.csv.
#   2. For replaced species and species missing from the old set, pick one image
#      from the new finalized source.
#   3. Write a manifest CSV recording where every image came from.
#
# Species = everything before the first "-" in the folder/file name
# (e.g. "Cicindela_sexguttata-Ctray-...-and-Cicindela_sexguttata-..." -> "Cicindela_sexguttata").
#
# Usage:
#   bash copyFilesForAnnotation_round2.sh            # build the folder
#   DRY_RUN=1 bash copyFilesForAnnotation_round2.sh  # only print what would happen
#
# Then push with:  bash pushFilesToDrive_round2.sh

set -euo pipefail

# ---- Settings (override with environment variables) -------------------------
NEW_SRC="${NEW_SRC:-/fs/ess/PAS2136/CarabidImaging/Output-Finalized/Cropped}"
OLD_SET="${OLD_SET:-./one_image_per_species}"          # images already annotated
REPLACE_CSV="${REPLACE_CSV:-./replace.csv}"             # species to re-pick
DEST="${DEST:-./one_image_per_species_round2}"
MANIFEST="${MANIFEST:-$DEST/round2_manifest.csv}"
DRY_RUN="${DRY_RUN:-0}"

# Species name from a file or folder name: text before the first "-",
# with any stray whitespace removed.
species_of() {
    local name
    name=$(basename "$1")
    name="${name%%-*}"
    name="${name%.png}"
    echo "${name//[[:space:]]/}"
}

for p in "$NEW_SRC" "$OLD_SET"; do
    [[ -d "$p" ]] || { echo "ERROR: directory not found: $p" >&2; exit 1; }
done
[[ -f "$REPLACE_CSV" ]] || { echo "ERROR: file not found: $REPLACE_CSV" >&2; exit 1; }

# ---- 1. Species to replace (from replace.csv) --------------------------------
declare -A replace          # species -> 1
declare -A replace_old      # species -> old file name (to avoid re-picking it)
while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line//$'\r'/}"                    # strip Windows line endings
    line="${line%%,*}"                        # first column only
    line="${line//\"/}"                       # strip quotes
    [[ -z "${line//[[:space:]]/}" ]] && continue
    [[ "$line" == "image_file" ]] && continue # header
    sp=$(species_of "$line")
    replace[$sp]=1
    replace_old[$sp]="${line//[[:space:]]/}"
done < "$REPLACE_CSV"
echo "Species to replace (${#replace[@]}): ${!replace[*]}"

# ---- 2. Index the new source: first image per species (sorted, like round 1) --
# Works whether NEW_SRC holds one folder per tray (SRC/<Species-...>/<img>.png,
# the round 1 layout) or the images directly (SRC/<Species-...>.png).
# Species comes from the top-level entry under NEW_SRC.
declare -A new_first        # species -> first image path
declare -A new_alt          # species -> first image NOT matching the old annotated image
declare -A old_stem_of      # species -> old file name without "_N.png", for replaced species
for sp in "${!replace_old[@]}"; do
    s="${replace_old[$sp]%.png}"
    old_stem_of[$sp]="${s%_*}"
done

while IFS= read -r rel; do
    top="${rel%%/*}"
    sp=$(species_of "$top")
    [[ -z "$sp" ]] && continue
    [[ -z "${new_first[$sp]:-}" ]] && new_first[$sp]="$NEW_SRC/$rel"
    # For replaced species, prefer an image from a different tray/vial than the
    # one already annotated (file names may have changed, so this is best-effort).
    if [[ -n "${replace[$sp]:-}" && -z "${new_alt[$sp]:-}" ]]; then
        b=$(basename "$rel")
        stem="${old_stem_of[$sp]}"
        if [[ "$b" != "$stem"* && "$top" != "$stem"* ]]; then
            new_alt[$sp]="$NEW_SRC/$rel"
        fi
    fi
done < <(find "$NEW_SRC" -mindepth 1 -maxdepth 2 -type f -name "*.png" -printf '%P\n' | LC_ALL=C sort)
echo "Species found in new source: ${#new_first[@]}"

# ---- 3. Build the round 2 folder ---------------------------------------------
[[ "$DRY_RUN" == 1 ]] || mkdir -p "$DEST"
declare -A done_sp
rows=()
copy() {  # copy <src> <species> <status>
    if [[ "$DRY_RUN" == 1 ]]; then
        echo "[dry run] $3: $(basename "$1")"
    else
        cp -p "$1" "$DEST/"
        echo "$3: $(basename "$1")"
    fi
    rows+=("$2,$3,$(basename "$1"),$1")
    done_sp[$2]=1
}

n_kept=0; n_repl=0; n_new=0; n_missing=0

# 3a. Keep already-annotated images, unless the species is on replace.csv
while IFS= read -r f; do
    sp=$(species_of "$f")
    if [[ -n "${replace[$sp]:-}" ]]; then
        continue
    fi
    if [[ -n "${done_sp[$sp]:-}" ]]; then
        echo "WARNING: old set has more than one image for $sp; keeping only the first" >&2
        continue
    fi
    copy "$f" "$sp" kept
    n_kept=$((n_kept+1))
done < <(find "$OLD_SET" -maxdepth 1 -type f -name "*.png" | LC_ALL=C sort)

# 3b. Replace species from replace.csv with an image from the new source
for sp in $(printf '%s\n' "${!replace[@]}" | LC_ALL=C sort); do
    pick="${new_alt[$sp]:-${new_first[$sp]:-}}"
    if [[ -z "$pick" ]]; then
        echo "WARNING: no image in new source for replaced species $sp" >&2
        rows+=("$sp,replace_not_found,,")
        n_missing=$((n_missing+1))
        continue
    fi
    [[ -z "${new_alt[$sp]:-}" ]] && \
        echo "NOTE: only images from the same tray as before were found for $sp; using $(basename "$pick")" >&2
    copy "$pick" "$sp" replaced
    n_repl=$((n_repl+1))
done

# 3c. Fill in species missing from the old set
for sp in $(printf '%s\n' "${!new_first[@]}" | LC_ALL=C sort); do
    [[ -n "${done_sp[$sp]:-}" ]] && continue
    copy "${new_first[$sp]}" "$sp" new
    n_new=$((n_new+1))
done

# ---- 4. Manifest + summary ---------------------------------------------------
if [[ "$DRY_RUN" != 1 ]]; then
    { echo "species,status,image_file,source_path"; printf '%s\n' "${rows[@]}"; } > "$MANIFEST"
fi

echo
echo "Kept from round 1:      $n_kept"
echo "Replaced (replace.csv): $n_repl"
echo "New species added:      $n_new"
echo "Replace not found:      $n_missing"
echo "Total species:          $((n_kept+n_repl+n_new))"
[[ "$DRY_RUN" == 1 ]] && echo "(dry run: nothing copied)" || { echo "Images copied to: $DEST"; echo "Manifest: $MANIFEST"; }
