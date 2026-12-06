"""Sanity checks for a food's nutrition, shared by build_core_db.py, build_branded_db.py and check_data.py.

`issues()` returns short codes for numbers that can't all be right. A food with issues stays searchable, but it
can never be verified (see verified_foods.csv), and check_data.py lists them so the worst can be fixed.
"""

# Codes, worst first. The text is what check_data.py prints.
ISSUES = {
    "macros_over_100": "more than 100 g of protein + carbs + fat (+ alcohol) in 100 g",
    "kcal_over_900": "more than 900 kcal in 100 g (pure fat is 900)",
    "energy_mismatch": "calories don't match protein, carbs, fat and alcohol (off by > 15% and > 20 kcal)",
    "sugar_over_carbs": "more sugar than carbs",
    "fiber_over_carbs": "more fiber than carbs",
}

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
