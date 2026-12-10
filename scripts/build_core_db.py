#!/usr/bin/env python3
"""Build Tally's bundled food database (core.sqlite) from USDA FoodData Central CSVs.

Sources (run scripts/fetch_usda.sh and scripts/fetch_menustat.sh first):
  - FNDDS / Survey (2024-10-31): ~5.4k foods "as eaten" with household portions. Primary source.
  - SR Legacy (2018-04): ~7.8k foods. Items covered 1:1 by an FNDDS food are dropped, and so are its
    fast-food items for chains MenuStat covers.
  - Foundation (latest): ~500 analytically measured foods.
  - MenuStat (2018): ~25k items from 96 restaurant chains (scripts/menustat.py).

Output: data/build/core.sqlite, then copied to Tally/Resources/core.sqlite.
All nutrient amounts are per 100 g. Only Python's standard library is used.

Usage: python3 -I scripts/build_core_db.py
"""
import collections
import csv
import os
import re
import shutil
import sqlite3
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import datacheck  # noqa: E402
import caffeine  # noqa: E402
import foodsearch  # noqa: E402
import menustat  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, "data", "raw")
BUILD = os.path.join(ROOT, "data", "build")
SCRIPT_DATA = os.path.join(ROOT, "scripts", "data")
OUT = os.path.join(BUILD, "core.sqlite")
APP_COPY = os.path.join(ROOT, "Tally", "Resources", "core.sqlite")

ALIAS_PREFIX = "tally:"  # verified_foods.csv rows named by Tally, with a USDA record's numbers (see main)
SCHEMA_VERSION = 4  # 3: issues and verified columns; 4: duplicate_of

# Canonical FDC nutrient ids for the columns stored directly on `food`.
KCAL, PROTEIN, FAT, CARBS, FIBER, SUGAR, SODIUM = 1008, 1003, 1004, 1005, 1079, 2000, 1093
ALCOHOL = 1018
FALLBACKS = {
    KCAL: [1008, 2048, 2047],
    FAT: [1004, 1085],
    CARBS: [1005, 1050],
    SUGAR: [2000, 1063],
}
# Energy rows that are just alternatives to the main kcal value; never stored as micros.
ENERGY_IDS = {1008, 1062, 2047, 2048}
COLUMN_IDS = {PROTEIN, FAT, CARBS, FIBER, SUGAR, SODIUM, 1085, 1050, 1063} | ENERGY_IDS

# Ranking prior for verified foods (verified_foods.csv), replacing any food_overrides.csv boost. Scaled by how much of
# the query the name matches (foodsearch.score), so "Egg, whole" leads "egg" but not "eggplant".
VERIFIED_BOOST = 4.0

SR_DROP_CATEGORIES = {"Quality Control Materials", "Branded Food Products Database"}
SR_RESTAURANT_CATEGORIES = {"Fast Foods", "Restaurant Foods"}
NICHE_PATTERN = re.compile(
    r"\b(baby food|babyfood|infant formula|formula, |human milk|toddler)\b"
    r"|^(chicken|turkey|duck)( or turkey)?, (back|tail|neck|skin|feet|wing tip)", re.I)


def find_dir(prefix):
    for name in sorted(os.listdir(RAW), reverse=True):
        path = os.path.join(RAW, name)
        if name.startswith(prefix) and os.path.isdir(path):
            inner = os.path.join(path, name)
            return inner if os.path.isdir(inner) else path
    sys.exit(f"Missing {prefix}* in data/raw. Run scripts/fetch_usda.sh first.")


def rows(directory, filename):
    with open(os.path.join(directory, filename), newline="", encoding="utf-8") as f:
        yield from csv.DictReader(f)


def num(value):
    try:
        x = float(value)
    except (TypeError, ValueError):
        return None
    return x if x == x and x >= 0 else None


# ---------------------------------------------------------------- names

DROP_PHRASES = [
    r"\(Includes foods for USDA's Food Distribution Program\)",
    r"\(includes [^)]*\)",
    r",? ?NFS\b",
    r", NS as to [^,]*",
    r", broilers or fryers",
    r", regular, enriched",
    r", enriched",
    r", unenriched",
    r", without added salt",
    r", without salt",
    r", commercial",
    r", year-round average",
    r", all commercial varieties",
    r", all varieties",
    r", all types",
]
DROP_RE = [re.compile(p, re.I) for p in DROP_PHRASES]


# USDA files many foods under a category word: "Fish, salmon, raw", "Beverages, coffee, brewed".
# The food itself should lead the name; the category word stays searchable via the description.
LEADING_CATEGORY_RE = re.compile(
    r"^(Fish|Crustaceans|Mollusks|Beverages|Snacks|Spices|Nuts|Seeds|Candies|Cereals ready-to-eat|"
    r"Cereals|Fast foods|Restaurant|Babyfood|Sweeteners|Alcoholic beverage|Alcoholic beverages|"
    r"Game meat|Vegetarian fillets|Frozen novelties),\s*", re.I)


BRAND_CASING = {"Mcdonald's": "McDonald's", "Kfc": "KFC", "Ihop": "IHOP", "T.G.I. Friday's": "TGI Fridays",
                "Mori-Nu": "Mori-Nu", "Pizza Hut": "Pizza Hut", "Chick-Fil-A": "Chick-fil-A"}


def fix_caps(text):
    """"DOUBLE WHOPPER, no cheese" → "Double Whopper, no cheese". Mixed-case words are left alone."""
    def word(m):
        w = m.group(0)
        return w.capitalize() if w.isupper() and len(w) > 2 else w
    text = re.sub(r"[A-Za-z][A-Za-z']*", word, text)
    return text[:1].upper() + text[1:]


def split_brand(name):
    """SR Legacy leads with the brand in caps: "McDONALD'S, Big Mac" → ("Big Mac", "McDonald's")."""
    first, _, rest = name.partition(",")
    letters = [c for c in first if c.isalpha()]
    if not rest.strip() or len(letters) < 3 or sum(c.isupper() for c in letters) / len(letters) <= 0.7:
        return name, None
    brand = first.strip().title().replace("'S", "'s")
    return rest.strip(), BRAND_CASING.get(brand, brand)


def clean_name(description):
    """Returns (display_name, brand)."""
    name = description
    for pattern in DROP_RE:
        name = pattern.sub("", name)
    stripped = LEADING_CATEGORY_RE.sub("", name)
    if stripped and stripped != name and "," in name:
        name = stripped
    name = re.sub(r"\s+", " ", name).strip(" ,")
    name, brand = split_brand(name)
    # "Cheese, Mozzarella, part skim" → "Mozzarella cheese, part skim"
    m = re.match(r"^Cheese, ([^,]+)(.*)$", name)
    if m and m.group(1).lower() not in {"cheese"}:
        name = f"{m.group(1)[:1].upper()}{m.group(1)[1:]} cheese{m.group(2)}"
    return fix_caps(name), brand


# ---------------------------------------------------------------- loading


# Legacy nutrient numbers that more than one FDC id carries in nutrient.csv, pinned to the id FNDDS means.
# 323 is vitamin E (alpha-tocopherol), 1109; it also names 2041 "Tocopherols and tocotrienols", which won
# before, so FNDDS foods had no vitamin E.
NBR_OVERRIDES = {323: 1109}


# Known zeros (scripts/data/caffeine.csv covers drinks): SR Legacy and Foundation leave caffeine and vitamin D out for
# many foods that can't contain them. Missing reads as "no data" in the app, so these categories get a real 0, unless
# the name says otherwise (coffee, chocolate...; fortified, mushrooms...). Every other gap stays a gap.
CAFFEINE, VITAMIN_D = 1057, 1114
CAFFEINE_FREE_CATEGORIES = {
    "Beef Products", "Lamb, Veal, and Game Products", "Pork Products", "Poultry Products", "Sausages and Luncheon Meats",
    "Finfish and Shellfish Products", "Dairy and Egg Products", "Vegetables and Vegetable Products",
    "Fruits and Fruit Juices", "Legumes and Legume Products", "Cereal Grains and Pasta", "Nut and Seed Products",
    "Fats and Oils",
}
VITAMIN_D_FREE_CATEGORIES = {
    "Vegetables and Vegetable Products", "Fruits and Fruit Juices", "Legumes and Legume Products",
    "Cereal Grains and Pasta", "Nut and Seed Products",
}
MAY_HAVE_VITAMIN_D = re.compile(r"mushroom|fortified|vitamin|enriched|with added|milk|yogurt|margarine|spread", re.I)


def known_zeros(n, source, category, description, stats):
    """Adds caffeine / vitamin D 0 to an SR Legacy or Foundation food's nutrients {id: amount} where certain."""
    if source not in ("sr", "foundation"):
        return
    if CAFFEINE not in n and category in CAFFEINE_FREE_CATEGORIES and not datacheck.CAFFEINE_INGREDIENT_RE.search(description):
        n[CAFFEINE] = 0.0
        stats["known_zero_caffeine"] += 1
    if VITAMIN_D not in n and category in VITAMIN_D_FREE_CATEGORIES and not MAY_HAVE_VITAMIN_D.search(description):
        n[VITAMIN_D] = 0.0
        stats["known_zero_vitamin_d"] += 1


def load_nutrient_defs(sr_dir):
    defs, nbr_to_id = {}, {}
    for r in rows(sr_dir, "nutrient.csv"):
        nid = int(r["id"])
        defs[nid] = (r["name"], r["unit_name"].lower().replace("ug", "µg"))
        if r["nutrient_nbr"]:
            nbr_to_id[int(float(r["nutrient_nbr"]))] = nid
    nbr_to_id.update(NBR_OVERRIDES)
    return defs, nbr_to_id


def load_nutrients(directory, food_ids, id_map=None):
    out = collections.defaultdict(dict)
    for r in rows(directory, "food_nutrient.csv"):
        fid = r["fdc_id"]
        if fid not in food_ids:
            continue
        nid = int(float(r["nutrient_id"]))
        if id_map is not None:
            nid = id_map.get(nid)
            if nid is None:
                continue
        amount = num(r["amount"])
        if amount is not None:
            out[fid][nid] = amount
    return out


def measure_units(directory):
    return {r["id"]: r["name"] for r in rows(directory, "measure_unit.csv")}


def fmt_amount(value):
    x = num(value)
    if x is None or x == 0:
        return "1"
    fractions = {0.25: "1/4", 0.33: "1/3", 0.5: "1/2", 0.67: "2/3", 0.75: "3/4"}
    whole, frac = int(x), round(x - int(x), 2)
    if frac in fractions:
        return f"{whole} {fractions[frac]}" if whole else fractions[frac]
    return f"{x:g}"


def load_portions(directory, food_ids, kind):
    units = measure_units(directory)
    grouped = collections.defaultdict(lambda: collections.defaultdict(list))
    order = collections.defaultdict(dict)
    for r in rows(directory, "food_portion.csv"):
        fid = r["fdc_id"]
        grams = num(r["gram_weight"])
        if fid not in food_ids or not grams:
            continue
        if kind == "fndds":
            label = r["portion_description"].strip()
            if not label or label.lower().startswith("quantity not specified"):
                continue
        elif kind == "sr":
            label = f"{fmt_amount(r['amount'])} {r['modifier'].strip()}".strip()
        else:  # foundation
            unit = units.get(r["measure_unit_id"], "")
            unit = "" if unit == "undetermined" else unit
            label = " ".join(p for p in [fmt_amount(r["amount"]), unit, r["modifier"].strip()] if p)
        label = re.sub(r"\s+", " ", label)
        grouped[fid][label].append(grams)
        seq = num(r["seq_num"]) or 999
        order[fid][label] = min(order[fid].get(label, 999), seq)
    result = {}
    for fid, labels in grouped.items():
        items = [(label, sum(g) / len(g)) for label, g in labels.items()]
        items.sort(key=lambda item: order[fid][item[0]])
        result[fid] = items
    return result


# ---------------------------------------------------------------- keywords


def load_synonyms():
    """scripts/data/synonyms.tsv: regex<TAB>extra keywords added to matching foods' search text."""
    rules = []
    with open(os.path.join(SCRIPT_DATA, "synonyms.tsv"), encoding="utf-8") as f:
        for line in f:
            if not line.strip() or line.startswith("#"):
                continue
            pattern, words = line.rstrip("\n").split("\t")[:2]
            rules.append((re.compile(pattern, re.I), words.strip()))
    return rules


def load_overrides():
    """scripts/data/food_overrides.csv: source_id,display_name,boost,keywords,first_portion (blank = keep)."""
    out = {}
    path = os.path.join(SCRIPT_DATA, "food_overrides.csv")
    with open(path, newline="", encoding="utf-8") as f:
        for r in csv.DictReader(line for line in f if not line.startswith("#")):
            out[r["source_id"].strip()] = r
    return out


def pick(n, nid):
    """A nutrient from one food's {nutrient_id: amount}, trying FALLBACKS ids in order."""
    for candidate in FALLBACKS.get(nid, [nid]):
        if candidate in n:
            return n[candidate]
    return None


def macros_of(n):
    """kcal/protein/carbs/fat per 100 g from a food's nutrients, or None without protein, carbs and fat."""
    protein, fat, carbs = pick(n, PROTEIN), pick(n, FAT), pick(n, CARBS)
    if protein is None or fat is None or carbs is None:
        return None
    kcal = pick(n, KCAL)
    if kcal is None:
        kcal = protein * 4 + carbs * 4 + fat * 9
    return dict(kcal=kcal, protein=protein, carbs=carbs, fat=fat)


def load_verified():
    """scripts/data/verified_foods.csv rows (see the header of that file)."""
    with open(os.path.join(SCRIPT_DATA, "verified_foods.csv"), newline="", encoding="utf-8") as f:
        return [r for r in csv.DictReader(line for line in f if not line.startswith("#"))]


SPOON_RE = re.compile(r"\b(tbsp|tablespoons?|tsp|teaspoons?|pats?|packets?|individual|fl oz)\b", re.I)
SMALL_PORTION_G = 20
FLUID_OUNCE_RE = re.compile(r"^1 fl oz\b")
DRINK_RE = re.compile(r"^1 (cup|can|glass|bottle|juice box)\b")
SMALL_SIZE_RE = re.compile(r"\b(small|miniature|mini|thin|kids|any size)\b")
MEDIUM_SIZE_RE = re.compile(r"\b(medium|regular)\b")
WHOLE_ITEM_G = 300  # a whole cake, loaf, roast or recipe: past this and WHOLE_ITEM_KCAL, a smaller portion goes first
WHOLE_ITEM_KCAL = 400
WHOLE_ITEM_RE = re.compile(r"\b(head|bunch|loaf|cake|recipe|package|roast)\b")
SPOON_ONLY_RE = re.compile(r"^1 (tbsp|tablespoon|tsp|teaspoon)\b")


def order_portions(items, kcal):
    """USDA portions in the order the app offers them. The first is what a search row shows ("1 cup · 104 kcal")
    and what one-tap "+" logs, so it should be an amount people eat:
    - a single small piece ("1 grape", "1 berry", "1 leaf", "1 slice, snack-size") goes last: under
      SMALL_PORTION_G grams nobody logs one, unless it's a spoonful or packet (ketchup, butter);
    - "1 fl oz" of a drink gives way to its cup, can, glass or bottle;
    - "1 small", "1 miniature", "1 thin slice", "1 kids meal order", "1 piece, any size" give way to medium or
      regular;
    - "1 cup" of something dense (oil, mayonnaise, sugar: 300+ kcal per 100 g) gives way to a spoonful;
    - a whole cake, loaf, roast, head of lettuce, recipe or package (over WHOLE_ITEM_G grams, and either
      WHOLE_ITEM_KCAL kcal or named so) gives way to the next portion that isn't, else to the first small one;
    - a drink that only has "1 fl oz" gets "1 cup (8 fl oz)", eight times USDA's own fluid-ounce weight.
    ", NFS" is dropped from labels, and "1 oz yields" (a cooking yield, not an amount you eat) is left out."""
    out, small, seen = [], [], set()
    for label, grams in items:
        if "yields" in label.lower():
            continue
        label = re.sub(r",? NFS\b", "", label).strip()
        if not label or label in seen:
            continue
        seen.add(label)
        (small if grams < SMALL_PORTION_G and not SPOON_RE.search(label) else out).append((label, grams))
    if out:
        first = out[0][0]
        rule = (DRINK_RE if FLUID_OUNCE_RE.search(first) else
                MEDIUM_SIZE_RE if SMALL_SIZE_RE.search(first) else
                SPOON_ONLY_RE if first.startswith("1 cup") and kcal >= 300 else None)
        better = next((p for p in out[1:] if rule and rule.search(p[0])), None)
        if better:
            out.remove(better)
            out.insert(0, better)
        label, grams = out[0]
        if grams > WHOLE_ITEM_G and (kcal * grams / 100 > WHOLE_ITEM_KCAL or WHOLE_ITEM_RE.search(label)):
            better = next((p for p in out[1:] if SMALL_PORTION_G <= p[1] <= WHOLE_ITEM_G
                           and not FLUID_OUNCE_RE.search(p[0])), None)
            if better:
                out.remove(better)
                out.insert(0, better)
            elif small:  # "1 slice" of a whole pepperoni, "1 tablespoon" of a package of gravy mix
                out.insert(0, small.pop(0))
        elif FLUID_OUNCE_RE.search(label) and "1 cup (8 fl oz)" not in seen:
            out.insert(0, ("1 cup (8 fl oz)", round(grams * 8, 1)))
    return out + small


def parse_portions(text):
    """verified_foods.csv portions: "1 large=50|1 cup, chopped=91" → [("1 large", 50.0), ("1 cup, chopped", 91.0)]."""
    out = []
    for part in (text or "").split("|"):
        if part.strip():
            label, _, grams = part.rpartition("=")
            try:
                out.append((label.strip(), float(grams)))
            except ValueError:
                sys.exit(f"verified_foods.csv: bad portion {part!r} (expected label=grams)")
    return out


def verify(db, verified_rows, nutrients, auto_reference):
    """Sets food.verified for verified_foods.csv. Returns a list of errors (the build fails on any): a food that
    is missing, has a data issue, has no reference when it needs one, or disagrees with its reference."""
    errors, seen = [], set()
    for r in verified_rows:
        sid = r["source_id"].strip()
        if sid in seen:
            errors.append(f"{sid}: listed twice")
            continue
        seen.add(sid)
        row = db.execute("SELECT id, display_name, kcal, protein, carbs, fat, issues FROM food WHERE source_id = ?",
                         (sid,)).fetchone()
        if row is None:
            errors.append(f"{sid}: not in core.sqlite")
            continue
        fid, name, kcal, protein, carbs, fat, issues = row
        if issues:
            errors.append(f"{sid} {name}: data issues ({issues})")
            continue
        ref = r["reference"].strip() or auto_reference.get(sid)
        if not ref and sid.startswith("fndds:"):
            errors.append(f"{sid} {name}: FNDDS foods need a reference (not built from a single SR food)")
            continue
        if ref:
            ref_macros = macros_of(nutrients.get(ref.split(":", 1)[1], {}))
            if ref_macros is None:
                errors.append(f"{sid} {name}: reference {ref} not found")
                continue
            off = datacheck.disagreements(dict(kcal=kcal, protein=protein, carbs=carbs, fat=fat), ref_macros)
            if off:
                errors.append(f"{sid} {name}: disagrees with {ref} ({', '.join(off)})")
                continue
        db.execute("UPDATE food SET verified = 1 WHERE id = ?", (fid,))
    return errors


# ---------------------------------------------------------------- build


def norm(text):
    return " ".join(re.findall(r"[a-z0-9%]+", text.lower().replace("'", "")))


FTS_ROWS = {}
NFS_RE = re.compile(r"\bNFS\b|\bNS as to\b")
NAME_FILLER = {"nfs", "n", "ns", "as", "to", "or", "and", "with"}


def find_duplicates(db):
    """{id: source_id it repeats}: generic foods left out of search because another generic food has exactly
    their numbers (kcal, macros, fiber, sugar, sodium) under a name that says at least as much. The row stays,
    so logged entries and recents still open it.
    - FNDDS "not further specified" foods, when the other food's name has all of their words. FNDDS fills an NFS
      food with its most common kind: "Rice, cooked" is "Rice, white, cooked, no added fat", "Grits" is
      "Grits, ..., fat added". Search shows the name that says what it is.
    - A verified food's copy that only adds "no added fat" ("Rice, brown, cooked, no added fat").
    Zero-calorie foods (water, tea, diet soda) share numbers without being the same food: left alone."""
    def words(name):
        return {foodsearch.singular(w) for w in foodsearch.tokens(name)} - NAME_FILLER

    groups = collections.defaultdict(list)
    for row in db.execute("""SELECT id, source_id, display_name, description, verified,
                                    kcal, protein, carbs, fat, fiber, sugar, sodium
                             FROM food WHERE kind = 'generic'"""):
        groups[tuple(round(x or 0, 1) for x in row[5:])].append(row)
    out = {}
    for key, group in groups.items():
        if key[0] < 5:
            continue
        for fid, _, name, description, verified, *_ in group:
            if verified:
                continue
            if NFS_RE.search(description):
                keep = [o for o in group if o[0] != fid and not NFS_RE.search(o[3]) and words(name) <= words(o[2])]
            else:
                keep = [o for o in group if o[4] and words(o[2]) <= words(name)
                        and words(name) - words(o[2]) <= {"no", "added", "fat"}]
            if keep:
                out[fid] = min(keep, key=lambda o: (not o[4], len(o[2]), o[0]))[1]
    return out


def insert_food(db, fid, row, keywords, portion_rows):
    row = {"id": fid, **row}
    cols = ", ".join(row)
    db.execute(f"INSERT INTO food ({cols}) VALUES ({', '.join('?' * len(row))})", list(row.values()))
    FTS_ROWS[fid] = (row["display_name"], keywords, row["description"])  # indexed at the end, minus duplicates
    for seq, (label, grams) in enumerate(portion_rows):
        db.execute("INSERT INTO portion VALUES (?,?,?,?)", (fid, seq, label, round(grams, 2)))


def main():
    fndds_dir, sr_dir, fdn_dir = find_dir("FoodData_Central_survey_food_csv"), \
        find_dir("FoodData_Central_sr_legacy_food_csv"), find_dir("FoodData_Central_foundation_food_csv")
    defs, nbr_to_id = load_nutrient_defs(sr_dir)
    # FNDDS ids are legacy nutrient numbers (203 = protein); map them to FDC ids (1003).
    for d in (fndds_dir, fdn_dir):
        for r in rows(d, "nutrient.csv"):
            nid = int(r["id"])
            defs.setdefault(nid, (r["name"], r["unit_name"].lower().replace("ug", "µg")))

    foods = []  # dicts: id, source, fdc_id, kind, description, category, brand

    # FNDDS
    wweia = {r["wweia_food_category"]: r["wweia_food_category_description"]
             for r in rows(fndds_dir, "wweia_food_category.csv")}
    for r in rows(fndds_dir, "food.csv"):
        foods.append(dict(id=f"fndds:{r['fdc_id']}", source="fndds", fdc_id=r["fdc_id"], kind="generic",
                          description=r["description"], category=wweia.get(r["food_category_id"], ""), brand=None))

    # SR Legacy, minus items an FNDDS food is a straight copy of.
    covered_ndb = set()
    inputs = collections.defaultdict(list)
    for r in rows(fndds_dir, "input_food.csv"):
        inputs[r["fdc_id"]].append(r)
    for items in inputs.values():
        if len(items) == 1 and items[0]["sr_code"]:
            covered_ndb.add(items[0]["sr_code"])
    ndb = {r["fdc_id"]: r["NDB_number"] for r in rows(sr_dir, "sr_legacy_food.csv")}
    sr_cats = {r["id"]: r["description"] for r in rows(sr_dir, "food_category.csv")}
    dropped_covered = 0
    for r in rows(sr_dir, "food.csv"):
        cat = sr_cats.get(r["food_category_id"], "")
        if cat in SR_DROP_CATEGORIES:
            continue
        if ndb.get(r["fdc_id"]) in covered_ndb:
            dropped_covered += 1
            continue
        kind = "restaurant" if cat in SR_RESTAURANT_CATEGORIES else "generic"
        foods.append(dict(id=f"sr:{r['fdc_id']}", source="sr", fdc_id=r["fdc_id"], kind=kind,
                          description=r["description"], category=cat, brand=None))

    # Foundation
    fdn_cats = {r["id"]: r["description"] for r in rows(fdn_dir, "food_category.csv")}
    for r in rows(fdn_dir, "food.csv"):
        if r["data_type"] != "foundation_food":
            continue
        foods.append(dict(id=f"foundation:{r['fdc_id']}", source="foundation", fdc_id=r["fdc_id"], kind="generic",
                          description=r["description"], category=fdn_cats.get(r["food_category_id"], ""), brand=None))

    # Verified foods: an FNDDS food built from one SR food is checked against that SR food.
    verified_rows = load_verified()
    # A "tally:" food is a common name USDA has no record of its own for, taking its numbers and portions from the
    # USDA record named as its reference: jasmine and basmati rice are long-grain white rice.
    usda = {}
    for prefix, directory in (("sr", sr_dir), ("foundation", fdn_dir)):
        for r in rows(directory, "food.csv"):
            usda[f"{prefix}:{r['fdc_id']}"] = r["description"]
    for r in verified_rows:
        sid, ref = r["source_id"].strip(), r["reference"].strip()
        if not sid.startswith(ALIAS_PREFIX):
            continue
        if ref not in usda:
            sys.exit(f"verified_foods.csv: {sid} needs an SR or Foundation reference (got {ref!r})")
        source, fdc_id = ref.split(":", 1)
        foods.append(dict(id=sid, source=source, fdc_id=fdc_id, kind="generic",
                          description=f"{r['name'].strip()} (USDA: {usda[ref]})", category="", brand=None))
    sr_by_ndb = {v: k for k, v in ndb.items()}
    auto_reference = {}
    for fdc_id, items in inputs.items():
        if len(items) == 1 and items[0]["sr_code"] in sr_by_ndb:
            auto_reference[f"fndds:{fdc_id}"] = f"sr:{sr_by_ndb[items[0]['sr_code']]}"

    by_source = collections.defaultdict(set)
    for f in foods:
        by_source[f["source"]].add(f["fdc_id"])
    for r in verified_rows:  # references may be foods the build drops (SR copies of FNDDS foods)
        ref = r["reference"].strip() or auto_reference.get(r["source_id"].strip(), "")
        if ref:
            source, fdc_id = ref.split(":", 1)
            by_source[source].add(fdc_id)
    nutrients = {}
    nutrients.update(load_nutrients(fndds_dir, by_source["fndds"], nbr_to_id))
    nutrients.update(load_nutrients(sr_dir, by_source["sr"]))
    nutrients.update(load_nutrients(fdn_dir, by_source["foundation"]))
    portions = {}
    portions.update(load_portions(fndds_dir, by_source["fndds"], "fndds"))
    portions.update(load_portions(sr_dir, by_source["sr"], "sr"))
    portions.update(load_portions(fdn_dir, by_source["foundation"], "foundation"))

    synonyms = load_synonyms()
    overrides = load_overrides()
    verified_by_id = {r["source_id"].strip(): r for r in verified_rows}

    os.makedirs(BUILD, exist_ok=True)
    if os.path.exists(OUT):
        os.remove(OUT)
    db = sqlite3.connect(OUT)
    db.executescript(f"""
        PRAGMA user_version = {SCHEMA_VERSION};
        CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE food(
            id INTEGER PRIMARY KEY,
            source_id TEXT NOT NULL UNIQUE,   -- "fndds:2705384", "sr:167512", "foundation:..."
            source TEXT NOT NULL,             -- fndds | sr | foundation | menustat (later: branded)
            kind TEXT NOT NULL,               -- generic | restaurant | branded
            display_name TEXT NOT NULL,
            description TEXT NOT NULL,        -- original USDA description
            brand TEXT,                       -- chain or brand display name
            brand_aliases TEXT,               -- "|"-separated phrases that also name the chain ("cfa|chickfila")
            category TEXT,
            niche INTEGER NOT NULL DEFAULT 0, -- baby food, formula...: ranked down
            boost REAL NOT NULL DEFAULT 0,    -- hand-curated ranking prior
            keywords TEXT,                    -- nicknames that count as name words ("coke pepsi"); hand-written phrases after a "|"
            kcal REAL NOT NULL, protein REAL NOT NULL, carbs REAL NOT NULL, fat REAL NOT NULL,
            fiber REAL, sugar REAL, sodium REAL,
            kcal_estimated INTEGER NOT NULL DEFAULT 0,
            serving_only INTEGER NOT NULL DEFAULT 0, -- no known weight: one nominal 100 g serving, no g/oz
            data_year INTEGER,                -- year the nutrition was published (restaurants)
            issues TEXT,                      -- ","-separated scripts/datacheck.py codes; NULL when the numbers check out
            verified INTEGER NOT NULL DEFAULT 0, -- checked by hand against a second source (verified_foods.csv)
            duplicate_of TEXT                 -- source_id of the food it repeats; left out of search, kept for logs
        );
        CREATE TABLE portion(
            food_id INTEGER NOT NULL REFERENCES food(id),
            seq INTEGER NOT NULL,
            label TEXT NOT NULL,
            grams REAL NOT NULL,
            PRIMARY KEY(food_id, seq)
        ) WITHOUT ROWID;
        CREATE TABLE nutrient_def(id INTEGER PRIMARY KEY, name TEXT NOT NULL, unit TEXT NOT NULL);
        CREATE TABLE nutrient(
            food_id INTEGER NOT NULL,
            nutrient_id INTEGER NOT NULL,
            amount REAL NOT NULL,
            PRIMARY KEY(food_id, nutrient_id)
        ) WITHOUT ROWID;
        CREATE VIRTUAL TABLE food_fts USING fts5(
            display_name, keywords, description,
            content='',
            tokenize='porter unicode61 remove_diacritics 2',
            prefix='1 2 3'
        );
    """)

    stats = collections.Counter()
    chain_keys = menustat.chain_keys()
    used_nutrients = set()
    next_id = 1
    for f in foods:
        n = nutrients.get(f["fdc_id"], {})
        known_zeros(n, f["source"], f["category"], f["description"], stats)
        m = macros_of(n)
        if m is None:
            stats["skipped_no_macros"] += 1
            continue
        kcal, protein, carbs, fat = m["kcal"], m["protein"], m["carbs"], m["fat"]
        estimated = 0 if pick(n, KCAL) is not None else 1

        override = overrides.get(f["id"], {})
        name, brand = clean_name(f["description"])
        f["brand"] = f["brand"] or brand
        name = (override.get("display_name") or "").strip() or name
        boost = float(override.get("boost") or 0)
        custom = []
        v = verified_by_id.get(f["id"])
        if v:  # verified: its own clean name, extra search words and portions, and ranked up
            name = (v.get("name") or "").strip() or name
            boost = VERIFIED_BOOST + float(v.get("boost") or 0)  # name match decides among them, plus any nudge
            custom = parse_portions(v.get("portions"))
        text = f"{f['description']} {name}"
        keywords = [words for pattern, words in synonyms if pattern.search(text)]
        # Hand-written nicknames (overrides, verified foods) go after a "|", one phrase per comma: a search that
        # is exactly one of them ranks the food as if it were its name (see foodsearch.score).
        phrases = [k for k in (override.get("keywords"), (v or {}).get("keywords")) if (k or "").strip()]
        if phrases:
            keywords.append("| " + ", ".join(k.strip() for k in phrases))
        nicknames = " ".join(keywords)
        if f["brand"]:
            keywords.append(f["brand"])
        niche = 1 if NICHE_PATTERN.search(f"{f['description']} {f['category']}") or NICHE_PATTERN.search(name) else 0

        if v and not f["brand"]:
            f["kind"] = "generic"  # an unbranded SR "Fast foods" item picked as the plain food ("Hamburger, fast food")
        if f["source"] == "sr" and f["kind"] == "restaurant" and f["brand"] and norm(f["brand"]) in chain_keys:
            stats["sr_dropped_menustat_chain"] += 1
            continue
        # FNDDS copies of chain items ("Big Mac (McDonalds)"): MenuStat has the chain's own version.
        chain_suffix = re.search(r"\(([^)]+)\)$", name)
        if f["source"] == "fndds" and chain_suffix and norm(chain_suffix.group(1)) in chain_keys:
            stats["fndds_dropped_menustat_chain"] += 1
            continue

        fid = next_id
        next_id += 1
        fiber, sugar = pick(n, FIBER), pick(n, SUGAR)
        food_portions = custom + [p for p in order_portions(portions.get(f["fdc_id"], []), kcal)
                                  if p[0] not in {c[0] for c in custom}]
        first = (override.get("first_portion") or "").strip()
        if first:  # food_overrides.csv: the portion people actually buy goes first ("1 can or bottle (16 fl oz)")
            moved = [p for p in food_portions if p[0] == first]
            if not moved:
                sys.exit(f"food_overrides.csv: {f['id']} has no portion {first!r}")
            food_portions = moved + [p for p in food_portions if p[0] != first]
        issues = datacheck.issues(kcal, protein, carbs, fat, fiber, sugar, alcohol=n.get(ALCOHOL))
        for code in issues:
            stats[f"issue_{code}"] += 1
        insert_food(db, fid, dict(
            source_id=f["id"], source=f["source"], kind=f["kind"], display_name=name, description=f["description"],
            brand=f["brand"], category=f["category"], niche=niche, boost=boost, keywords=nicknames or None,
            kcal=round(kcal, 2),
            protein=protein, carbs=carbs, fat=fat, fiber=fiber, sugar=sugar, sodium=pick(n, SODIUM),
            kcal_estimated=estimated, issues=",".join(issues) or None), " ".join(keywords), food_portions)
        stats["portions"] += len(food_portions)
        for nid, amount in n.items():
            if nid in COLUMN_IDS or nid not in defs:
                continue
            db.execute("INSERT INTO nutrient VALUES (?,?,?)", (fid, nid, amount))
            used_nutrients.add(nid)
            stats["nutrient_rows"] += 1
        stats[f"foods_{f['source']}"] += 1
        stats[f"kind_{f['kind']}"] += 1

    caffeine_rows = caffeine.Rows("core")
    for r in menustat.load(synonyms):
        fid = next_id
        next_id += 1
        issues = datacheck.issues(r["kcal"], r["protein"], r["carbs"], r["fat"], r["fiber"], r["sugar"],
                                  per_100g=not r["serving_only"])
        for code in issues:
            stats[f"issue_{code}"] += 1
        insert_food(db, fid, dict(
            source_id=r["id"], source=r["source"], kind=r["kind"], display_name=r["name"],
            description=r["description"], brand=r["brand"], brand_aliases=r["brand_aliases"],
            category=r["category"], boost=round(r["boost"], 2), keywords=r["nicknames"] or None,
            kcal=round(r["kcal"], 2),
            protein=round(r["protein"], 3), carbs=round(r["carbs"], 3), fat=round(r["fat"], 3),
            fiber=r["fiber"] and round(r["fiber"], 3), sugar=r["sugar"] and round(r["sugar"], 3),
            sodium=r["sodium"] and round(r["sodium"], 2), serving_only=r["serving_only"], data_year=r["data_year"],
            issues=",".join(issues) or None, verified=0 if issues else r["verified"]),
            r["keywords"], r["portions"])
        hit = caffeine_rows.match(r["brand"], r["name"])
        if hit and hit["brand"] == "*" and r["category"] not in ("Beverages", ""):
            hit = None  # the any-chain soda rows are for drinks only
        if hit:
            grams = 100 if r["serving_only"] else (r["portions"][0][1] if r["portions"] else None)
            label = r["portions"][0][0] if r["portions"] else ""
            amount = caffeine_rows.per_100(hit, grams, r["kcal"], label, r["name"], bool(r["serving_only"]))
            if amount is not None:
                db.execute("INSERT INTO nutrient VALUES (?,?,?)", (fid, CAFFEINE, amount))
                used_nutrients.add(CAFFEINE)
                stats["caffeine_from_list"] += 1
        stats["foods_menustat"] += 1
        stats["kind_restaurant"] += 1
        stats["menustat_serving_only"] += r["serving_only"]
        stats["menustat_weight_dropped"] += r["weight_dropped"]

    unused = caffeine_rows.unused()
    if unused:
        db.close()
        sys.exit("scripts/data/caffeine.csv rows that match no restaurant item:\n  " + "\n  ".join(unused))
    errors = verify(db, verified_rows, nutrients, auto_reference)
    if errors:
        db.close()
        print("Verified foods failed their checks (scripts/data/verified_foods.csv):")
        for e in errors:
            print(f"  {e}")
        sys.exit(1)
    stats["verified"] = db.execute("SELECT COUNT(*) FROM food WHERE verified = 1").fetchone()[0]
    # Another generic food with a verified food's name hides behind it in search (results dedupe by name) and reads as
    # the same food. Rename it in food_overrides.csv ("Broccoli, cooked with fat").
    # Same name and the same numbers is a repeat USDA analysis (Phase 3 merges those); only differing numbers warn.
    clashes = []
    for name, sid, description, *numbers in db.execute("""
            SELECT v.display_name, o.source_id, o.description, v.kcal, v.protein, v.carbs, v.fat,
                   o.kcal, o.protein, o.carbs, o.fat FROM food v
            JOIN food o ON lower(o.display_name) = lower(v.display_name) AND o.id != v.id
            WHERE v.verified = 1 AND o.verified = 0 AND o.kind = 'generic' AND v.kind = 'generic'"""):
        keys = ("kcal", "protein", "carbs", "fat")
        off = datacheck.disagreements(dict(zip(keys, numbers[:4])), dict(zip(keys, numbers[4:])))
        if off:
            clashes.append(f"  {name!r}: {sid} {description} ({', '.join(off)})")
    if clashes:
        print("Unverified foods named like a verified one, with other numbers (rename them in food_overrides.csv):")
        print("\n".join(clashes))

    duplicates = find_duplicates(db)
    db.executemany("UPDATE food SET duplicate_of = ? WHERE id = ?", [(sid, fid) for fid, sid in duplicates.items()])
    stats["duplicates_left_out_of_search"] = len(duplicates)
    db.executemany("INSERT INTO food_fts(rowid, display_name, keywords, description) VALUES (?,?,?,?)",
                   [(fid, *cols) for fid, cols in FTS_ROWS.items() if fid not in duplicates])

    for nid in sorted(used_nutrients):
        name, unit = defs[nid]
        db.execute("INSERT INTO nutrient_def VALUES (?,?,?)", (nid, name, unit))
    db.executemany("INSERT INTO meta VALUES (?,?)", [
        ("schema_version", str(SCHEMA_VERSION)),
        ("sources", "USDA FoodData Central: FNDDS 2024-10-31, SR Legacy 2018-04, Foundation (latest). Public domain. "
                    "MenuStat 2018 (NYC DOHMH), restaurant chains."),
    ])
    db.execute("CREATE INDEX food_kind ON food(kind)")
    db.execute("INSERT INTO food_fts(food_fts) VALUES ('optimize')")
    db.commit()
    db.execute("VACUUM")
    db.close()

    os.makedirs(os.path.dirname(APP_COPY), exist_ok=True)
    shutil.copyfile(OUT, APP_COPY)
    size_mb = os.path.getsize(OUT) / 1_000_000
    total = sum(v for k, v in stats.items() if k.startswith("foods_"))
    print(f"core.sqlite: {total} foods, {size_mb:.1f} MB")
    print(f"  SR items dropped as FNDDS duplicates: {dropped_covered}")
    for k in sorted(stats):
        print(f"  {k}: {stats[k]}")


if __name__ == "__main__":
    main()
