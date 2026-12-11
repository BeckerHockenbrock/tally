"""Which black-and-white icon each food gets.

The rules live in Tally/Resources/food_icon_words.tsv and food_icon_categories.tsv; the app reads the same files
(Tally/Features/Shared/FoodIcon.swift runs these same steps). This file checks them and reports coverage:

    python3 -I scripts/food_icons.py            # golden set + coverage of core.sqlite (and the grocery pack, if built)
    python3 -I scripts/food_icons.py "Big Mac"  # which icon a name gets

Matching, in order:
1. The name: lowercase, accents and apostrophes dropped, "&" read as "and", "(...)" dropped, anything that isn't a
   letter, digit or comma read as a space. Split at commas into parts; each part stops at a word like "with".
2. The first part with a phrase in the word table wins. Inside a part, the phrase ending furthest right wins, then
   the longest. A word matches a phrase word as written, without a final "s" or "es", or with "ies" read as "y".
3. Else the food's category (exact match). Else "chain" for restaurant items (the app draws the chain's initial),
   else "food" (a fork and knife).
"""
import csv
import os
import re
import sqlite3
import sys
import unicodedata
from collections import Counter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RESOURCES = os.path.join(ROOT, "Tally", "Resources")
WORDS = os.path.join(RESOURCES, "food_icon_words.tsv")
CATEGORIES = os.path.join(RESOURCES, "food_icon_categories.tsv")
GOLDEN = os.path.join(ROOT, "scripts", "data", "icon_golden.tsv")

# A part of the name stops at these: what follows describes how it's served, not what it is.
STOP_WORDS = {"with", "w", "without", "in", "on", "for", "from", "topped", "made", "prepared", "served", "plus"}
MAX_PHRASE = 5
FALLBACK = "food"
CHAIN = "chain"


def _rows(path):
    with open(path, encoding="utf-8") as f:
        for n, line in enumerate(f, 1):
            line = line.rstrip("\n")
            if not line.strip() or line.startswith("#"):
                continue
            parts = line.split("\t")
            if len(parts) != 2:
                raise ValueError(f"{os.path.basename(path)}:{n}: expected two tab-separated columns")
            yield n, parts[0].strip(), parts[1].strip()


def load():
    """(phrases, categories): {tuple of words: icon} and {category: icon}. Raises on a phrase listed twice."""
    phrases = {}
    for n, icon, listed in _rows(WORDS):
        for raw in listed.split(","):
            words = tuple(normalize(raw).replace(",", " ").split())
            if not words:
                continue
            if len(words) > MAX_PHRASE:
                raise ValueError(f"food_icon_words.tsv:{n}: '{raw}' is longer than {MAX_PHRASE} words")
            if words in phrases and phrases[words] != icon:
                raise ValueError(f"food_icon_words.tsv:{n}: '{raw}' is already {phrases[words]}")
            phrases[words] = icon
    categories = {}
    for n, category, icon in _rows(CATEGORIES):
        if category in categories:
            raise ValueError(f"food_icon_categories.tsv:{n}: '{category}' is listed twice")
        categories[category] = icon
    return phrases, categories


def normalize(text):
    text = unicodedata.normalize("NFKD", text.lower())
    text = "".join(c for c in text if not unicodedata.combining(c))
    text = re.sub(r"\([^)]*\)", " ", text)
    text = text.replace("&", " and ").replace("'", "").replace("’", "")
    return re.sub(r"[^a-z0-9,]+", " ", text)


def forms(word):
    """The ways a name's word can match a phrase word."""
    out = {word}
    if len(word) > 3 and word.endswith("ies"):
        out.add(word[:-3] + "y")
    if len(word) > 3 and word.endswith("es"):
        out.add(word[:-2])
    if len(word) > 2 and word.endswith("s") and not word.endswith("ss"):
        out.add(word[:-1])
    return out


def parts(name):
    """The name's comma parts as word lists, each cut at its first stop word, empty parts left out."""
    out = []
    for part in normalize(name).split(","):
        words = []
        for w in part.split():
            if w in STOP_WORDS:
                break
            words.append(w)
        if words:
            out.append(words)
    return out


def by_last_word(phrases):
    """{last word: [(phrase, icon), ...]} in table order, so a part is matched from its words, not the whole table."""
    out = {}
    for phrase, icon_key in phrases.items():
        out.setdefault(phrase[-1], []).append((phrase, icon_key))
    return out


def match_part(words, by_last):
    """The icon of the phrase ending furthest right in `words`, the longest one on a tie; None if none matches."""
    word_forms = [forms(w) for w in words]
    for end in range(len(words), 0, -1):
        best = None
        for form in sorted(word_forms[end - 1]):
            for phrase, icon_key in by_last.get(form, ()):
                n = len(phrase)
                if n <= end and (best is None or n > len(best[0])) and \
                        all(phrase[i] in word_forms[end - n + i] for i in range(n - 1)):
                    best = (phrase, icon_key)
        if best:
            return best[1]
    return None


def icon(name, category=None, restaurant=False, rules=None):
    by_last, categories = rules or RULES
    for words in parts(name):
        found = match_part(words, by_last)
        if found:
            return found
    if category and category in categories:
        return categories[category]
    return CHAIN if restaurant else FALLBACK


def tier(name, category, restaurant, rules=None):
    """"name", "category" or "fallback": which step gave the icon."""
    by_last, categories = rules or RULES
    if any(match_part(words, by_last) for words in parts(name)):
        return "name"
    if category and category in categories:
        return "category"
    return "fallback"


_phrases, _categories = load()
RULES = (by_last_word(_phrases), _categories)


def golden():
    with open(GOLDEN, encoding="utf-8") as f:
        rows = [r for r in csv.reader(f, delimiter="\t") if r and not r[0].startswith("#")]
    failures = []
    for r in rows:
        name, category, restaurant, expected = r[0], r[1] or None, r[2] == "1", r[3]
        got = icon(name, category, restaurant)
        if got != expected:
            failures.append(f"  {name!r}: expected {expected}, got {got}")
    print(f"Golden: {len(rows) - len(failures)} of {len(rows)} right")
    for line in failures:
        print(line)
    return not failures


def coverage(path, label):
    if not os.path.exists(path):
        print(f"{label}: not built, skipped")
        return
    db = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
    has_dup = "duplicate_of" in {r[1] for r in db.execute("PRAGMA table_info(food)")}
    rows = db.execute(f"SELECT display_name, category, kind, {'verified' if has_dup else '0'} FROM food"
                      + (" WHERE duplicate_of IS NULL" if has_dup else ""))
    tiers, icons, unmatched_verified, unmatched_words = Counter(), Counter(), [], Counter()
    by_kind = {}
    for name, category, kind, verified in rows:
        restaurant = kind == "restaurant"
        t = tier(name, category, restaurant)
        tiers[t] += 1
        by_kind.setdefault(kind, Counter())[t] += 1
        icons[icon(name, category, restaurant)] += 1
        if t != "name":
            if verified:
                unmatched_verified.append(name)
            first = parts(name)
            if first:
                unmatched_words[first[0][-1]] += 1
    total = sum(tiers.values())
    print(f"\n{label}: {total:,} foods")
    for kind, c in sorted(by_kind.items()):
        n = sum(c.values())
        print(f"  {kind:<10} name {c['name'] / n:6.1%} · category {c['category'] / n:6.1%} · "
              f"fallback {c['fallback'] / n:6.1%}  ({n:,})")
    print("  Most used icons: " + ", ".join(f"{k} {v:,}" for k, v in icons.most_common(12)))
    if unmatched_verified:
        print(f"  Verified foods whose name matches no word ({len(unmatched_verified)}): "
              + "; ".join(sorted(unmatched_verified)[:40]))
    print("  Commonest last words of unmatched names: "
          + ", ".join(f"{w} {n}" for w, n in unmatched_words.most_common(30)))


def main():
    if len(sys.argv) > 1:
        for name in sys.argv[1:]:
            print(f"{name} → {icon(name)}")
        return
    ok = golden()
    coverage(os.path.join(RESOURCES, "core.sqlite"), "core.sqlite")
    coverage(os.path.join(ROOT, "data", "build", "branded.sqlite"), "Grocery pack")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
