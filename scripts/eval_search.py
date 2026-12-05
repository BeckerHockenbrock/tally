#!/usr/bin/env python3
"""Run the golden search queries against core.sqlite and report hit rates.

Uses data/build/branded.sqlite too when it exists (scripts/build_branded_db.py), and then also runs
scripts/data/search_golden_branded.tsv.

Also checks numbers, not just names: for each food in scripts/data/verified_foods.csv with a query, whether the
top result for that query has the verified food's numbers (scripts/datacheck.py `disagreements`).

Usage:
  python3 -I scripts/eval_search.py            # summary + failures
  python3 -I scripts/eval_search.py -v         # every query with its top 5
  python3 -I scripts/eval_search.py "chicken"  # top 15 for one ad-hoc query
"""
import os
import re
import sqlite3
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import datacheck  # noqa: E402
import foodsearch  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DB = os.path.join(ROOT, "data", "build", "core.sqlite")
BRANDED_DB = os.path.join(ROOT, "data", "build", "branded.sqlite")
GOLDEN = os.path.join(ROOT, "scripts", "data", "search_golden.tsv")
GOLDEN_BRANDED = os.path.join(ROOT, "scripts", "data", "search_golden_branded.tsv")
VERIFIED = os.path.join(ROOT, "scripts", "data", "verified_foods.csv")
TARGET_TOP3 = 0.90


def load_golden(path):
    cases = []
    with open(path, encoding="utf-8") as f:
        for line in f:
            if not line.strip() or line.startswith("#"):
                continue
            query, pattern = line.rstrip("\n").split("\t")[:2]
            cases.append((query, re.compile(pattern, re.I)))
    return cases


def check_numbers(db, branded, verbose):
    """How often the top result for a verified food's query has that food's numbers. Returns (right, total)."""
    import csv
    with open(VERIFIED, newline="", encoding="utf-8") as f:
        rows = [r for r in csv.DictReader(line for line in f if not line.startswith("#")) if r["query"].strip()]
    db.row_factory = sqlite3.Row
    right, wrong = 0, []
    for r in rows:
        food = db.execute("SELECT * FROM food WHERE source_id = ?", (r["source_id"].strip(),)).fetchone()
        results = foodsearch.search(db, r["query"].strip(), branded=branded)
        if food is None or not results:
            wrong.append((r["query"], food, results[:1], ["no result"]))
            continue
        off = datacheck.disagreements(dict(results[0]), dict(food))
        if off:
            wrong.append((r["query"], food, results[:1], off))
        else:
            right += 1
    if wrong:
        print("\nTop result has the wrong numbers (per 100 g, top result vs verified food):")
        for query, food, top, off in wrong:
            top_name = top[0]["display_name"] if top else "nothing"
            print(f"  {query!r}: {top_name} vs {food['display_name'] if food else '?'} ({', '.join(off)})")
    elif verbose:
        print("\nEvery verified query's top result has the right numbers.")
    return right, len(rows)


def show(results, n):
    for r in results[:n]:
        print(f"      {r['score']:6.2f}  {r['display_name']}  [{r['brand'] or r['source']}]"
              + ("  (branded)" if r["kind"] == "branded" else ""))


def main():
    db = sqlite3.connect(f"file:{DB}?mode=ro", uri=True)
    branded = sqlite3.connect(f"file:{BRANDED_DB}?mode=ro", uri=True) if os.path.exists(BRANDED_DB) else None
    args = [a for a in sys.argv[1:] if a != "-v"]
    if args:
        show(foodsearch.search(db, " ".join(args), branded=branded), 15)
        return
    verbose = "-v" in sys.argv
    cases = load_golden(GOLDEN)
    if branded is not None:
        cases += load_golden(GOLDEN_BRANDED)
    top1 = top3 = 0
    failures = []
    slowest = (0, "")
    for query, pattern in cases:
        start = time.perf_counter()
        results = foodsearch.search(db, query, branded=branded)
        elapsed = (time.perf_counter() - start) * 1000
        slowest = max(slowest, (elapsed, query))
        names = [r["display_name"] for r in results]
        hit = next((i for i, name in enumerate(names[:3]) if pattern.search(name)), None)
        top1 += hit == 0
        top3 += hit is not None
        if hit is None:
            failures.append((query, pattern.pattern, results))
        if verbose:
            print(f"{'OK ' if hit is not None else 'XX '} {query!r} → /{pattern.pattern}/")
            show(results, 5)
    n = len(cases)
    if failures and not verbose:
        print("Failures:")
        for query, pattern, results in failures:
            print(f"  {query!r} expected /{pattern}/")
            show(results, 3)
    print(f"\n{n} queries · top-1 {top1 / n:.0%} · top-3 {top3 / n:.0%} (target {TARGET_TOP3:.0%})"
          f" · slowest {slowest[0]:.0f} ms ({slowest[1]!r})")
    right, total = check_numbers(db, branded, verbose)
    print(f"Right numbers: {right} of {total} verified queries ({right / total:.0%}) have the verified food's numbers "
          f"in the top result")
    sys.exit(0 if top3 / n >= TARGET_TOP3 else 1)


if __name__ == "__main__":
    main()
