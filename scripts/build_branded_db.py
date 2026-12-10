#!/usr/bin/env python3
"""Build the downloadable grocery-brand pack (branded.sqlite) from USDA FoodData Central Branded Foods.

Run scripts/fetch_branded.sh first. The CSVs are read straight from the zip (unzipped they are ~3 GB).

Keeps US products that are not discontinued and have a UPC, calories and macros. One record per UPC (the
newest FDC record wins); sizes of the same product share one food, and the `barcode` table maps every UPC. Schema matches core.sqlite (see build_core_db.py) plus a `upc` column, so the
app searches both with the same code. Ids start at BRANDED_ID_BASE so they never collide with core ids.
source_id is "branded:<upc>", stable across USDA releases (fdc_ids are not).

Output: data/build/branded.sqlite and data/build/branded_pack.json (release name, size and SHA-256, which the
app checks after downloading the pack). Only Python's standard library is used.

Publishing (scripts/publish_branded.sh) uploads the pack as a GitHub Release asset and only then copies the manifest
into Tally/Resources, so the app never points at a pack that isn't online yet.

Usage: python3 -I scripts/build_branded_db.py [--limit N]   (N products, for a quick test build)
"""
import collections
import csv
import hashlib
import io
import json
import os
import re
import sqlite3
import sys
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import datacheck  # noqa: E402
import caffeine  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, "data", "raw")
BUILD = os.path.join(ROOT, "data", "build")
OUT = os.path.join(BUILD, "branded.sqlite")
MANIFEST = os.path.join(BUILD, "branded_pack.json")
ZIP_PREFIX = "FoodData_Central_branded_food_csv_"

# 3: micronutrient columns n<USDA id> on food (see MICROS).
SCHEMA_VERSION = 3
# Bumped when the pack is rebuilt from the same USDA release with a better build: the app treats a new release
# name as an update, and it names the GitHub release tag ("branded-2026-10-29.2").
PACK_REVISION = 5
BRANDED_ID_BASE = 10_000_000
KCAL, PROTEIN, FAT, CARBS, FIBER, SUGAR, SODIUM = 1008, 1003, 1004, 1005, 1079, 2000, 1093
NUTRIENT_COLUMNS = {KCAL: 0, PROTEIN: 1, FAT: 2, CARBS: 3, FIBER: 4, SUGAR: 5, SODIUM: 6}
KCAL_ALT = {2047: 0, 2048: 0}  # Atwater energy, used only when 1008 is missing
# Label micronutrients kept per product, as food columns n<id> (per 100 g; NULL when the label doesn't list it).
# Each covers ~45-90% of products except caffeine (~0.1%, kept because it's cheap when NULL). Units match the
# app (Micronutrient.swift): g for saturated fat, µg for vitamins A and D, mg for the rest.
SAT_FAT, CHOLESTEROL, CALCIUM, IRON, POTASSIUM, VITAMIN_C, VITAMIN_D, VITAMIN_A, CAFFEINE = (
    1258, 1253, 1087, 1089, 1092, 1162, 1114, 1106, 1057)
MICROS = [SAT_FAT, CHOLESTEROL, CALCIUM, IRON, POTASSIUM, VITAMIN_C, VITAMIN_D, VITAMIN_A, CAFFEINE]
VITAMIN_D_IU = 1110  # most labels give vitamin D in IU: 1 IU = 0.025 µg, exactly
# Sodas and teas top out near 20 mg/100 ml (energy drinks ~65); a label above this is a typo and is dropped.
SODA_TEA_CAFFEINE_MAX = 70
SODA_TEA_RE = re.compile(r"\b(?:cola|coke|pepsi|soda|tea|lemonade|dr\.? pepper|root beer)\b", re.I)
NOT_SODA_TEA_RE = re.compile(r"energy|stick|powder|mix|concentrate|shot|coffee|espresso|bags?|leaves|loose|instant|matcha", re.I)
# Grocery categories sold ready to drink: the only ones scripts/data/caffeine.csv's any-brand (*) rows apply to.
READY_TO_DRINK = {"Iced & Bottle Tea", "Other Drinks", "Soda", "Energy, Protein & Muscle Recovery Drinks", "Sport Drinks",
                  "Non Alcoholic Beverages - Ready to Drink", "Non Alcoholic Beverages  Ready to Drink", "Water"}  # not "Coffee": mostly grounds and instant
# Vitamin A in IU (1104) is left out: IU → µg RAE depends on the form (retinol 0.3, beta-carotene 0.05 or 0.3).
csv.field_size_limit(10_000_000)

SMALL_WORDS = {"a", "an", "and", "as", "at", "by", "for", "in", "of", "on", "or", "the", "to", "with"}
KEEP_UPPER = {"bbq", "usa", "us", "ii", "iii", "xl", "xxl", "bpa", "gmo", "dha", "pb", "uht", "nyc"}
UNIT_WORDS = {
    "tbsp": "tbsp", "tbs": "tbsp", "tablespoon": "tbsp", "tablespoons": "tbsp",
    "tsp": "tsp", "teaspoon": "tsp", "teaspoons": "tsp",
    "onz": "oz", "oz": "oz", "ounce": "oz", "ounces": "oz", "fl": "fl", "grm": "g", "mlt": "ml",
}


def find_zip():
    for name in sorted(os.listdir(RAW), reverse=True):
        if name.startswith(ZIP_PREFIX) and name.endswith(".zip"):
            return os.path.join(RAW, name)
    sys.exit("Missing the USDA Branded zip in data/raw. Run scripts/fetch_branded.sh first.")


def member(z, filename):
    for info in z.infolist():
        if info.filename.endswith("/" + filename) or info.filename == filename:
            return info
    sys.exit(f"{filename} not found in {z.filename}")


def csv_rows(z, filename):
    with z.open(member(z, filename)) as raw:
        yield from csv.DictReader(io.TextIOWrapper(raw, encoding="utf-8", newline=""))


def num(value):
    try:
        x = float(value)
    except (TypeError, ValueError):
        return None
    return x if x == x and x >= 0 else None


def normalize_upc(value):
    """Digits only, without leading zeros: UPC-A "012345678905", EAN-13 "0012345678905" and GTIN-14 match."""
    digits = re.sub(r"\D", "", value or "").lstrip("0")
    return digits if 6 <= len(digits) <= 14 else None


def nice_case(text):
    """"ULTRA-FILTERED REDUCED FAT MILK, 2%" → "Ultra-Filtered Reduced Fat Milk, 2%". Text that already has
    lowercase letters is mostly left alone (brands like "fairlife" are lowercase on purpose)."""
    text = re.sub(r"\s+", " ", (text or "").strip())
    letters = [c for c in text if c.isalpha()]
    if letters and sum(c.islower() for c in letters) > len(letters) * 0.3:
        return text[:1].upper() + text[1:]

    def word(m):
        w = m.group(0)
        lower = w.lower()
        if lower in KEEP_UPPER:
            return w.upper()
        if lower in SMALL_WORDS and m.start() > 0:
            return lower
        return lower[:1].upper() + lower[1:]
    return re.sub(r"[A-Za-z][A-Za-z']*", word, text)


SIZE_RE = re.compile(
    r"^(\d+(\.\d+)?\s*-?\s*(fl\.?\s*oz|oz|ounces?|lbs?|pounds?|liters?|litres?|l|ml|g|grams?|kg|ct|count|pk|"
    r"pack|packs|pc|pcs|pieces?|servings?|bars?|cans?|bottles?)\.?|(\d+\s*x\s*)?\d+(\.\d+)?\s*(fl\.?\s*oz|oz|ml|g))$", re.I)


def tidy_segments(name):
    """Drops package sizes ("2 Liters", "52 Fl. Oz.") and segments that only repeat earlier words
    ("Vanilla Coffee Creamer, Vanilla")."""
    name = re.sub(r"(\w)- (\w)", r"\1-\2", name)  # "Ultra- Filtered"
    parts = [p.strip() for p in re.split(r",| - ", name) if p.strip()]
    kept, words = [], set()
    for i, part in enumerate(parts):
        part_words = set(re.findall(r"[a-z0-9]+", part.lower()))
        if i > 0 and (SIZE_RE.match(part) or (part_words and part_words <= words)):
            continue
        kept.append(part)
        words |= part_words
    return ", ".join(kept)


LEADING_SIZE_RE = re.compile(r"^\.?\d+(\.\d+)?\s*(fl\.?\s*oz|oz|ml|g|ct|lb)\.?\s+", re.I)
TRAILING_SIZE_RE = re.compile(r"\s+\d+(\.\d+)?\s*(fl\.?\s*oz|oz|ml|g|ct|lbs?|l)\.?$", re.I)
PACKAGE_RE = re.compile(r"\s+(cans?|bottles?|jars?|bags?|boxe?s?|cartons?|pouch(es)?|tubs?|packs?|multipack)$", re.I)


def clean_name(description, brand):
    """Product name without a leading copy of the brand ("CHOBANI GREEK YOGURT" → "Greek Yogurt"), a leading
    size (".75Oz Doritos Nacho") or a trailing package word ("Diet Coke Cans")."""
    name = tidy_segments(nice_case(description))
    name = LEADING_SIZE_RE.sub("", name)
    if " " in name:
        name = PACKAGE_RE.sub("", name)
        name = TRAILING_SIZE_RE.sub("", name)
    if brand:
        b = re.escape(brand.strip())
        stripped = re.sub(rf"^{b}(?:'s)?[\s,:\-®™]*", "", name, flags=re.I).strip(" ,-")
        if " " in stripped:  # "Doritos Nacho" stays; "Chobani Greek Yogurt" → "Greek Yogurt"
            name = stripped[:1].upper() + stripped[1:]
    return name.strip(" ,")


def brand_of(r):
    brand = (r.get("brand_name") or "").strip() or (r.get("brand_owner") or "").strip()
    if not brand or brand.lower() in {"not a branded item", "none", "n/a", "unbranded"}:
        return None
    return nice_case(brand)


def plain_serving(label):
    """A serving worth borrowing from another record of the same barcode: it names an amount ("3/4 cup (27g)"),
    not the "1 serving" fallback, and isn't for a child's age."""
    return bool(label) and label != "1 serving" and not AGE_RE.search(label)


WITH_MILK_RE = re.compile(r"\s*(\+|\bwith\b|\bw/).*\bmilk\b.*$", re.I)


def serving_label(r, grams):
    """("1 cup", 240 g) → "1 cup"; a ml serving says so: "1 cup (240 ml)". None if there's no usable serving."""
    text = (r.get("household_serving_fulltext") or "").strip().lower()
    text = re.sub(r"\s+", " ", text)
    # USDA joins a qualifier on after a bar: "11 chips | about", "15 crackers | null", "1 muffin | approx.".
    text = text.split("|", 1)[0].strip(" ,(")
    if WITH_MILK_RE.search(text):
        # "3/4 cup with 1/2 cup skim milk": the label's nutrients are for the cereal alone, but some products give
        # the weight with the milk (150 g). A dry cereal serving is well under 100 g; otherwise there's no serving.
        if grams >= 100:
            return None
        text = WITH_MILK_RE.sub("", text)
    words = [UNIT_WORDS.get(w, w) for w in text.split(" ")] if text else []
    text = " ".join(words)
    if not re.match(r"^(\d|½|¼|¾|one\b)", text) or len(text) > 40:
        text = "1 serving"
    unit = (r.get("serving_size_unit") or "").strip().lower()
    if unit in {"ml", "mlt"} and "(" not in text:
        text += f" ({grams:g} ml)"
    return text


COMPANY_WORDS = {"inc", "llc", "co", "company", "corp", "corporation", "ltd", "foods", "food", "brands", "sales",
                 "the", "usa", "us", "na", "international", "products", "group", "holdings"}
SIZE_PHRASE_RE = re.compile(r"\b(family|value|party|share|sharing|king|club|mega|jumbo|snack|fun|bulk|bonus|big)"
                            r"[\s-]+(size|sized|pack|bag)\b", re.I)


def words(text):
    return [w[:-1] if len(w) > 3 and w.endswith("s") and not w.endswith("ss") else w
            for w in re.findall(r"[a-z0-9%]+", (text or "").lower().replace("'", ""))]


def same_product_key(brand, name):
    """Brand without company words, plus the name's words in any order without a size phrase: "Cheerios Cereal,
    Family Size" by "General Mills" and "Cheerios Cereal" by "General Mills Sales Inc." share a key."""
    brand_key = " ".join(w for w in words(brand) if w not in COMPANY_WORDS)
    return brand_key, " ".join(sorted(set(words(SIZE_PHRASE_RE.sub(" ", name)))))


def same_numbers(a, b):
    """kcal and macros per 100 g as close as label rounding allows between sizes of one product: 5% (or 1 unit),
    or more for small servings, since a label rounds to the whole gram and the nearest 10 kcal per serving
    (3 g of protein in a 20 g serving is anywhere from 12.5 to 17.5 g per 100 g)."""
    grams = min([m["grams"] for m in (a, b) if m["grams"]] or [100.0])
    slack = {"kcal": 500 / grams, "protein": 50 / grams, "carbs": 50 / grams, "fat": 50 / grams}
    return all(abs(a[k] - b[k]) <= max(1.0, 0.05 * max(a[k], b[k]), slack[k]) for k in slack)


AGE_RE = re.compile(r"\bages?\b|\byears?\b|\byrs?\b|toddler|\bkids?\b|child", re.I)


def representative(group):
    """The record that stands for a product sold in several sizes: one whose serving isn't for a child's age
    ("3/4 cup (20g) (age 1-3 years)"), the serving most of its sizes print (a single-serve pouch shouldn't set
    the serving for the box), then the newest record."""
    servings = collections.Counter((m["label"], m["grams"]) for m in group
                                   if m["grams"] and not AGE_RE.search(m["label"]))
    common = servings.most_common(1)[0][0] if servings else None
    return max(group, key=lambda m: (bool(m["grams"]) and not AGE_RE.search(m["label"] or ""),
                                     (m["label"], m["grams"]) == common, m["fdc_id"]))


def label_micros(raw, fat, stats):
    """{nutrient id: amount per 100 g} from a product's label values (MICROS slots, then vitamin D in IU).
    Vitamin D in µg wins over IU. Drops impossible amounts and saturated fat above total fat (a label typo)."""
    if not raw:
        return {}
    out = {i: raw[k] for k, i in enumerate(MICROS) if raw[k] is not None}
    if VITAMIN_D not in out and raw[-1] is not None:
        out[VITAMIN_D] = raw[-1] * 0.025
        stats["vitamin_d_from_iu"] += 1
    for i, amount in list(out.items()):
        if not datacheck.micro_possible(i, amount):
            del out[i]
            stats["micro_impossible_dropped"] += 1
    if out.get(SAT_FAT) is not None and fat is not None and out[SAT_FAT] > fat + 0.5:
        del out[SAT_FAT]
        stats["sat_fat_over_fat_dropped"] += 1
    return {i: label_round(a) for i, a in out.items()}


def label_round(x):
    """Labels are rounded anyway; whole numbers also store smaller (SQLite keeps integral REALs as integers)."""
    return round(x) if x >= 10 else round(x, 1) if x >= 1 else round(x, 3)


def main():
    limit = int(sys.argv[sys.argv.index("--limit") + 1]) if "--limit" in sys.argv else None
    path = find_zip()
    usda_release = re.search(r"(\d{4}-\d{2}-\d{2})", os.path.basename(path)).group(1)
    release = usda_release + (f".{PACK_REVISION}" if PACK_REVISION > 1 else "")
    z = zipfile.ZipFile(path)
    stats = collections.Counter()

    # 1. Product rows: one per UPC, newest fdc_id wins.
    products = {}
    plain = {}  # upc → (fdc_id, label, grams): the newest record of that barcode with a plain serving
    for r in csv_rows(z, "branded_food.csv"):
        stats["branded_rows"] += 1
        if (r.get("discontinued_date") or "").strip():
            stats["skip_discontinued"] += 1
            continue
        country = (r.get("market_country") or "").strip()
        if country and country not in {"United States", "US"}:
            stats["skip_not_us"] += 1
            continue
        upc = normalize_upc(r.get("gtin_upc"))
        if not upc:
            stats["skip_no_upc"] += 1
            continue
        fdc_id = int(r["fdc_id"])
        grams = num(r.get("serving_size"))
        unit = (r.get("serving_size_unit") or "").strip().lower()
        if unit not in {"g", "grm", "ml", "mlt"} or not grams or grams > 5000:
            grams = None
        label = serving_label(r, grams) if grams else None
        if plain_serving(label) and fdc_id > plain.get(upc, (0,))[0]:
            plain[upc] = (fdc_id, label, grams)
        if upc in products and products[upc]["fdc_id"] > fdc_id:
            stats["dup_upc"] += 1
            continue
        stats["dup_upc"] += upc in products
        products[upc] = dict(
            fdc_id=fdc_id, upc=upc, brand=brand_of(r), owner=nice_case(r.get("brand_owner") or ""),
            subbrand=nice_case(r.get("subbrand_name") or ""), category=(r.get("branded_food_category") or "").strip(),
            grams=grams if label else None, label=label,
            with_milk=bool(grams) and not label and bool(WITH_MILK_RE.search(r.get("household_serving_fulltext") or "")),
        )
    # The newest record sometimes loses a serving an older record of the same barcode printed: weighed with the
    # milk ("3/4 cup with 1/2 cup skim milk", 150 g; older records: "3/4 cup (27g)"), missing, or a name instead
    # of an amount ("Frosted Cheerios", 36 g; older: "1 cup (36g)"). Borrow the older one: whenever the newest
    # has none, and for a "1 serving" fallback only when the grams agree.
    for upc, p in products.items():
        older = plain.get(upc)
        if not older or plain_serving(p["label"]):
            continue
        if p["label"] is None or abs(older[2] - p["grams"]) < 0.5:
            p["label"], p["grams"] = older[1], older[2]
            stats["serving_from_older_record"] += 1
    by_fdc = {p["fdc_id"]: p for p in products.values()}
    if limit:
        by_fdc = dict(sorted(by_fdc.items())[-limit:])
    print(f"{len(by_fdc)} products with a UPC", flush=True)

    # 2. Descriptions.
    for r in csv_rows(z, "food.csv"):
        p = by_fdc.get(int(r["fdc_id"]))
        if p:
            p["description"] = r["description"]

    # 3. Nutrients (per 100 g). food_nutrient.csv has ~25M rows: parse only the columns needed.
    wanted = {str(k): v for k, v in (NUTRIENT_COLUMNS | {k: 7 for k in KCAL_ALT}).items()}
    micro_slot = {str(k): i for i, k in enumerate(MICROS)} | {str(VITAMIN_D_IU): len(MICROS)}
    values, micro_values = {}, {}
    with z.open(member(z, "food_nutrient.csv")) as raw:
        lines = io.TextIOWrapper(raw, encoding="utf-8", newline="")
        header = next(csv.reader([next(lines)]))
        i_fdc, i_nid, i_amount = header.index("fdc_id"), header.index("nutrient_id"), header.index("amount")
        for line in lines:
            parts = line.rstrip("\r\n").replace('"', "").split(",")
            if len(parts) <= i_amount:
                continue
            slot = wanted.get(parts[i_nid])
            mslot = micro_slot.get(parts[i_nid]) if slot is None else None
            if slot is None and mslot is None:
                continue
            fdc_id = int(parts[i_fdc])
            if fdc_id not in by_fdc:
                continue
            amount = num(parts[i_amount])
            if amount is None:
                continue
            if mslot is not None:
                m = micro_values.get(fdc_id)
                if m is None:
                    m = micro_values[fdc_id] = [None] * (len(MICROS) + 1)
                m[mslot] = amount
                continue
            v = values.get(fdc_id)
            if v is None:
                v = values[fdc_id] = [None] * 8
            v[slot] = amount
    print(f"nutrients for {len(values)} products", flush=True)

    # 4. Write the pack.
    os.makedirs(BUILD, exist_ok=True)
    if os.path.exists(OUT):
        os.remove(OUT)
    db = sqlite3.connect(OUT)
    db.executescript(f"""
        PRAGMA user_version = {SCHEMA_VERSION};
        PRAGMA page_size = 4096;
        CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE food(
            id INTEGER PRIMARY KEY,
            source_id TEXT NOT NULL UNIQUE,   -- "branded:<upc>"
            source TEXT NOT NULL,             -- branded
            kind TEXT NOT NULL,               -- branded
            display_name TEXT NOT NULL,
            description TEXT NOT NULL,        -- original USDA description
            brand TEXT,
            brand_aliases TEXT,               -- "|"-separated phrases that also name the brand
            category TEXT,
            niche INTEGER NOT NULL DEFAULT 0,
            boost REAL NOT NULL DEFAULT 0,
            keywords TEXT,
            kcal REAL NOT NULL, protein REAL NOT NULL, carbs REAL NOT NULL, fat REAL NOT NULL,
            fiber REAL, sugar REAL, sodium REAL,
            kcal_estimated INTEGER NOT NULL DEFAULT 0,
            serving_only INTEGER NOT NULL DEFAULT 0,
            data_year INTEGER,
            {", ".join(f"n{i} REAL" for i in MICROS)}
        );
        -- Every UPC, including other sizes of a product stored once ("Diet Coke" 12 fl oz, 2 L...).
        CREATE TABLE barcode(
            upc TEXT PRIMARY KEY,             -- digits without leading zeros
            food_id INTEGER NOT NULL
        ) WITHOUT ROWID;
        CREATE TABLE portion(
            food_id INTEGER NOT NULL REFERENCES food(id),
            seq INTEGER NOT NULL,
            label TEXT NOT NULL,
            grams REAL NOT NULL,
            PRIMARY KEY(food_id, seq)
        ) WITHOUT ROWID;
        CREATE VIRTUAL TABLE food_fts USING fts5(
            display_name, keywords, description,
            content='',
            tokenize='porter unicode61 remove_diacritics 2',
            prefix='1 2 3'
        );
    """)
    # Rows worth keeping, then sizes of the same product grouped (see same_product_key).
    groups = {}
    for fdc_id, p in sorted(by_fdc.items()):
        v = values.get(fdc_id)
        description = (p.get("description") or "").strip()
        if not v or not description:
            stats["skip_no_data"] += 1
            continue
        kcal, protein, fat, carbs, fiber, sugar, sodium, kcal_alt = v
        if protein is None or fat is None or carbs is None:
            stats["skip_no_macros"] += 1
            continue
        estimated = 0
        if kcal is None:
            kcal, estimated = (kcal_alt, 0) if kcal_alt is not None else (protein * 4 + carbs * 4 + fat * 9, 1)
        # Label typos: more than 100 g of macros in 100 g, or more energy than pure fat.
        if protein + fat + carbs > 105 or kcal > 950 or (kcal == 0 and protein + fat + carbs > 5):
            stats["skip_implausible"] += 1
            continue
        name = clean_name(description, p["brand"])
        if not name:
            stats["skip_no_name"] += 1
            continue
        row = p | dict(name=name, description=description, kcal=kcal, protein=protein, carbs=carbs, fat=fat,
                       fiber=fiber, sugar=sugar, sodium=sodium, estimated=estimated,
                       micros=label_micros(micro_values.get(fdc_id), fat, stats))
        if p["with_milk"] and p["grams"] and kcal < 250:
            # A dry serving borrowed for a record weighed with the milk only fits if the numbers per 100 g are the
            # cereal's alone (about 350-420 kcal), not cereal and milk together.
            row["grams"] = row["label"] = None
            stats["milk_serving_dropped"] += 1
        bucket = groups.setdefault(same_product_key(p["brand"], name), [])
        for group in bucket:
            if same_numbers(group[0], row):
                group.append(row)
                break
        else:
            bucket.append([row])

    caffeine_rows = caffeine.Rows("branded")
    next_id = BRANDED_ID_BASE + 1
    for bucket in groups.values():
        for group in bucket:
            p = representative(group)
            if (p["micros"].get(CAFFEINE, 0) > SODA_TEA_CAFFEINE_MAX and SODA_TEA_RE.search(p["name"])
                    and not NOT_SODA_TEA_RE.search(p["name"])):
                p["micros"] = {k: v for k, v in p["micros"].items() if k != CAFFEINE}  # a label typo (383 mg/100 ml)
                stats["caffeine_label_dropped"] += 1
            hit = caffeine_rows.match(p["brand"], p["name"])
            if hit and hit["brand"] == "*" and p["category"] not in READY_TO_DRINK:
                hit = None  # USDA drink averages fit drinks as sold, not grounds, tea bags, powders or creamers
            if hit and CAFFEINE not in p["micros"]:  # a label that lists caffeine wins
                p["micros"] = p["micros"] | {CAFFEINE: caffeine_rows.per_100(hit, None)}
                stats["caffeine_from_list"] += 1
            stats["same_product_other_size"] += len(group) - 1
            brand = p["brand"]
            aliases = [a for a in {p["owner"], p["subbrand"]} if a and brand and a.lower() != brand.lower()]
            fid = next_id
            next_id += 1
            db.executemany("INSERT INTO barcode VALUES (?,?)", [(m["upc"], fid) for m in group])
            db.execute(
                "INSERT INTO food(id, source_id, source, kind, display_name, description, brand, brand_aliases,"
                " category, kcal, protein, carbs, fat, fiber, sugar, sodium, kcal_estimated, serving_only, data_year, "
                + ", ".join(f"n{i}" for i in MICROS) + ")"
                " VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?" + ",?" * len(MICROS) + ")",
                (fid, f"branded:{p['upc']}", "branded", "branded", p["name"], p["description"], brand,
                 "|".join(sorted(aliases)) or None, p["category"] or None,
                 round(p["kcal"], 2), round(p["protein"], 3), round(p["carbs"], 3), round(p["fat"], 3),
                 *(x if x is None else round(x, 3) for x in (p["fiber"], p["sugar"])),
                 p["sodium"] if p["sodium"] is None else round(p["sodium"], 2), p["estimated"], 0, None,
                 *(p["micros"].get(i) for i in MICROS)))
            stats["with_micros"] += bool(p["micros"])
            if p["grams"]:
                db.execute("INSERT INTO portion VALUES (?,?,?,?)", (fid, 0, p["label"], round(p["grams"], 2)))
                stats["with_serving"] += 1
            fts_keywords = " ".join(x for x in [brand, *aliases] if x)
            db.execute("INSERT INTO food_fts(rowid, display_name, keywords, description) VALUES (?,?,?,?)",
                       (fid, p["name"], fts_keywords, p["category"]))
            stats["foods"] += 1

    unused = caffeine_rows.unused()
    if unused and not limit:
        sys.exit("scripts/data/caffeine.csv rows that match no grocery product:\n  " + "\n  ".join(unused))
    db.executemany("INSERT INTO meta VALUES (?,?)", [
        ("schema_version", str(SCHEMA_VERSION)),
        ("pack", "branded"),
        ("release", release),
        ("sources", f"USDA FoodData Central Branded Foods {release}. Public domain."),
        ("foods", str(stats["foods"])),
    ])
    db.execute("INSERT INTO food_fts(food_fts) VALUES ('optimize')")
    db.commit()
    db.execute("VACUUM")
    db.close()

    size = os.path.getsize(OUT)
    sha = hashlib.sha256()
    with open(OUT, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            sha.update(chunk)
    if not limit:
        with open(MANIFEST, "w", encoding="utf-8") as f:
            json.dump({"release": release, "schemaVersion": SCHEMA_VERSION, "foods": stats["foods"],
                       "bytes": size, "sha256": sha.hexdigest()}, f, indent=2)
            f.write("\n")
    print(f"branded.sqlite: {stats['foods']} foods, {size / 1_000_000:.1f} MB")
    for k in sorted(stats):
        print(f"  {k}: {stats[k]}")


if __name__ == "__main__":
    main()
