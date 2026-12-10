"""scripts/data/caffeine.csv: caffeine from makers' published numbers, for build_core_db.py and build_branded_db.py.

`Rows(target)` loads the rows for one database; `match(brand, name)` returns the matching row (first wins) and marks
it used; `unused()` lists rows that matched nothing, which the builds treat as an error.
"""
import csv
import os
import re

FLOZ_RE = re.compile(r"(\d+(?:\.\d+)?)\s*(?:fl\.?\s*)?oz\b", re.I)
LITER_RE = re.compile(r"(\d+(?:\.\d+)?)\s*(?:liters?|litres?|L)\b", re.I)
GRAMS_PER_FLOZ = 29.5735


def ounces(*texts):
    """Fluid ounces stated in a portion label or name ("1 drink (20 fl oz)", "Pepsi, 2 Liter"), else None."""
    for text in texts:
        m = FLOZ_RE.search(text or "")
        if m:
            return float(m.group(1))
        m = LITER_RE.search(text or "")
        if m:
            return float(m.group(1)) * 33.814
    return None
PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "data", "caffeine.csv")


class Rows:
    def __init__(self, target):
        with open(PATH, newline="", encoding="utf-8") as f:
            lines = [line for line in f if not line.startswith("#")]
        self.rows = []
        for r in csv.DictReader(lines):
            if r["target"] != target:
                continue
            r["regex"] = re.compile(r["item_match"], re.I)
            r["mg"] = float(r["mg"])
            r["serving_ml"] = float(r["serving_ml"]) if (r.get("serving_ml") or "").strip() else None
            r["basis"] = (r.get("basis") or "").strip()
            r["hits"] = 0
            self.rows.append(r)

    def match(self, brand, name):
        for r in self.rows:
            if r["brand"] in ("*", brand or "") or (brand or "").lower() == r["brand"].lower():
                if not r["regex"].fullmatch(name or ""):
                    continue
                r["hits"] += 1
                return r
        return None

    def per_100(self, row, serving_grams, kcal_per_100=None, label="", name="", serving_only=False):
        """Caffeine per 100 g (or ml). basis "kcal=N": mg per N kcal of the drink, so a cup the chain counts as part
        ice gets the caffeine of the soda actually in it; "floz=N": mg per N fl oz of the cup size in the food's
        portion label ("1 drink (20 fl oz)"); "per100": mg is already per 100 g (USDA's average for that kind of drink),
        and a serving-only item (stored per serving) needs its cup size; blank: the row's mg in its serving_ml, else in
        the food's own serving."""
        basis, _, n = row["basis"].partition("=")
        if basis == "kcal":
            return round(row["mg"] / float(n) * kcal_per_100, 2) if kcal_per_100 else None
        if basis == "floz":
            oz = ounces(label, name)
            return round(row["mg"] / float(n) * oz / serving_grams * 100, 2) if oz and serving_grams else None
        if basis == "per100":
            if not serving_only:
                return row["mg"]
            oz = ounces(label, name)
            return round(row["mg"] * oz * GRAMS_PER_FLOZ / 100, 2) if oz else None
        amount = row["serving_ml"] or serving_grams
        return round(row["mg"] / amount * 100, 2) if amount else None

    def unused(self):
        return [f"{r['brand']}: {r['item_match']}" for r in self.rows if not r["hits"]]
