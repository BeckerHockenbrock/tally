"""scripts/data/caffeine.csv: caffeine from makers' published numbers, for build_core_db.py and build_branded_db.py.

`Rows(target)` loads the rows for one database; `match(brand, name)` returns the matching row (first wins) and marks
it used; `unused()` lists rows that matched nothing, which the builds treat as an error.
"""
import csv
import os
import re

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
            r["hits"] = 0
            self.rows.append(r)

    def match(self, brand, name):
        for r in self.rows:
            if (brand or "").lower() == r["brand"].lower() and r["regex"].fullmatch(name or ""):
                r["hits"] += 1
                return r
        return None

    def per_100(self, row, serving_grams):
        """Caffeine per 100 g (or ml): the row's mg over its serving, else over the food's own serving."""
        amount = row["serving_ml"] or serving_grams
        return round(row["mg"] / amount * 100, 2) if amount else None

    def unused(self):
        return [f"{r['brand']}: {r['item_match']}" for r in self.rows if not r["hits"]]
