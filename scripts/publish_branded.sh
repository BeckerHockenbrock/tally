#!/bin/sh
# Publishes the grocery pack built by build_branded_db.py: uploads data/build/branded.sqlite as the asset of a new
# GitHub release "branded-<release>" with its manifest, which installed apps check about once a day to offer the
# update (Tally/Data/FoodDB/PackUpdate.swift), then copies data/build/branded_pack.json into Tally/Resources so the next app
# build offers it as an update. Needs the GitHub CLI (gh), signed in with push access to the repo.
set -eu
cd "$(dirname "$0")/.."
manifest=data/build/branded_pack.json
pack=data/build/branded.sqlite
[ -f "$manifest" ] && [ -f "$pack" ] || { echo "Build the pack first: python3 -I scripts/build_branded_db.py"; exit 1; }
release=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["release"])' "$manifest")
sha=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["sha256"])' "$manifest")
actual=$(shasum -a 256 "$pack" | cut -d' ' -f1)
[ "$sha" = "$actual" ] || { echo "branded.sqlite doesn't match its manifest (rebuilt since?)"; exit 1; }
tag="branded-$release"
if gh release view "$tag" >/dev/null 2>&1; then
  echo "Release $tag already exists. Bump PACK_REVISION in build_branded_db.py and rebuild."
  exit 1
fi
gh release create "$tag" "$pack" "$manifest" --title "Grocery pack $release" \
  --notes "USDA FoodData Central Branded Foods, built by scripts/build_branded_db.py. SHA-256 $sha."
cp "$manifest" Tally/Resources/branded_pack.json
echo "Published $tag and updated Tally/Resources/branded_pack.json."
