#!/bin/sh
# Downloads the USDA FoodData Central Branded Foods CSV (~450 MB zip, public domain) into data/raw/.
# build_branded_db.py reads it straight from the zip (unzipped it is ~3 GB). Re-run is a no-op.
set -eu
cd "$(dirname "$0")/.."
f=FoodData_Central_branded_food_csv_2026-10-29.zip
mkdir -p data/raw
if [ ! -f "data/raw/$f" ]; then
  echo "Downloading $f"
  curl -fL --retry 3 -C - -o "data/raw/$f.part" "https://fdc.nal.usda.gov/fdc-datasets/$f"
  mv "data/raw/$f.part" "data/raw/$f"
fi
echo "Done."
