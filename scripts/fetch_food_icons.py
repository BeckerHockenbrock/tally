"""Builds the food icons in Tally/Assets.xcassets/FoodIcons from Tally's own drawings and open icon sets.

    python3 -I scripts/fetch_food_icons.py

Every icon key in Tally/Resources/food_icon_words.tsv and food_icon_categories.tsv (plus "food" and "quick")
needs a drawing: a file of our own in Design/food-icons/<key>.svg, which wins whenever it exists, else the icon ART
below names from Tabler, Lucide or a set in ICONIFY (licenses in Design/food-icons/LICENSES.md). Each SVG is checked (shapes only, no scripts or links),
moved onto a 24 × 24 grid, drawn in black at one stroke width so they all match, and saved as a template image set named food.<key>
(vector data kept, tinted by the app like an SF Symbol). Downloads are cached in data/icons/.
"""
import json
import os
import re
import shutil
import sys
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "scripts"))
import food_icons  # noqa: E402

TABLER = "3.57.0"
LUCIDE = "1.89.0"
# Other line-icon sets, as published in Iconify's JSON format: set name -> package version.
ICONIFY = {
    "akar-icons": "1.2.7",            # MIT
    "healthicons": "1.2.19",          # MIT, filled shapes
    "hugeicons": "1.2.36",            # MIT
    "icon-park-outline": "1.2.4",     # Apache-2.0
    "iconoir": "1.2.12",              # MIT
    "la": "1.2.1",                    # Line Awesome: Apache-2.0, filled shapes
    "material-symbols-light": "1.2.103",  # Apache-2.0, filled shapes
    "ph": "1.2.2",                    # Phosphor: MIT, filled shapes
    "tdesign": "1.2.20",              # MIT
}
STROKE = "1.5"
CACHE = os.path.join(ROOT, "data", "icons")
OWN = os.path.join(ROOT, "Design", "food-icons")
OUT = os.path.join(ROOT, "Tally", "Assets.xcassets", "FoodIcons")

# key: (icon set, icon name). Keys drawn in Design/food-icons/ don't need a row.
ART = {
    "apple": ("tabler", "apple"),
    "apple-slice": ("iconoir", "apple-half"),
    "avocado": ("tabler", "avocado"),
    "baby-bottle": ("hugeicons", "baby-bottle"),
    "bacon": ("lucide", "bacon"),
    "baguette": ("tabler", "baguette"),
    "banana": ("tabler", "banana"),
    "beans": ("lucide", "bean"),
    "beer": ("tabler", "beer"),
    "beer-bottle": ("ph", "beer-bottle"),
    "bento": ("material-symbols-light", "bento-outline"),
    "birthday-cake": ("hugeicons", "birthday-cake"),
    "bok-choy": ("tdesign", "chinese-cabbage"),
    "bowl": ("tabler", "bowl"),
    "bread": ("tabler", "bread"),
    "bread-slice": ("iconoir", "bread-slice"),
    "broccoli": ("lucide", "broccoli"),
    "bubble-tea": ("tabler", "bubble-tea"),
    "burger": ("tabler", "burger"),
    "cabbage": ("tdesign", "cabbage"),
    "cake": ("lucide", "cake-slice"),
    "cake-roll": ("tabler", "cake-roll"),
    "candy": ("tabler", "candy"),
    "candy-cane": ("lucide", "candy-cane"),
    "carrot": ("tabler", "carrot"),
    "cereal": ("tabler", "bowl-spoon"),
    "champagne": ("tabler", "glass-champagne"),
    "cheese": ("tabler", "cheese"),
    "cherry": ("lucide", "cherry"),
    "chicken": ("icon-park-outline", "chicken"),
    "chili": ("icon-park-outline", "chili"),
    "chocolate": ("tabler", "chocolate"),
    "chocolate-bar": ("lucide", "chocolate-bar"),
    "cinnamon-roll": ("hugeicons", "cinnamon-roll"),
    "citrus": ("hugeicons", "orange"),
    "clam": ("hugeicons", "shellfish"),
    "cocktail": ("icon-park-outline", "cocktail"),
    "coffee": ("tabler", "coffee"),
    "coffee-beans": ("hugeicons", "coffee-beans"),
    "coffee-to-go": ("akar-icons", "togo-cup"),
    "cookie": ("tabler", "cookie"),
    "cooking-spray": ("tabler", "spray"),
    "cotton-candy": ("hugeicons", "cotton-candy"),
    "crab": ("hugeicons", "crab"),
    "croissant": ("lucide", "croissant"),
    "cucumber": ("tdesign", "cucumber"),
    "cupcake": ("lucide", "cupcake"),
    "date": ("hugeicons", "dates"),
    "dessert": ("lucide", "dessert"),
    "dim-sum": ("hugeicons", "dim-sum-02"),
    "donut": ("lucide", "donut"),
    "drumstick": ("lucide", "drumstick"),
    "duck": ("icon-park-outline", "duck"),
    "dumpling": ("tabler", "dumpling"),
    "egg": ("tabler", "egg"),
    "eggplant": ("icon-park-outline", "eggplant"),
    "eggs": ("tabler", "eggs"),
    "fish": ("tabler", "fish"),
    "food": ("tabler", "tools-kitchen-2"),
    "fried-egg": ("tabler", "egg-fried"),
    "fruit-basket": ("healthicons", "fruits-outline"),
    "garlic": ("icon-park-outline", "garlic"),
    "grape": ("tabler", "grape"),
    "green-onion": ("tdesign", "green-onion"),
    "greens": ("lucide", "leafy-green"),
    "ham": ("lucide", "ham"),
    "herb": ("tabler", "leaf"),
    "honey": ("hugeicons", "honey-01"),
    "hot-dog": ("hugeicons", "hotdog"),
    "ice-cream": ("tabler", "ice-cream-2"),
    "ice-cream-bowl": ("lucide", "ice-cream-bowl"),
    "ice-cream-cone": ("lucide", "ice-cream-cone"),
    "juice": ("tabler", "glass-full"),
    "lemon": ("tabler", "lemon"),
    "lime": ("iconoir", "orange-half"),
    "liquor": ("tdesign", "liquor"),
    "liver": ("hugeicons", "liver"),
    "lollipop": ("tabler", "lollipop"),
    "macadamia": ("icon-park-outline", "macadamia-nut"),
    "mango": ("lucide", "mango"),
    "martini": ("lucide", "martini"),
    "meal": ("hugeicons", "dish-01"),
    "meat": ("tabler", "meat"),
    "melon": ("tabler", "melon"),
    "milk": ("tabler", "milk"),
    "milk-carton": ("hugeicons", "milk-carton"),
    "mixed-vegetables": ("healthicons", "vegetables-outline"),
    "mushroom": ("tabler", "mushroom"),
    "noodles": ("tabler", "bowl-chopsticks"),
    "nut": ("tabler", "nut"),
    "octopus": ("hugeicons", "octopus"),
    "onigiri": ("ph", "onigiri"),
    "orange-slice": ("lucide", "citrus"),
    "paella": ("hugeicons", "paella"),
    "peach": ("icon-park-outline", "peach"),
    "pear": ("icon-park-outline", "pear"),
    "peas": ("icon-park-outline", "peas"),
    "pepper": ("tdesign", "meat-pepper"),
    "pie": ("hugeicons", "pie"),
    "pineapple": ("icon-park-outline", "pineapple"),
    "pizza": ("tabler", "pizza"),
    "pizza-slice": ("iconoir", "pizza-slice"),
    "plant-milk": ("hugeicons", "milk-oat"),
    "platter": ("lucide", "hand-platter"),
    "popcorn": ("lucide", "popcorn"),
    "popsicle": ("lucide", "popsicle"),
    "pot": ("lucide", "cooking-pot"),
    "pumpkin": ("hugeicons", "pumpkin"),
    "quick": ("tabler", "bolt"),
    "radish": ("icon-park-outline", "radish"),
    "rice-bowl": ("hugeicons", "rice-bowl-01"),
    "salad": ("tabler", "salad"),
    "salt": ("tabler", "salt"),
    "sandwich": ("lucide", "sandwich"),
    "sausage": ("tabler", "sausage"),
    "shake": ("tabler", "milkshake"),
    "shrimp": ("lucide", "shrimp"),
    "soda": ("lucide", "cup-soda"),
    "soda-can": ("hugeicons", "soda-can"),
    "soup": ("tabler", "soup"),
    "spaghetti": ("hugeicons", "spaghetti"),
    "sports-drink": ("tabler", "bottle"),
    "sprout": ("tabler", "seedling"),
    "starfruit": ("tabler", "carambola"),
    "steak": ("lucide", "beef"),
    "sugar": ("healthicons", "sugar"),
    "supplement": ("lucide", "pill"),
    "takeout": ("material-symbols-light", "takeout-dining-outline"),
    "tea": ("tabler", "mug"),
    "tea-bag": ("ph", "tea-bag"),
    "teapot": ("tabler", "teapot"),
    "turkey": ("icon-park-outline", "turkey"),
    "venison": ("tabler", "deer"),
    "water": ("lucide", "glass-water"),
    "watermelon": ("icon-park-outline", "watermelon"),
    "wheat": ("tabler", "wheat"),
    "whiskey": ("la", "glass-whiskey"),
    "wine": ("lucide", "wine"),
    "wine-bottle": ("lucide", "bottle-wine"),
}

ALLOWED_TAGS = {"svg", "path", "circle", "ellipse", "line", "polyline", "polygon", "rect", "g"}
ALLOWED_ATTRS = {"xmlns", "width", "height", "viewBox", "fill", "stroke", "stroke-width", "stroke-linecap",
                 "stroke-linejoin", "d", "cx", "cy", "r", "rx", "ry", "x", "y", "x1", "y1", "x2", "y2", "points",
                 "transform", "fill-rule", "clip-rule"}


def needed_keys():
    by_last, categories = food_icons.RULES
    keys = {icon for entries in by_last.values() for _, icon in entries} | set(categories.values())
    return keys | {"food", "quick"}


def fetch(url, path):
    with urllib.request.urlopen(url, timeout=60) as r:
        data = r.read().decode("utf-8")
    with open(path, "w", encoding="utf-8") as f:
        f.write(data)


def iconify(kind, name):
    """An icon from an Iconify JSON set, as an SVG on a 24 × 24 grid with strokes STROKE wide."""
    os.makedirs(CACHE, exist_ok=True)
    path = os.path.join(CACHE, f"{kind}@{ICONIFY[kind]}.json")
    if not os.path.exists(path):
        fetch(f"https://unpkg.com/@iconify-json/{kind}@{ICONIFY[kind]}/icons.json", path)
    with open(path, encoding="utf-8") as f:
        icons = json.load(f)
    if name not in icons["icons"]:
        raise SystemExit(f"{kind}:{name}: no such icon")
    icon = icons["icons"][name]
    width, height = icon.get("width", icons.get("width", 16)), icon.get("height", icons.get("height", 16))
    if width != height:
        raise SystemExit(f"{kind}:{name}: not square")
    body = icon["body"]
    # Shapes kept in <defs> and drawn with <use>: put each shape where it's used.
    shapes = dict(re.findall(r'<path id="([^"]+)" (d="[^"]*")\s*/>', body))
    body = re.sub(r"<defs>.*?</defs>", "", body, flags=re.S)
    body = re.sub(r'<use href="#([^"]+)"\s*/>', lambda m: f"<path {shapes[m.group(1)]}/>", body)
    body = re.sub(r'\sstroke-miterlimit="[^"]*"', "", body)
    scale = 24 / width
    stroke = f"{float(STROKE) / scale:g}"
    body = re.sub(r'stroke-width="[^"]*"', f'stroke-width="{stroke}"', body)
    inner = body if scale == 1 else f'<g transform="scale({scale:g})" stroke-width="{stroke}">{body}</g>'
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" '
            f'stroke-width="{STROKE}">\n{inner}\n</svg>\n')


def download(kind, name):
    if kind in ICONIFY:
        return iconify(kind, name)
    os.makedirs(CACHE, exist_ok=True)
    path = os.path.join(CACHE, f"{kind}-{name}.svg")
    if not os.path.exists(path):
        url = (f"https://unpkg.com/@tabler/icons@{TABLER}/icons/outline/{name}.svg" if kind == "tabler"
               else f"https://unpkg.com/lucide-static@{LUCIDE}/icons/{name}.svg")
        with urllib.request.urlopen(url, timeout=30) as r:
            data = r.read().decode("utf-8")
        if "<svg" not in data:
            raise SystemExit(f"{url}: not an SVG")
        with open(path, "w", encoding="utf-8") as f:
            f.write(data)
    with open(path, encoding="utf-8") as f:
        return f.read()


def clean(svg, source):
    """One style for every icon: black strokes at STROKE wide, round ends, 24 × 24, nothing but shapes."""
    svg = re.sub(r"<!--.*?-->", "", svg, flags=re.S)
    svg = re.sub(r'<path stroke="none" d="M0 0h24v24H0z" fill="none"\s*/>', "", svg)
    svg = re.sub(r'\s(class|id)="[^"]*"', "", svg)
    svg = svg.replace("currentColor", "#000000")
    for tag in re.findall(r"<\s*([a-zA-Z][\w:-]*)", svg):
        if tag not in ALLOWED_TAGS:
            raise SystemExit(f"{source}: <{tag}> isn't allowed in an icon")
    for attr in re.findall(r'\s([a-zA-Z][\w:-]*)="', svg):
        if attr not in ALLOWED_ATTRS:
            raise SystemExit(f"{source}: attribute {attr} isn't allowed in an icon")
    if 'viewBox="0 0 24 24"' not in svg:
        raise SystemExit(f"{source}: icons are drawn on a 24 × 24 grid")
    svg = re.sub(r'stroke-width="[^"]*"', f'stroke-width="{STROKE}"', svg, count=1)
    return "\n".join(line.rstrip() for line in svg.strip().splitlines() if line.strip()) + "\n"


def write(path, text):
    """Writes only when the content changed, so unchanged icons aren't re-synced."""
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            if f.read() == text:
                return
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def main():
    keys = sorted(needed_keys())
    missing = [k for k in keys if k not in ART and not os.path.exists(os.path.join(OWN, f"{k}.svg"))]
    if missing:
        raise SystemExit("No drawing for: " + ", ".join(missing))
    # Update in place rather than deleting the folder: the repo can live in iCloud Drive, which turns a folder
    # deleted and rewritten mid-sync into "name 2.svg" conflict copies.
    os.makedirs(OUT, exist_ok=True)
    write(os.path.join(OUT, "Contents.json"), json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2))
    wanted = {f"food.{k}.imageset" for k in keys}
    for entry in os.listdir(OUT):
        if entry.endswith(".imageset") and entry not in wanted:
            shutil.rmtree(os.path.join(OUT, entry))
    counts = {}
    for key in keys:
        own = os.path.join(OWN, f"{key}.svg")
        if os.path.exists(own):
            with open(own, encoding="utf-8") as f:
                svg, source, kind = f.read(), own, "own"
        else:
            kind, name = ART[key]
            svg, source = download(kind, name), f"{kind}:{name}"
        counts[kind] = counts.get(kind, 0) + 1
        folder = os.path.join(OUT, f"food.{key}.imageset")
        os.makedirs(folder, exist_ok=True)
        for stray in set(os.listdir(folder)) - {f"{key}.svg", "Contents.json"}:
            os.remove(os.path.join(folder, stray))
        write(os.path.join(folder, f"{key}.svg"), clean(svg, source))
        write(os.path.join(folder, "Contents.json"), json.dumps(
            {"images": [{"filename": f"{key}.svg", "idiom": "universal"}],
             "info": {"author": "xcode", "version": 1},
             "properties": {"preserves-vector-representation": True, "template-rendering-intent": "template"}},
            indent=2))
    unused = sorted(set(ART) - set(keys))
    print(f"{len(keys)} icons: " + ", ".join(f"{n} {k}" for k, n in sorted(counts.items(), key=lambda c: -c[1])))
    if unused:
        print("In ART but used by no rule: " + ", ".join(unused))


if __name__ == "__main__":
    main()
