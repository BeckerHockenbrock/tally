"""Reference implementation of Tally's food search ranking.

The Swift `FoodSearch` (M3) must port this exactly. scripts/eval_search.py and the Swift
golden test both run scripts/data/search_golden.tsv against it, so keep the two in sync.

Pipeline:
  1. Tokenize the query. Every token must match (AND); the last token is a prefix match,
     so results update as you type ("chick" → chicken).
  2. FTS5 picks up to 2000 candidates by bm25 (display_name weighted over keywords and description).
     If an AND query finds nothing, retry with OR.
  3. Rerank the candidates with the features in `score()`.
"""
import re
import sqlite3

TOKEN_RE = re.compile(r"[a-z0-9%]+")
CANDIDATES = 2000  # rerank (nearly) every match; bm25 alone is too flat for common words
SOURCE_PRIOR = {"fndds": 1.0, "foundation": 0.4, "sr": 0.0}
NICHE_WORDS = {"baby", "babyfood", "infant", "formula", "toddler"}
SUBSTITUTE_WORDS = {"meatless", "imitation", "substitute", "vegetarian", "vegan", "replacement"}


def tokens(text):
    return TOKEN_RE.findall(text.lower().replace("'", ""))


def singular(word):
    if len(word) > 4 and word.endswith("ies"):
        return word[:-3] + "y"
    if len(word) > 3 and word.endswith(("ches", "shes", "sses", "toes")):
        return word[:-2]
    if len(word) > 3 and word.endswith("s") and not word.endswith("ss"):
        return word[:-1]
    return word


def fts_query(words, prefix_last, op=" "):
    parts = [f'"{w}"' for w in words]
    if prefix_last:
        parts[-1] += "*"
    return op.join(parts)


def word_match(q, word, is_prefix):
    """1.0 for the same word (ignoring plurals), 0.6 for a prefix of the word being typed, else 0."""
    if singular(word) == singular(q):
        return 1.0
    if is_prefix and word.startswith(q):
        return 0.6
    return 0.0


def score(row, query_words, prefix_last, bm25_position):
    name = row["display_name"]
    name_words = tokens(name)
    if not name_words:
        return -100.0
    n = len(query_words)
    is_prefix = [prefix_last and i == n - 1 for i in range(n)]
    matched = sum(max(word_match(q, w, is_prefix[i]) for w in name_words) for i, q in enumerate(query_words))
    s = 3.0 * matched / n

    # Head noun: the first word of the name ("Egg, whole" beats "Eggnog" and "Noodles, egg").
    first = name_words[0]
    head = word_match(query_words[0], first, is_prefix[0])
    if head == 0:
        head = 0.5 * max(word_match(q, first, is_prefix[i]) for i, q in enumerate(query_words))
    s += 3.0 * head

    # The name's first segment is exactly the query: "Banana, raw" beats "Banana split".
    segment = [singular(w) for w in tokens(name.split(",")[0])]
    if segment == [singular(q) for q in query_words]:
        s += 2.0

    # The plain form of a food: "Pear, raw" beats "Pear, dried"; "Broccoli, cooked" beats "Broccoli, pickled".
    segments = [seg.strip().lower() for seg in name.split(",")]
    if len(segments) == 2 and segments[1] in {"raw", "cooked"}:
        s += 0.6

    # Shorter, more generic names first.
    s -= 0.15 * max(0, len(name_words) - n)
    s += SOURCE_PRIOR.get(row["source"], 0.0)
    s += row["boost"]

    # Baby food, odd cuts ("Chicken, back")...: buried for one-word queries, fine once you're specific.
    if row["niche"] and n == 1 and not NICHE_WORDS.intersection(query_words):
        s -= 6.0
    # "Chicken, meatless" only when you ask for a substitute.
    if SUBSTITUTE_WORDS.intersection(name_words) and not SUBSTITUTE_WORDS.intersection(query_words):
        s -= 1.5
    if row["kind"] == "restaurant":
        # Only boost a chain when its whole name is typed ("burger king", not "burger").
        brand = [w for w in tokens(row["brand"] or "") if w not in {"s", "the"}]
        if brand and all(any(word_match(q, b, False) for q in query_words) for b in brand):
            s += 3.0
        else:
            s -= 3.0

    s += 1.0 * bm25_position  # 1.0 for FTS's best match, ~0 for its worst candidate
    return s


def search(db, query, limit=25):
    words = tokens(query)
    if not words:
        return []
    prefix_last = not query.endswith(" ")
    db.row_factory = sqlite3.Row
    sql = f"""
        SELECT f.*, bm25(food_fts, 10.0, 4.0, 1.0) AS bm
        FROM food_fts JOIN food f ON f.id = food_fts.rowid
        WHERE food_fts MATCH ?
        ORDER BY bm LIMIT {CANDIDATES}
    """
    candidates = db.execute(sql, (fts_query(words, prefix_last),)).fetchall()
    if not candidates and len(words) > 1:
        candidates = db.execute(sql, (fts_query(words, prefix_last, " OR "),)).fetchall()
    total = max(1, len(candidates) - 1)
    ranked = sorted(
        ((score(r, words, prefix_last, 1 - i / total), r) for i, r in enumerate(candidates)),
        key=lambda pair: -pair[0],
    )
    results, seen = [], set()
    for s, r in ranked:
        key = (r["display_name"].lower(), r["brand"])
        if key in seen:  # USDA has a few exact-duplicate names; show the best-scored one.
            continue
        seen.add(key)
        results.append(dict(r) | {"score": round(s, 2)})
        if len(results) == limit:
            break
    return results
