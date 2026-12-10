"""Sanity checks for a food's nutrition, shared by build_core_db.py, build_branded_db.py and check_data.py.

`issues()` returns short codes for numbers that can't all be right. A food with issues stays searchable, but it
can never be verified (see verified_foods.csv), and check_data.py lists them so the worst can be fixed.
"""
import re


# Codes, worst first. The text is what check_data.py prints.
ISSUES = {
    "macros_over_100": "more than 100 g of protein + carbs + fat (+ alcohol) in 100 g",
    "kcal_over_900": "more than 900 kcal in 100 g (pure fat is 900)",
    "energy_mismatch": "calories don't match protein, carbs, fat and alcohol (off by > 15% and > 20 kcal)",
    "sugar_over_carbs": "more sugar than carbs",
    "fiber_over_carbs": "more fiber than carbs",
}

# Micronutrient checks (USDA nutrient id → per-100 g amount in the app's unit). Shown by check_data.py; a flagged
# value is kept, since vitamin powders and gummies really can be this concentrated, but it's worth a look.
MICRO_ISSUES = {
    "micro_over_ceiling": "a vitamin, mineral or caffeine amount above anything in USDA's own foods",
    "sat_fat_over_fat": "more saturated fat than total fat",
    "caffeine_without_source": "caffeine in a food whose name has no coffee, tea, cocoa, cola or energy source",
}
# About the highest value in USDA's SR Legacy / FNDDS / Foundation foods, rounded up (e.g. caffeine: dry instant
# tea, 5,714 mg; vitamin D: cod liver oil, 250 µg; vitamin E: wheat germ oil, ~150 mg).
MICRO_CEILINGS = {
    1057: 6000, 1258: 100, 1253: 3500, 1087: 8000, 1089: 150, 1090: 1000, 1091: 10000, 1092: 17000, 1095: 120,
    1103: 2000, 1106: 35000, 1162: 3000, 1114: 300, 1109: 200, 1185: 2000, 1165: 25, 1166: 20, 1167: 130,
    1175: 10, 1178: 100, 1190: 6000,
}
# Grams of the nutrient per unit the app stores it in: a stored amount above 100 g per 100 g is impossible.
MICRO_GRAMS_PER_UNIT = {1258: 1, 1106: 1e-6, 1114: 1e-6, 1185: 1e-6, 1103: 1e-6, 1178: 1e-6, 1190: 1e-6}  # rest: mg
# Whole words (plural too) that name a caffeine source: "tea" must not match "steak". Ingredients decide the known
# zeros in build_core_db.py; coffee-shop words ("roast", "brewed") would also block "pot roast", so only the report
# (micro_issues) adds them.
_WORDS = (r"coffee|espresso|latte|mocha|cappuccino|macchiato|frappuccino|americano|cold brew|java|tea|chai|matcha"
          r"|cocoa|cacao|chocolate|choc|fudge|brownie|tiramisu|cola|pepsi|coke|dr\.? pepper|mountain dew|mtn dew"
          r"|energy|guarana|mate|yerba|kola|caffeine|caffeinated|pre-?workout")
CAFFEINE_INGREDIENT_RE = re.compile(rf"\b(?:{_WORDS})(?:s|es)?\b", re.I)
CAFFEINE_SOURCE_RE = re.compile(rf"\b(?:{_WORDS}|roast|brewed|decaf|nitro|mello yello|barq'?s|refreshers?|pink drink|frappuccino|dew|flat white|misto|clover|doubleshot)(?:s|es)?\b", re.I)


def micro_possible(nutrient_id, amount):
    """False for an amount no food can have: negative, or more than 100 g of the nutrient in 100 g."""
    return amount >= 0 and amount * MICRO_GRAMS_PER_UNIT.get(nutrient_id, 1e-3) <= 100


def micro_issues(micros, fat=None, name=""):
    """Issue codes (see MICRO_ISSUES) for one food's micronutrients per 100 g. micros: {nutrient id: amount}."""
    found = []
    if any(amount > MICRO_CEILINGS.get(nid, float("inf")) for nid, amount in micros.items()):
        found.append("micro_over_ceiling")
    sat = micros.get(1258)
    if sat is not None and fat is not None and sat > fat + 0.5:
        found.append("sat_fat_over_fat")
    if (micros.get(1057) or 0) > 1 and not CAFFEINE_SOURCE_RE.search(name):
        found.append("caffeine_without_source")
    return found


ENERGY_TOLERANCE = 0.15  # USDA's food-specific Atwater factors and label rounding both move kcal ~5-10%
ENERGY_TOLERANCE_KCAL = 20  # absolute floor, so low-calorie foods (rounded to 5 kcal on labels) pass


def energy_ok(kcal, protein, carbs, fat, fiber=None, alcohol=None):
    """Whether kcal agrees with 4/4/9 (+ 7 for alcohol), counting fiber at either 4 or 2 kcal/g: US labels and
    USDA count it as carbs (4), but many products use 2 kcal/g for fiber, and some foods are mostly fiber."""
    base = 4 * protein + 9 * fat + 7 * (alcohol or 0)
    fiber = min(fiber or 0, carbs)
    tolerance = max(ENERGY_TOLERANCE_KCAL, ENERGY_TOLERANCE * max(kcal, 1))
    for carb_kcal in (4 * carbs, 4 * (carbs - fiber) + 2 * fiber):
        if abs(kcal - (base + carb_kcal)) <= tolerance:
            return True
    return False


def disagreements(a, b):
    """How two foods' numbers per 100 g differ beyond what counts as the same food: kcal by more than 10% (and
    10 kcal), protein, carbs or fat by more than 10% (and 1 g). a, b: dicts with kcal, protein, carbs, fat.
    Returns ["kcal 274 vs 206", ...]; empty when they agree."""
    out = []
    for key, floor in (("kcal", 10), ("protein", 1), ("carbs", 1), ("fat", 1)):
        x, y = a[key], b[key]
        if abs(x - y) > max(floor, 0.10 * max(x, y)):
            out.append(f"{key} {x:g} vs {y:g}")
    return out


def issues(kcal, protein, carbs, fat, fiber=None, sugar=None, alcohol=None, per_100g=True):
    """Issue codes for one food. per_100g=False for serving-only foods (numbers are per serving, so the
    per-100 g limits don't apply)."""
    found = []
    if per_100g:
        if protein + carbs + fat + (alcohol or 0) > 102:
            found.append("macros_over_100")
        if kcal > 902:
            found.append("kcal_over_900")
    if not energy_ok(kcal, protein, carbs, fat, fiber, alcohol):
        found.append("energy_mismatch")
    if sugar is not None and sugar > carbs + 0.5:
        found.append("sugar_over_carbs")
    if fiber is not None and fiber > carbs + 0.5:
        found.append("fiber_over_carbs")
    return found
