#!/bin/sh
# Downloads the USDA FoodData Central datasets used by build_core_db.py into data/raw/.
# All are public domain (CC0). Re-run is a no-op if the zips already exist.
set -eu
cd "$(dirname "$0")/.."
BASE=https://fdc.nal.usda.gov/fdc-datasets
mkdir -p data/raw
for f in \
  FoodData_Central_sr_legacy_food_csv_2018-04.zip \
  FoodData_Central_survey_food_csv_2024-10-31.zip \
  FoodData_Central_foundation_food_csv_2026-10-29.zip
do
  if [ ! -f "data/raw/$f" ]; then
    echo "Downloading $f"
    curl -fL --retry 3 -o "data/raw/$f.part" "$BASE/$f"
    mv "data/raw/$f.part" "data/raw/$f"
  fi
  dir="data/raw/${f%.zip}"
  if [ ! -d "$dir" ]; then
    mkdir -p "$dir"
    unzip -q -o "data/raw/$f" -d "$dir"
  fi
done
echo "Done."
