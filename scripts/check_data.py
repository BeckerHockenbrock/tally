#!/usr/bin/env python3
"""Data quality report for the built databases: how many foods fail each scripts/datacheck.py check, by source,
with examples, plus how many foods are verified.

Usage: python3 -I scripts/check_data.py [-v]   (-v: 10 examples per check instead of 3)
"""
import collections
import os
import sqlite3
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import datacheck  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORE = os.path.join(ROOT, "data", "build", "core.sqlite")
BRANDED = os.path.join(ROOT, "data", "build", "branded.sqlite")


def report(name, rows, examples):
    """rows: (source, display_name, brand, kcal, protein, carbs, fat, issues list)."""
    totals, counts, samples = collections.Counter(), collections.Counter(), collections.defaultdict(list)
    for source, display, brand, kcal, protein, carbs, fat, found in rows:
        totals[source] += 1
        for code in found:
            counts[source, code] += 1
            if len(samples[source, code]) < examples:
                samples[source, code].append(f"{display}{f' ({brand})' if brand else ''}: {kcal:g} kcal, "
                                             f"P {protein:g} C {carbs:g} F {fat:g}")
    print(f"\n{name}")
    for source in sorted(totals):
        flagged = sum(counts[source, code] for code in datacheck.ISSUES)
        print(f"  {source}: {totals[source]:,} foods")
        if not flagged:
            print("    no issues")
        for code, text in datacheck.ISSUES.items():
            n = counts[source, code]
            if n:
                print(f"    {code}: {n:,} ({n / totals[source]:.1%}) — {text}")
                for s in samples[source, code]:
                    print(f"        {s}")


def main():
    examples = 10 if "-v" in sys.argv else 3
    core = sqlite3.connect(f"file:{CORE}?mode=ro", uri=True)
    rows = [(src, name, brand, kcal, p, c, f, (issues or "").split(",") if issues else [])
            for src, name, brand, kcal, p, c, f, issues in core.execute(
                "SELECT source, display_name, brand, kcal, protein, carbs, fat, issues FROM food")]
    report("core.sqlite (per 100 g; serving-only restaurant items per serving)", rows, examples)
    print("  Restaurant energy mismatches are mostly drinks with alcohol (MenuStat has no alcohol column) "
          "and items missing fat or protein.")

    verified = core.execute("SELECT kind, COUNT(*) FROM food WHERE verified = 1 GROUP BY kind").fetchall()
    print("\nVerified: " + ", ".join(f"{n} {kind}" for kind, n in verified))

    if os.path.exists(BRANDED):
        branded = sqlite3.connect(f"file:{BRANDED}?mode=ro", uri=True)
        rows = ((src, name, brand, kcal, p, c, f, datacheck.issues(kcal, p, c, f, fiber, sugar))
                for src, name, brand, kcal, p, c, f, fiber, sugar in branded.execute(
                    "SELECT source, display_name, brand, kcal, protein, carbs, fat, fiber, sugar FROM food"))
        report("branded.sqlite (per 100 g, from manufacturers' labels)", rows, examples)
        print("  The pack has no alcohol column, so beer, wine and spirits count as energy mismatches.")


if __name__ == "__main__":
    main()
