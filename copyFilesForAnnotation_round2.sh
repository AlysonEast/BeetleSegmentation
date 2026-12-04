#!/bin/bash
#
# Build one_image_per_species_round2 as an ADD-ON set only:
#   - Species already in ./one_image_per_species (round 1) are skipped and NOT
#     copied, EXCEPT species listed in replace.csv.
#   - Species in replace.csv, and species missing from round 1, get one image
#     from the new finalized source.
#   - A manifest CSV records where every add-on image came from.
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
NEW_SRC="${NEW_SRC:-/fs/ess/PAS2136/CarabidImaging/Output-Finalized/Cropped/cropped}"  # not the birefnet variants or no_metadata
OLD_SET="${OLD_SET:-./one_image_per_species}"          # images already annotated
REPLACE_CSV="${REPLACE_CSV:-./replace.csv}"             # species to re-pick
DEST="${DEST:-./one_image_per_species_round2}"
MANIFEST="${MANIFEST:-$DEST/round2_manifest.csv}"
DRY_RUN="${DRY_RUN:-0}"
MAX_DEPTH="${MAX_DEPTH:-6}"                             # how deep to look under NEW_SRC
# Images to ignore (case-insensitive glob on the file name), e.g. scale bars
EXCLUDE="${EXCLUDE:-*scalebar*}"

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
# Works for any folder depth under NEW_SRC. The species comes from the nearest
# name in the path that contains a "-": the file name itself if it has one
# (e.g. Abaris_splendidula-Ctray-..._1.png), otherwise its folder, and so on up.
# Files matching EXCLUDE (scale bars by default) are skipped.
declare -A new_first        # species -> first image path
declare -A new_alt          # species -> first image NOT matching the old annotated image
declare -A old_stem_of      # species -> old file name without "_N.png", for replaced species
for sp in "${!replace_old[@]}"; do
    s="${replace_old[$sp]%.png}"
    old_stem_of[$sp]="${s%_*}"
done

n_files=0
shopt -s nocasematch
while IFS= read -r rel; do
    b="${rel##*/}"
    # shellcheck disable=SC2053
    [[ "$b" == $EXCLUDE ]] && continue
    # Nearest path component containing "-"
    named=""
    path="$rel"
    while [[ -n "$path" ]]; do
        comp="${path##*/}"
        if [[ "$comp" == *-* ]]; then named="$comp"; break; fi
        [[ "$path" == */* ]] && path="${path%/*}" || path=""
    done
    [[ -z "$named" ]] && continue
    sp=$(species_of "$named")
    [[ -z "$sp" ]] && continue
    n_files=$((n_files+1))
    [[ -z "${new_first[$sp]:-}" ]] && new_first[$sp]="$NEW_SRC/$rel"
    # For replaced species, prefer an image from a different tray/vial than the
    # one already annotated (file names may have changed, so this is best-effort).
    if [[ -n "${replace[$sp]:-}" && -z "${new_alt[$sp]:-}" ]]; then
        stem="${old_stem_of[$sp]}"
        if [[ "$rel" != *"$stem"* ]]; then
            new_alt[$sp]="$NEW_SRC/$rel"
        fi
    fi
done < <(find -L "$NEW_SRC" -mindepth 1 -maxdepth "$MAX_DEPTH" -type f -iname "*.png" -printf '%P\n' | LC_ALL=C sort)
shopt -u nocasematch
echo "Images scanned in new source: $n_files"
echo "Species found in new source: ${#new_first[@]}"
if [[ ${#new_first[@]} -eq 0 ]]; then
    echo "ERROR: no species found under $NEW_SRC; check the folder layout" >&2
    exit 1
fi

# ---- 3. Build the round 2 folder ---------------------------------------------
[[ "$DRY_RUN" == 1 ]] || mkdir -p "$DEST"
declare -A done_sp
rows=()
copy() {  # copy <src> <species> <status>
    if [[ "$DRY_RUN" == 1 ]]; then
        echo "[dry run] $3: $(basename "$1")"
    else
        cp "$1" "$DEST/"
        echo "$3: $(basename "$1")"
    fi
    rows+=("$2,$3,$(basename "$1"),$1")
    done_sp[$2]=1
}

n_kept=0; n_repl=0; n_new=0; n_missing=0

# 3a. Mark round 1 species as done (not copied), unless the species is on replace.csv
while IFS= read -r f; do
    sp=$(species_of "$f")
    if [[ -n "${replace[$sp]:-}" ]]; then
        continue
    fi
    [[ -n "${done_sp[$sp]:-}" ]] && continue
    done_sp[$sp]=1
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
echo "Round 1 species skipped: $n_kept (not copied)"
echo "Replaced (replace.csv): $n_repl"
echo "New species added:      $n_new"
echo "Replace not found:      $n_missing"
echo "Add-on images:          $((n_repl+n_new))"
[[ "$DRY_RUN" == 1 ]] && echo "(dry run: nothing copied)" || { echo "Images copied to: $DEST"; echo "Manifest: $MANIFEST"; }
