"""MenuStat (NYC DOHMH, 2018) → restaurant foods for build_core_db.py.

Run scripts/fetch_menustat.sh first. Every item becomes a `restaurant` food whose brand is the chain.
MenuStat gives nutrition per serving and a weight for only ~40% of items, so items without one are
stored "serving only": a nominal 100 g serving, no g/oz units in the app.

scripts/data/restaurant_overrides.csv tweaks items (name, boost, keywords) or adds current ones with
nutrition from the chain's own site.
"""
import csv
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CSV_PATH = os.path.join(ROOT, "data", "raw", "menustat", "menustat_2018.csv")
OVERRIDES = os.path.join(ROOT, "scripts", "data", "restaurant_overrides.csv")
DATA_YEAR = 2018

# MenuStat chain name → (display name, aliases). An alias is a phrase; typing all its words counts as
# typing the chain ("cfa sandwich"). The display name always counts too. Avoid single generic words
# ("noodles", "sonic" is fine) that would also match ordinary queries.
CHAINS = {
    "7 Eleven": ("7-Eleven", ["7eleven", "seven eleven"]),
    "Applebee's": ("Applebee's", ["applebee"]),
    "Arby's": ("Arby's", ["arby"]),
    "Auntie Anne's": ("Auntie Anne's", ["auntie anne"]),
    "BJ's Restaurant & Brewhouse": ("BJ's Restaurant", ["bjs"]),
    "Baskin Robbins": ("Baskin-Robbins", ["baskin"]),
    "Bob Evans": ("Bob Evans", []),
    "Bojangles": ("Bojangles", ["bojangle"]),
    "Bonefish Grill": ("Bonefish Grill", ["bonefish"]),
    "Boston Market": ("Boston Market", []),
    "Burger King": ("Burger King", ["bk"]),
    "California Pizza Kitchen": ("California Pizza Kitchen", ["cpk"]),
    "Captain D's": ("Captain D's", ["captain d"]),
    "Carl's Jr.": ("Carl's Jr.", ["carls"]),
    "Carrabba's Italian Grill": ("Carrabba's Italian Grill", ["carrabbas"]),
    "Casey's General Store": ("Casey's", ["caseys general store"]),
    "Checker's Drive-In/Rallys": ("Checkers & Rally's", ["checkers", "rallys"]),
    "Chick-Fil-A": ("Chick-fil-A", ["cfa", "chickfila", "chick fil a"]),
    "Chili's": ("Chili's", ["chilis"]),
    "Chipotle": ("Chipotle", []),
    "Chuck E. Cheese": ("Chuck E. Cheese", ["chuck e cheese"]),
    "Church's Chicken": ("Church's Chicken", ["churchs"]),
    "Ci Ci's Pizza": ("Cicis Pizza", ["cicis"]),
    "Culver's": ("Culver's", ["culvers"]),
    "Dairy Queen": ("Dairy Queen", ["dq"]),
    "Del Taco": ("Del Taco", []),
    "Denny's": ("Denny's", ["dennys"]),
    "Dickey's Barbeque Pit": ("Dickey's Barbecue Pit", ["dickeys"]),
    "Dominos": ("Domino's", ["dominos"]),
    "Dunkin' Donuts": ("Dunkin'", ["dunkin", "dunkins"]),
    "Einstein Bros": ("Einstein Bros. Bagels", ["einstein"]),
    "El Pollo Loco": ("El Pollo Loco", []),
    "Famous Dave's": ("Famous Dave's", ["famous daves"]),
    "Firehouse Subs": ("Firehouse Subs", ["firehouse"]),
    "Five Guys": ("Five Guys", ["5 guys"]),
    "Friendly's": ("Friendly's", ["friendlys"]),
    "Frisch's Big Boy": ("Frisch's Big Boy", ["frischs"]),
    "Golden Corral": ("Golden Corral", []),
    "Hardee's": ("Hardee's", ["hardees"]),
    "Hooters": ("Hooters", []),
    "IHOP": ("IHOP", []),
    "In-N-Out Burger": ("In-N-Out Burger", ["in n out", "innout"]),
    "Jack in the Box": ("Jack in the Box", ["jitb"]),
    "Jamba Juice": ("Jamba", ["jamba juice"]),
    "Jason's Deli": ("Jason's Deli", ["jasons deli"]),
    "Jersey Mike's Subs": ("Jersey Mike's", ["jersey mikes"]),
    "Jimmy John's": ("Jimmy John's", ["jimmy johns", "jj"]),
    "Joe's Crab Shack": ("Joe's Crab Shack", ["joes crab shack"]),
    "KFC": ("KFC", ["kentucky fried chicken"]),
    "Krispy Kreme": ("Krispy Kreme", ["krispy"]),
    "Krystal": ("Krystal", []),
    "Little Caesars": ("Little Caesars", ["little caesar", "little ceasars"]),
    "Long John Silver's": ("Long John Silver's", ["long john silvers", "ljs"]),
    "LongHorn Steakhouse": ("LongHorn Steakhouse", ["longhorn"]),
    "Marco's Pizza": ("Marco's Pizza", ["marcos"]),
    "McAlister's Deli": ("McAlister's Deli", ["mcalisters"]),
    "McDonald's": ("McDonald's", ["mcd", "mcds", "mcdonald", "maccas"]),
    "Moe's Southwest Grill": ("Moe's Southwest Grill", ["moes"]),
    "Noodles & Company": ("Noodles & Company", ["noodles and company", "noodles co"]),
    "O'Charley's": ("O'Charley's", ["ocharleys"]),
    "Olive Garden": ("Olive Garden", []),
    "On the Border": ("On The Border", ["otb"]),
    "Outback Steakhouse": ("Outback Steakhouse", ["outback"]),
    "PF Chang's": ("P.F. Chang's", ["pf changs", "pf chang"]),
    "Panda Express": ("Panda Express", ["panda"]),
    "Panera Bread": ("Panera Bread", ["panera"]),
    "Papa John's": ("Papa John's", ["papa johns"]),
    "Papa Murphy's": ("Papa Murphy's", ["papa murphys"]),
    "Perkins": ("Perkins", []),
    "Pizza Hut": ("Pizza Hut", ["pizzahut"]),
    "Popeyes": ("Popeyes", ["popeye"]),
    "Potbelly Sandwich Shop": ("Potbelly", ["potbelly sandwich shop"]),
    "Qdoba": ("Qdoba", []),
    "Raising Cane's": ("Raising Cane's", ["canes", "raising canes"]),  # not in MenuStat 2018: overrides only
    "Quiznos": ("Quiznos", ["quizno"]),
    "Red Lobster": ("Red Lobster", []),
    "Red Robin": ("Red Robin", []),
    "Romano's Macaroni Grill": ("Romano's Macaroni Grill", ["macaroni grill"]),
    "Round Table Pizza": ("Round Table Pizza", ["round table"]),
    "Ruby Tuesday": ("Ruby Tuesday", []),
    "Sbarro": ("Sbarro", []),
    "Shake Shack": ("Shake Shack", ["shakeshack"]),  # not in MenuStat 2018: overrides only
    "Sheetz": ("Sheetz", []),
    "Sonic": ("Sonic", []),
    "Starbucks": ("Starbucks", ["sbux", "starbuck"]),
    "Steak 'N Shake": ("Steak 'n Shake", ["steak n shake", "steaknshake"]),
    "Subway": ("Subway", []),
    "TGI Friday's": ("TGI Fridays", ["fridays", "tgif"]),
    "Taco Bell": ("Taco Bell", ["tbell", "tacobell"]),
    "The Capital Grille": ("The Capital Grille", ["capital grille"]),
    "Tim Hortons": ("Tim Hortons", ["tims", "tim horton"]),
    "Wawa": ("Wawa", []),
    "Wendy's": ("Wendy's", ["wendy"]),
    "Whataburger": ("Whataburger", []),
    "White Castle": ("White Castle", []),
    "Wingstop": ("Wingstop", []),
    "Yard House": ("Yard House", []),
    "Zaxby's": ("Zaxby's", ["zaxbys"]),
}

NAME_FIXES = [
    (re.compile(r"\bw/o\b", re.I), "without"),
    (re.compile(r"\bw/\s*", re.I), "with "),
    (re.compile(r"\bChick[- ]Fil[- ]a\b", re.I), "Chick-fil-A"),
    (re.compile(r"\s+"), " "),
]
# Combo meals bundle a drink and side; rank them under the item itself ("big mac" → Big Mac).
MEAL_RE = re.compile(r"\b(value meal|happy meal|kids? meal|combo meal|meal with)\b", re.I)
KIDS_RE = re.compile(r"\bkids?\b", re.I)
# The usual size comes first among a drink's or side's sizes.
DEFAULT_SIZE_RE = re.compile(r", (medium|grande|regular)$", re.I)
UNIT_GRAMS = {"g": 1.0, "oz": 28.3495, "fl oz": 29.5735, "ml": 1.0}


def num(value):
    try:
        x = float(value)
    except (TypeError, ValueError):
        return None
    return x if x == x and x >= 0 else None


def clean_item_name(name):
    for pattern, repl in NAME_FIXES:
        name = pattern.sub(repl, name)
    return name.strip(" ,")


def household_label(text):
    """"1 Slice" → "1 slice", "4 McNuggets" stays; size words ("Large") are already in the item name."""
    text = (text or "").split(";")[0].strip()
    if not re.match(r"^\d", text) or text.lower() in {"1 serving", "1 each"}:
        return None
    return " ".join(w.lower() if len(w) > 1 and w[1:].islower() else w for w in text.split())


def serving(r):
    """Returns (label, grams, serving_only)."""
    size, unit = num(r["serving_size"]), (r["serving_size_unit"] or "").strip()
    grams = size * UNIT_GRAMS[unit] if size and unit in UNIT_GRAMS else None
    label = household_label(r["serving_size_household"])
    if not label:
        category = r["food_category"]
        label = "1 drink" if category == "Beverages" else "1 burger" if category == "Burgers" else "1 serving"
    if grams and unit != "g":
        label += f" ({size:g} {unit})"
    return label, grams or 100.0, grams is None


def slug(text):
    return "-".join(re.findall(r"[a-z0-9]+", text.lower().replace("'", "")))


def chain_info(menustat_name):
    display, aliases = CHAINS.get(menustat_name, (menustat_name, []))
    return display, aliases


def load_overrides():
    """restaurant_overrides.csv rows; see the header of that file."""
    if not os.path.exists(OVERRIDES):
        return []
    with open(OVERRIDES, newline="", encoding="utf-8") as f:
        rows = list(csv.DictReader(line for line in f if not line.startswith("#")))
    for r in rows:
        r["regex"] = re.compile(f"(?:{r['item_match'].strip()})$", re.I)
    return rows


def load(synonyms=()):
    """Restaurant foods as dicts ready for build_core_db.py (nutrients per 100 g).
    synonyms: (regex, keywords) pairs from synonyms.tsv, matched against item names."""
    if not os.path.exists(CSV_PATH):
        raise SystemExit("Missing data/raw/menustat/menustat_2018.csv. Run scripts/fetch_menustat.sh first.")
    overrides = load_overrides()
    by_display = {v[0]: k for k, v in CHAINS.items()}
    foods, seen = [], set()

    def add(item_id, chain, name, description, category, label, grams, serving_only, per_serving, flags,
            year=DATA_YEAR, verified=0):
        display, aliases = chain_info(chain)
        key = (display, name.lower())
        if key in seen:
            return
        seen.add(key)
        boost = 0.0
        if MEAL_RE.search(name):
            boost -= 1.0
        if flags.get("kids") or KIDS_RE.search(name):
            boost -= 2.0
        if DEFAULT_SIZE_RE.search(name):
            boost += 0.5
        keywords = [words for pattern, words in synonyms if pattern.search(name)]
        for o in overrides:
            if o["chain"].strip() in (chain, display) and o["regex"].match(name):
                name = (o.get("display_name") or "").strip() or name
                boost += float(o.get("boost") or 0)
                if (o.get("keywords") or "").strip():
                    keywords.append(o["keywords"].strip())
        # A stated weight lighter than the item's own protein + carbs + fat, or than its calories allow (9 kcal/g),
        # is wrong ("18" for an 18 fl oz drink read as grams): log it per serving instead.
        weight_dropped = 0
        macro_grams = sum(per_serving[k] or 0 for k in ("protein", "carbs", "fat"))
        if not serving_only and (macro_grams > grams * 1.02 or per_serving["kcal"] > grams * 9.02):
            serving_only, grams, weight_dropped = True, 100.0, 1
        factor = 100.0 / grams
        foods.append(dict(
            id=item_id, source=item_id.split(":")[0], kind="restaurant", name=name,
            description=description or name, brand=display, brand_aliases="|".join(aliases), category=category,
            boost=boost, nicknames=" ".join(keywords), keywords=" ".join(keywords + [display] + aliases),
            data_year=year,
            serving_only=1 if serving_only else 0, portions=[(label, round(grams, 2))],
            verified=verified, weight_dropped=weight_dropped,
            **{k: (v * factor if v is not None else None) for k, v in per_serving.items()},
        ))

    with open(CSV_PATH, newline="", encoding="utf-8") as f:
        for r in csv.DictReader(f):
            values = {k: num(r[c]) for k, c in [("kcal", "calories"), ("protein", "protein"),
                                                ("carbs", "carbohydrates"), ("fat", "total_fat"),
                                                ("fiber", "dietary_fiber"), ("sugar", "sugar"), ("sodium", "sodium")]}
            if any(values[k] is None for k in ("kcal", "protein", "carbs", "fat")):
                continue
            label, grams, serving_only = serving(r)
            add(f"menustat:{r['menu_item_id']}", r["restaurant"], clean_item_name(r["item_name"]), r["item_description"],
                r["food_category"], label, grams, serving_only, values, {"kids": r["kids_meal"] == "1"})

    # Override rows with nutrition add current items (per serving, from the chain's own site; source "chain").
    for o in overrides:
        if not (o.get("kcal") or "").strip():
            continue
        chain = by_display.get(o["chain"].strip(), o["chain"].strip())
        grams = num(o.get("serving_grams"))
        values = {k: num(o.get(k)) for k in ("kcal", "protein", "carbs", "fat", "fiber", "sugar", "sodium")}
        name = (o.get("display_name") or "").strip() or o["item_match"].strip()
        seen.discard((chain_info(chain)[0], name.lower()))
        foods[:] = [x for x in foods if not (x["brand"] == chain_info(chain)[0] and x["name"].lower() == name.lower())]
        year = int(num(o.get("year")) or DATA_YEAR)
        # Current numbers copied from the chain's own nutrition guide, with the guide named: verified.
        verified = 1 if year >= 2025 and (o.get("source") or "").strip() else 0
        # Stable id from chain + name, so diary entries keep pointing at the same food as rows are added.
        add(f"chain:{slug(chain_info(chain)[0])}/{slug(name)}", chain, name, name, "", (o.get("serving_label") or "1 serving").strip(),
            grams or 100.0, grams is None, values, {}, year, verified)
    return foods


def chain_keys():
    """Normalized names and aliases of every MenuStat chain, for dropping USDA's copies of the same chains."""
    keys = set()
    for display, aliases in CHAINS.values():
        for phrase in [display] + aliases:
            keys.add(" ".join(re.findall(r"[a-z0-9%]+", phrase.lower().replace("'", ""))))
    return keys
