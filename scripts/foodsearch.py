"""Reference implementation of Tally's food search ranking.

The Swift `FoodSearch` (M3) must port this exactly. scripts/eval_search.py and the Swift
golden test both run scripts/data/search_golden.tsv against it, so keep the two in sync.

Pipeline:
  1. Tokenize the query. Every token must match (AND); the last token is a prefix match,
     so results update as you type ("chick" → chicken).
  2. FTS5 picks candidates by bm25 (display_name weighted over keywords and description): up to 2000
     generic foods plus up to 500 restaurant items, so the ~25k chain items can't crowd out generics,
     plus up to 500 grocery products from the branded pack (branded.sqlite) when it's installed.
     The pack gets `branded_fts_query()`: a lone 1-2 letter word is matched whole, not as a prefix.
     If an AND query finds nothing, retry with OR.
  3. Rerank the candidates with the features in `score()`.
"""
import re
import sqlite3

TOKEN_RE = re.compile(r"[a-z0-9%]+")
CANDIDATES = 2000  # rerank (nearly) every match; bm25 alone is too flat for common words
RESTAURANT_CANDIDATES = 500
BRANDED_CANDIDATES = 500
BRANDED_KINDS = {"restaurant", "branded"}  # ranked by whether their chain or brand is named
SOURCE_PRIOR = {"fndds": 1.0, "foundation": 0.4, "sr": 0.0}
QUERY_STOP_WORDS = {"and", "with", "of"}  # "mac and cheese" = "Mac & Cheese"; also slow in FTS
STOP_BRAND_WORDS = {"s", "the"} | QUERY_STOP_WORDS
NICHE_WORDS = {"baby", "babyfood", "infant", "formula", "toddler"}
SUBSTITUTE_WORDS = {"meatless", "imitation", "substitute", "vegetarian", "vegan", "replacement"}
USAGE_BOOST = 5.0  # points for a food you log all the time (usage 1.0) that fully matches the query
PERSONAL_LIMIT = 5  # most of your own foods listed first ("Your foods"), ahead of the normal ranking
# Words that don't make a product a variant: category nouns and default flavors. A named brand's product whose name is
# only these, the brand and the query ("Cheerios Cereal", "Lay's Regular", "Pringles Crisps Original") is its plain
# product (see plain_product_first).
PLAIN_PRODUCT_WORDS = {"cereal", "cookie", "cookies", "cracker", "crackers", "chip", "chips", "crisp",
                       "crisps", "bar", "bars", "snack", "snacks", "potato", "tortilla", "candy", "original",
                       "regular", "classic", "plain", "the"}
DEFAULT_FLAVOR_WORDS = {"original", "regular", "classic", "plain"}  # name a plain product that doesn't repeat its brand
PLAIN_PRODUCT_WINDOW = 100  # how far down the ranking a brand's plain product is looked for
BRAND_LIMIT = 2  # brands and chains not named in a query about a generic food, before the generic foods run out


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


BRANDED_MIN_PREFIX = 3  # shortest lone word prefix-matched against the branded pack


def branded_fts_query(words, prefix_last, op=" "):
    """The branded pack's FTS query, or None to skip the pack. A lone 1-2 letter word being typed matches
    100k-300k products as a prefix ("b*", "br*"), and ranking them all costs 0.2-1.5 s, so it is matched
    as a whole word instead ("v8" still finds V8). A lone single letter never names a brand: skipped."""
    if len(words) != 1 or not prefix_last or len(words[0]) >= BRANDED_MIN_PREFIX:
        return fts_query(words, prefix_last, op)
    return None if len(words[0]) < 2 else fts_query(words, False, op)


def word_match(q, word, is_prefix):
    """1.0 for the same word (ignoring plurals), 0.6 for a prefix of the word being typed, 0.5 for the end
    of a compound word, else 0."""
    if singular(word) == singular(q):
        return 1.0
    if is_prefix and word.startswith(q):
        return 0.6
    if len(q) >= 5 and len(word) > len(q) and singular(word).endswith(singular(q)):
        return 0.5  # end of a compound word: "burger" in "cheeseburger", "berry" in "strawberry"
    return 0.0


def chain_words(row, query_words):
    """Query words that name the row's chain or brand, or None if it isn't typed. It's typed when every
    word of its name or of one of its aliases is in the query ("burger king", "bk", "cfa", "fairlife")."""
    phrases = [row["brand"] or ""] + (row["brand_aliases"] or "").split("|")
    found = set()
    for phrase in phrases:
        words = [w for w in tokens(phrase) if w not in STOP_BRAND_WORDS]
        if words and all(any(word_match(q, w, False) for q in query_words) for w in words):
            found.update(q for q in query_words if any(word_match(q, w, False) for w in words))
    return found or None


def brand_rest(row, query_words, prefix_last):
    """For a product or chain item whose brand is named: (brand words, the other query words, whether the last of
    those is being typed). Once named, the brand's words are left out of the name matching, one query word per brand
    word: "chipotle chicken" scores "Chicken" as a match for "chicken", and "taco bell taco" is about "taco". The
    other words are [] for a query that is only the brand ("pringles"). (None, query_words, prefix_last) otherwise."""
    if row["kind"] not in BRANDED_KINDS:
        return None, query_words, prefix_last
    brand_words = chain_words(row, query_words)
    if not brand_words:
        return None, query_words, prefix_last
    rest = list(query_words)
    for w in brand_words:
        rest.remove(w)
    return brand_words, rest, prefix_last and bool(rest) and rest[-1] == query_words[-1]


def matches_rest(row, query_words, prefix_last):
    """Whether every query word that isn't the row's named brand matches a word of its name or nicknames (always, for a
    query that is only the brand)."""
    _, rest, prefix_last = brand_rest(row, query_words, prefix_last)
    words = tokens(row["display_name"]) + tokens(row["keywords"] or "")
    n = len(rest)
    return all(any(word_match(q, w, prefix_last and i == n - 1) for w in words) for i, q in enumerate(rest))


def score(row, query_words, prefix_last, bm25_position):
    name = row["display_name"]
    name_words = tokens(name)
    if not name_words:
        return -100.0
    restaurant_bonus = 0.0
    brand_words, rest, rest_prefix = brand_rest(row, query_words, prefix_last)
    if rest:
        query_words, prefix_last = rest, rest_prefix
    if row["kind"] in BRANDED_KINDS:
        # Chains and brands only rank up when named ("burger king", not "burger").
        restaurant_bonus = 3.0 if brand_words else -3.0
    n = len(query_words)
    is_prefix = [prefix_last and i == n - 1 for i in range(n)]
    # Nicknames ("coke" for "Soda, cola") count as name words for matching, and so does a grocery brand when it is the
    # whole query: "pringles" matches Pringles' "Crisps Original" as well as Kellogg's "Pringles Crisps Sriracha".
    # (Chain menus keep favoring names with the chain's words: "pizza hut" opens with pizza, not breadsticks.)
    brand_match = tokens(row["brand"] or "") if brand_words and not rest and row["kind"] == "branded" else []
    match_words = name_words + tokens(row["keywords"] or "") + brand_match
    matched = sum(max(word_match(q, w, is_prefix[i]) for w in match_words) for i, q in enumerate(query_words))
    fraction = matched / n
    s = 3.0 * fraction

    # Head noun: the first word of the name ("Egg, whole" beats "Eggnog" and "Noodles, egg").
    first = name_words[0]
    head = word_match(query_words[0], first, is_prefix[0])
    if head == 0:
        head = 0.5 * max(word_match(q, first, is_prefix[i]) for i, q in enumerate(query_words))
    s += 3.0 * head

    # The name's first segment is exactly the query: "Banana, raw" beats "Banana split".
    segment = [singular(w) for w in tokens(name.split(",")[0])]
    query_key = [singular(q) for q in query_words]
    if segment == query_key:
        s += 2.0
    # Or a hand-written nickname (after the "|") is exactly the query ("cheerios" for "Cereal, toasted oats"):
    # it counts as the name's head and first segment.
    elif "|" in (row["keywords"] or "") and any(
            [singular(w) for w in tokens(p)] == query_key for p in row["keywords"].rsplit("|", 1)[1].split(",")):
        s += 3.0 * (1 - head) + 2.0

    # The plain form of a food: "Pear, raw" beats "Pear, dried"; "Broccoli, cooked" beats "Broccoli, pickled".
    segments = [seg.strip().lower() for seg in name.split(",")]
    if len(segments) == 2 and segments[1] in {"raw", "cooked"}:
        s += 0.6

    # Shorter, more generic names first.
    s -= 0.15 * max(0, len(name_words) - n)
    s += SOURCE_PRIOR.get(row["source"], 0.0)
    s += row["boost"] * fraction  # a staple's boost only counts when the query is about it

    # Baby food, odd cuts ("Chicken, back")...: buried for one-word queries, fine once you're specific.
    if row["niche"] and n == 1 and not NICHE_WORDS.intersection(query_words):
        s -= 6.0
    # "Chicken, meatless" only when you ask for a substitute.
    if SUBSTITUTE_WORDS.intersection(name_words) and not SUBSTITUTE_WORDS.intersection(query_words):
        s -= 1.5
    s += restaurant_bonus

    s += 1.0 * bm25_position  # 1.0 for FTS's best match, ~0 for its worst candidate

    # Foods you've logged before, when the query is about them ("egg" doesn't lift "Eggplant" much).
    s += USAGE_BOOST * row.get("usage", 0.0) * fraction * fraction
    return s


def personal_matches(row, query_words, prefix_last):
    """Whether every query word matches a word of the food's name or brand (the last as a prefix while
    typing): how your own foods join a search without FTS."""
    return personal_match_quality(row, query_words, prefix_last) is not None


def personal_match_quality(row, query_words, prefix_last):
    """Average best word_match of the query words against the food's name and brand (1.0 = every word
    whole), or None if a word doesn't match at all."""
    words = tokens(row["display_name"]) + tokens(row["brand"] or "")
    n = len(query_words)
    total = 0.0
    for i, q in enumerate(query_words):
        best = max((word_match(q, w, prefix_last and i == n - 1) for w in words), default=0.0)
        if best == 0:
            return None
        total += best
    return total / max(1, n)


def add_personal(personal, candidates, query_words, prefix_last):
    """personal: dicts shaped like food rows plus "usage". Gives candidates their usage, and appends your
    matching foods FTS didn't return. Appended foods rank on name match and usage alone."""
    by_source = {}
    for p in personal:
        by_source.setdefault(p["source_id"], p)
    out = [dict(r) | {"usage": by_source[r["source_id"]]["usage"], "personal": True} if r["source_id"] in by_source
           else dict(r) | {"usage": 0.0, "personal": False} for r in candidates]
    present = {r["source_id"] for r in out}
    for p in personal:
        if p["source_id"] not in present and personal_matches(p, query_words, prefix_last):
            out.append({"niche": 0, "boost": 0.0, "keywords": None, "brand_aliases": None} | p | {"personal": True})
            present.add(p["source_id"])
    return out


COMPANY_WORDS = {"inc", "llc", "co", "company", "corp", "corporation", "the", "ltd", "foods", "brands"}


def same_food_key(row):
    """Name words in any order, singular, plus the brand without company words: "Chunk Light Tuna in Water" by
    "Harris Teeter" and "Tuna in Water, Chunk Light" by "Harris-Teeter Inc." share a key."""
    name = " ".join(sorted(singular(w) for w in tokens(row["display_name"])))
    brand = "".join(w for w in tokens(row["brand"] or "") if w not in COMPANY_WORDS)
    return name, brand


def same_numbers(a, b):
    """kcal and macros per 100 g within 5% (or 1 unit) of each other."""
    return all(abs(a[k] - b[k]) <= max(1.0, 0.05 * max(a[k], b[k])) for k in ("kcal", "protein", "carbs", "fat"))


def unnamed_brand(row, query_words):
    return row["kind"] in BRANDED_KINDS and not row["personal"] and chain_words(row, query_words) is None


def limit_brands(ranked, query_words):
    """Lists at most BRAND_LIMIT products and chain items whose brand isn't typed ahead of the rest; the others
    follow everything else. Applies unless the best result (past "Your foods") is itself one of them: "white rice"
    and "olive oil" open with a generic food, so store brands can't crowd it.
    Naming the brand ("minute rice", "chobani") lifts the limit for that brand, and a query that only products
    match well ("doritos") ranks as usual."""
    best = next((r for _, r in ranked if not r["personal"]), None)
    if best is None or unnamed_brand(best, query_words):
        return ranked
    kept, moved = [], []
    shown = 0
    for s, r in ranked:
        if unnamed_brand(r, query_words):
            if shown == BRAND_LIMIT:
                moved.append((s, r))
                continue
            shown += 1
        kept.append((s, r))
    return kept + moved


def is_plain_product(row, query_words):
    """A grocery product named with every query word and otherwise only its brand and PLAIN_PRODUCT_WORDS ("Cheerios
    Cereal" for "cheerios"). A product that doesn't repeat its brand counts when it names a default flavor ("Crisps
    Original" by Pringles), but "Chips" by Doritos doesn't say which chips. Chain menus have no plain product."""
    if row["kind"] != "branded":
        return False
    name_words = tokens(row["display_name"])
    brand_tokens = set(tokens(row["brand"] or "")) | set(tokens(row["brand_aliases"] or ""))
    in_name = all(any(word_match(q, w, False) for w in name_words) for q in query_words)
    if not in_name and not (DEFAULT_FLAVOR_WORDS.intersection(name_words)
                            and all(any(word_match(q, w, False) for w in name_words + list(brand_tokens))
                                    for q in query_words)):
        return False
    return all(w in PLAIN_PRODUCT_WORDS or w in brand_tokens or any(word_match(q, w, False) for q in query_words)
               for w in name_words)


def chain_first(ranked, query_words, prefix_last):
    """When the query names a chain that also sells groceries ("taco bell taco", "chick fil a sauce"), its menu items
    that match every other query word take the places of that brand's rows, ahead of its grocery products (seasoning
    mix, bottled sauce). Groceries the menu doesn't match keep their place ("taco bell taco seasoning"), and so does a
    product named just what was typed that the menu lacks ("Arby's Sauce": the 2018 menu has no sauce packets)."""
    chains = {frozenset(w) for _, r in ranked if r["kind"] == "restaurant" and not r["personal"]
              for w in [chain_words(r, query_words)] if w}
    if not chains:
        return ranked
    # The chain's grocery brands include ones named after a product of it ("Wendy's Frosty" for "wendys frosty").
    group = [i for i, (_, r) in enumerate(ranked) if r["kind"] in BRANDED_KINDS and not r["personal"]
             for w in [chain_words(r, query_words)] if w and any(c <= w for c in chains)]
    menu_names = {name_key(ranked[i][1]["display_name"]) for i in group if ranked[i][1]["kind"] == "restaurant"}
    query_key = name_key(" ".join(query_words))

    def first(r):
        if r["kind"] == "restaurant":
            return matches_rest(r, query_words, prefix_last)
        return name_key(r["display_name"]) == query_key and query_key not in menu_names

    lead = [i for i in group if first(ranked[i][1])]
    if not any(ranked[i][1]["kind"] == "restaurant" for i in lead) or lead == group[:len(lead)]:
        return ranked
    order = lead + [i for i in group if i not in set(lead)]
    out = list(ranked)
    for slot, i in zip(group, order):
        out[slot] = ranked[i]
    return out


def name_key(text):
    """A name's words, singular, in any order."""
    return " ".join(sorted(singular(w) for w in tokens(text)))


def plain_product_first(ranked, query_words):
    """When the query names a brand ("cheerios", "lays"), its plain product ("Cheerios Cereal", "Lay's Regular")
    takes the place of the brand's best-scored product. Only grocery products of a named brand trade places, so a
    brand never moves above a generic food or its own chain menu this way."""
    named = [i for i, (_, r) in enumerate(ranked[:PLAIN_PRODUCT_WINDOW])
             if r["kind"] == "branded" and not r["personal"] and chain_words(r, query_words) is not None]
    plain = next((i for i in named if is_plain_product(ranked[i][1], query_words)), None)
    if plain is None or plain == named[0]:
        return ranked
    ranked = list(ranked)
    ranked.insert(named[0], ranked.pop(plain))
    return ranked


def query_words(query):
    words = tokens(query)
    return [w for w in words if w not in QUERY_STOP_WORDS] or words


def search(db, query, limit=25, branded=None, personal=()):
    """db: core.sqlite. branded: the branded pack's connection, if installed. personal: your logged and
    scanned foods (see add_personal)."""
    words = query_words(query)
    if not words:
        return []
    prefix_last = not query.endswith(" ")
    db.row_factory = sqlite3.Row
    if branded is not None:
        branded.row_factory = sqlite3.Row

    def fetch(match, branded_match):
        sql = """
            SELECT f.*, bm25(food_fts, 10.0, 4.0, 1.0) AS bm
            FROM food_fts JOIN food f ON f.id = food_fts.rowid
            WHERE food_fts MATCH ? {}
            ORDER BY bm LIMIT {}
        """
        rows = db.execute(sql.format("AND f.kind != 'restaurant'", CANDIDATES), (match,)).fetchall()
        rows += db.execute(sql.format("AND f.kind = 'restaurant'", RESTAURANT_CANDIDATES), (match,)).fetchall()
        if branded is not None and branded_match is not None:
            rows += branded.execute(sql.format("", BRANDED_CANDIDATES), (branded_match,)).fetchall()
        return sorted(rows, key=lambda r: r["bm"])  # stable: ties keep generic, restaurant, branded order

    candidates = fetch(fts_query(words, prefix_last), branded_fts_query(words, prefix_last))
    if not candidates and len(words) > 1:
        candidates = fetch(fts_query(words, prefix_last, " OR "), branded_fts_query(words, prefix_last, " OR "))
    candidates = add_personal(personal, candidates, words, prefix_last)
    total = max(1, len(candidates) - 1)
    ranked = sorted(
        ((score(r, words, prefix_last, 1 - i / total), r) for i, r in enumerate(candidates)),
        key=lambda pair: -pair[0],
    )
    # "Your foods": up to PERSONAL_LIMIT of your foods matching every query word go first. A logged
    # Chick-fil-A sandwich belongs above generic sandwiches for "chicken sandwich", which no score boost can
    # promise against the chain penalty and head-noun rules. Whole-word matches before partial ones, then
    # most used (favorites count as 1.0), then score.
    mine = [(i, personal_match_quality(r, words, prefix_last)) for i, (_, r) in enumerate(ranked) if r["personal"]]
    mine = sorted(((i, q) for i, q in mine if q is not None), key=lambda m: (-m[1], -ranked[m[0]][1]["usage"], m[0]))
    first = [i for i, _ in mine[:PERSONAL_LIMIT]]
    rest = [i for i in range(len(ranked)) if i not in set(first)]
    ranked = [(ranked[i][0], ranked[i][1] | {"personal": i in first}) for i in first + rest]
    ranked = limit_brands(ranked, words)
    ranked = chain_first(ranked, words, prefix_last)
    ranked = plain_product_first(ranked, words)
    results, seen, shown = [], set(), {}
    for s, r in ranked:
        key = (r["display_name"].lower(), r["brand"])
        if key in seen:  # USDA has a few exact-duplicate names; show the best-scored one.
            continue
        # The same product listed twice by the grocery data ("Diced Tomatoes" by "Fresh & Easy" and by "Fresh&Easy",
        # "Taco Seasoning Mix" by "McCormick & Company, Inc." and "Mccormick & Company, Inc.", same numbers): show
        # the best-scored one.
        food_key = same_food_key(r)
        if any(same_numbers(r, other) for other in shown.get(food_key, ())):
            continue
        seen.add(key)
        shown.setdefault(food_key, []).append(r)
        results.append(dict(r) | {"score": round(s, 2)})
        if len(results) == limit:
            break
    return results
