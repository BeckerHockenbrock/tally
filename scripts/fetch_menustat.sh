#!/bin/sh
# Downloads MenuStat 2018 (NYC DOHMH, ~96 largest US chains) from NYC Open Data into data/raw/menustat/.
# Dataset qgc5-ecnb: https://data.cityofnewyork.us/d/qgc5-ecnb (no license stated; personal use).
# Only the latest year (2018) and the columns build_core_db.py needs. Re-run is a no-op if the file exists.
set -eu
cd "$(dirname "$0")/.."
out=data/raw/menustat/menustat_2018.csv
[ -f "$out" ] && exit 0
mkdir -p data/raw/menustat
cols="menu_item_id,restaurant,item_name,item_description,food_category,serving_size,serving_size_unit,serving_size_household,serving_size_text,calories,total_fat,carbohydrates,protein,sugar,dietary_fiber,sodium,kids_meal,limited_time_offer,regional,shareable"
echo "Downloading MenuStat 2018"
curl -fsSG --retry 3 -o "$out.part" "https://data.cityofnewyork.us/resource/qgc5-ecnb.csv" \
  --data-urlencode "\$select=$cols" \
  --data-urlencode "\$where=year='2018'" \
  --data-urlencode "\$order=menu_item_id" \
  --data-urlencode "\$limit=100000"
mv "$out.part" "$out"
