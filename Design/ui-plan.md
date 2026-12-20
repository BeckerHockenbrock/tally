# UI plan: make Tally easier to read

_Started 2026-12-10. A working doc for brainstorming. Nothing here is built yet._

## Where things stand

- **Look:** black and grays, with color only where it means something: lime for calories, amber protein, teal carbs, purple fat (`Theme.swift`). That's a good base. The plan below keeps it.
- **Today:** title and week strip, the swipeable ring card (Energy · Macros · Targets), then four meal sections in an inset-grouped `List`.
- **Meal cards today:** an SF Symbol, the meal name, "640 kcal · 3 items", a **…** menu and **Log**. Each food row has its name, brand and amount, and a tiny gray line "P 30g · C 4g · F 8g", with calories on the right. The macros are hard to scan: same gray, smallest font, no color.
- **Micronutrients already exist** but are buried:
  - Day level: the third ring page, **Targets ›**, opens `NutrientsSheet` (caffeine, fats, vitamins, minerals vs Daily Values, with data coverage notes).
  - Food level: a collapsed **Vitamins & minerals** row on Food Detail.
  - Nothing per meal, and nothing over a week.
- **Data for icons:** every generic food has a USDA category (197 of them: "Beef Products", "Fruits and Fruit Juices", "Eggs and omelets"...). Restaurant foods have 15. The grocery pack has a category column too. `LogEntry` doesn't store one.
- **Branches:** there's no `ui` branch. Only `main` and `micro-nutrients`, which has uncommitted caffeine and data work.

## Goals

1. Scan a meal in one glance: what's in it, its calories, its macros.
2. Every food has a black and white line icon.
3. Micronutrients are a real place in the app, not a third swipe page.
4. Fewer taps and fewer "where is that" moments.

---

## 1. Food icons

**Decided 2026-12-10: black and white, minimal line icons.** No emoji, no color, no photos. They match the black-and-gray theme and the chalk logo.

**Built on branch `ui` (2026-12-10):** 92 icons (51 Tabler, 24 Lucide, 17 drawn for Tally in `Design/food-icons/`), picked at runtime from the food's name and category by `FoodIcons.swift`; the rules are `Tally/Resources/food_icon_words.tsv` and `food_icon_categories.tsv`. `python3 -I scripts/food_icons.py` checks the golden set (`scripts/data/icon_golden.tsv`) and reports coverage: about 95% of generic and chain foods and 96% of grocery products get an icon from their name, nearly all the rest from their category. `python3 -I scripts/fetch_food_icons.py` rebuilds `Assets.xcassets/FoodIcons`. Shown on Today's food rows, logged meals (stacked), Add Food cards and Food Detail.

### Where they come from

One line style everywhere: a 24 pt grid, round caps and joins, one stroke width (try 1.5 for a lighter look than the usual 2).

| Source | License | Food icons | Covers |
|---|---|---|---|
| **[Tabler Icons](https://tabler.io/icons)** (base set) | MIT | ~65 | apple, avocado, banana, baguette, bread, burger, cake, candy, carrot, cheese, cherry, chocolate, coffee, cookie, dumpling, egg, fried egg, eggs, fish, grape, ice cream, lemon, meat, melon, milk, milkshake, mug, mushroom, nut, pepper, pizza, salad, salt, sausage, soup, bowl + spoon, bowl + chopsticks, beer, wine and cocktail glasses, bubble tea, teapot, wheat, leaf, seedling |
| **[Lucide](https://lucide.dev)** (gaps, same grid) | ISC | ~15 more | shrimp, broccoli, drumstick, steak (beef), bacon, ham, sandwich, croissant, donut, cupcake, popcorn, popsicle, soda can, leafy greens, citrus |
| **Drawn for Tally** in the same style | ours | ~15–20 | rice, pasta/noodles, potato, fries, tomato, taco, burrito, sushi, pancake/waffle, tortilla, yogurt, tofu, oil, chips, protein scoop, pretzel |

About 100 icons in all. Keep both licenses in the app's acknowledgements.

### How it'd work

- **Pick the icon at build time** in Python and store an `icon` key in `core.sqlite` (and the grocery pack). One source of truth, testable, and it can't slow down search.
  - Rules in order: hand override in `scripts/data/food_icons.csv` → keyword in the name ("banana" → `banana`, "salmon" → `fish`, "latte" → `coffee`) → the USDA category ("Beef Products" → `meat`, "Baked Products" → `bread`) → a generic fork and knife.
  - A report line like the data checks: "92% of foods have a specific icon, 6% category, 2% generic", plus the most-logged foods without one. That list says which icons to draw next.
- **Assets:** SVGs in the asset catalog as template images (Preserve Vector Data on), so they tint like SF Symbols: white on rows, gray when secondary. Named `food.banana`, `food.fish`...
- **Swift side:** `FoodIcon(key:)`: the icon in white on a rounded `Theme.raised` tile, or bare gray in dense lists. Falls back to SF Symbol `fork.knife`.
- **Store it on `LogEntry` and `UserFood`** when logging, so old entries, scans and custom foods keep their icon. Old entries without one get it from a name-only fallback in Swift.
- **Restaurants:** the chain's initial in a white-outlined circle. No logos.
- **Custom foods:** pick from the icon grid when creating one.
- **Quick add:** a bolt. **Saved meals:** a stack of their first 2–3 food icons.

This is the best thing to build while there's no simulator: it's mostly Python and unit tests.

## 2. Meal cards

### Ideas

- **Header:** meal name, total kcal big, and a **thin stacked P/C/F bar** (amber/teal/purple, widths by calories from each) with grams under it. You see the meal's balance before reading a number.
- **Food rows:** white line icon on a gray tile on the left, name and amount, kcal on the right, and **colored macro chips** (● 30g ● 4g ● 8g with the macro colors) instead of the gray "P 30g · C 4g · F 8g" line.
- **Collapsed preview:** when a meal is collapsed, a row of its food icons (+2 for the rest) and the totals. Tap to expand. Saves scrolling on busy days.
- **Empty meal:** a light dashed card "Log breakfast" with your usual foods as one-tap chips (icon and name), next to the existing "Copy yesterday's".
- **Logged saved meals:** the icon stack, a "Meal" tag, same macro chips.
- Keep `List`: swipe-to-delete and reordering come free. Style the rows, don't rebuild them.

### Rough sketch

```
┌──────────────────────────────────────────┐
│ ☀️ Breakfast                    612 kcal  │
│ ▓▓▓▓▓▓▓▓░░░░░░░░░▒▒▒▒▒▒                  │
│ P 38g      C 64g       F 21g   …   [Log] │
├──────────────────────────────────────────┤
│ [o]  Oatmeal, cooked              166     │
│     1 cup · ● 6g ● 28g ● 4g              │
│ [o]  Egg, scrambled                182    │
│     2 large · ● 12g ● 2g ● 14g           │
│ [o]  Latte, 2% milk                190    │
│     16 fl oz · ● 12g ● 18g ● 7g          │
└──────────────────────────────────────────┘
```

## 3. Micronutrients

What exists is accurate and honest about missing data. It needs a better front door and more context.

- **A "Nutrients" card on Today**, under the rings or as its own section: the 3–4 nutrients furthest from target ("Low today: Vitamin D 18%, Potassium 41%, Fiber 52%") plus caffeine if you set a limit. Tap → the full screen.
- **Full Nutrients screen** (today's `NutrientsSheet`, promoted):
  - Grid of small rings or bars, grouped Vitamins / Minerals / Limits (sat fat, sodium, cholesterol, sugar).
  - **Today / 7-day average** toggle. Micros matter over a week more than a day; one day low on vitamin D means little.
  - Tap a nutrient → **top sources** ("Potassium: Banana 422 mg, Potato 610 mg", each with its icon) and foods you often log that are high in it.
  - Keep the "data for 2 of 5 foods" note. It's a real differentiator.
- **Per meal:** the meal detail screen gets a micronutrient section (it already has the kcal/P/C/F header).
- **Food Detail:** show the top 3 nutrients by %DV right away ("High in Vitamin C 98%, Fiber 18%"), and the full list behind the disclosure.
- **Where does it live?** Options: (a) the card on Today + sheet, (b) a fourth tab, (c) inside a "Trends" tab with weekly calories. (a) first; (c) if Trends happens.

## 4. Feel: "more seamless"

- **Motion:** `.contentTransition(.numericText())` on calorie and macro numbers, the ring animating to its new value after logging, a short haptic on log. Partly there already.
- **One spacing and type scale** in `Theme` (card radius, row padding, title sizes), so every screen matches. Right now it's a mix of `.title3`, `.system(size: 34)`, padding 8/10/14/16.
- **Add Food:** icons on every result row; log from search without opening Food Detail when the default serving is fine (the + already does this. Make it more obvious?).
- **Empty states** everywhere: first launch, a day with nothing logged, no favorites yet.
- **Check Dynamic Type and VoiceOver** on the new rows (macro chips need labels like "protein 30 grams").
- **Light mode?** The app is dark only. Worth deciding before building new components.

---

## Suggested order

| # | Work | Size | Needs simulator? |
|---|---|---|---|
| 0 | Finish and commit the `micro-nutrients` work, branch `ui` from it | small | no |
| 1 | ✅ Icon keys (line icons): Python rules + `food_icons.csv` + coverage report + `icon` column | 1–2 days | no |
| 2 | ✅ `FoodIcon` view, icon on `LogEntry`/`UserFood`, Swift fallback + tests | ½ day | to look at it |
| 3 | Theme tokens (spacing, type, chip and tile styles) | ½ day | to look at it |
| 4 | Meal card redesign: header bar, macro chips, icon rows | 1–2 days | yes |
| 5 | Icons in Add Food, Food Detail, saved meals, widgets | 1 day | yes |
| 6 | Nutrients card on Today + promoted Nutrients screen + 7-day average | 2 days | yes |
| 7 | Top sources per nutrient, per-meal micros, Food Detail highlights | 1–2 days | yes |
| 8 | Motion, haptics, empty states, accessibility pass | 1 day | yes |

## Open questions

- Stroke width: 1.5 (lighter) or 2 (Tabler and Lucide default)?
- Icons on a gray tile, or bare?
- Collapsible meal cards, or always expanded?
- Nutrients: a card on Today, or its own tab?
- Which nutrients matter most to you? That decides what the Today card shows by default.
- Stay dark only?
