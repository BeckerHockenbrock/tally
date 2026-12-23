# Tally rebuild plan

_Written 2026-12-03, updated the same day for restaurant foods and a 512 MB data budget. This replaces the current app. The old code gets archived, not patched._

## Status

| Milestone | State |
|---|---|
| M0 Reset | ✅ Old app archived on branch `archive/v0` (tag `v0-archive`), including the uncommitted Apple Health work. New Xcode project on branch `rebuild`: iOS 18, Swift 6, folder-synced groups, so new files need no project edits. |
| M1 Core food DB | ✅ `core.sqlite`: **12,595 foods, 19.1 MB**, with full micronutrients and 28.8k portions. Golden search set: **148 queries, 98% top-1, 100% top-3.** |
| M3 Core loop (pulled ahead of M2) | ✅ Runs on the simulator: Today (calorie ring, macro bars, four meals), Add Food (instant search, recents), Food Detail (portions, live macros), edit/delete, Goals. Talks to SQLite directly (no packages). The Swift search is a line-for-line port of `scripts/foodsearch.py` and runs the same golden set. |
| M2 Restaurants | ✅ **25,832 items from 96 chains** (MenuStat 2018), plus 210 current items from the chains' own 2025–2026 nutrition guides (all of Taco Bell's core menu, Chipotle's ingredients, Chick-fil-A, McDonald's, Popeyes, Five Guys, Raising Cane's, Shake Shack, Starbucks), so `core.sqlite` is now **38,321 foods, 35 MB**. 57% of items have no published weight and are logged per serving. Chain names and nicknames ("cfa", "bk", "sbux") rank a chain's items first, and chains stay out of generic searches. Golden set: **181 queries, 98% top-1, 100% top-3.** Hand fixes and current menu items go in `scripts/data/restaurant_overrides.csv` (with the year and source of each number). Gaps: other chains' post-2018 items are still missing. |
| M4 Branded + barcodes | ✅ Pack published as GitHub Release [`branded-2026-10-29`](https://github.com/BeckerHockenbrock/tally/releases/tag/branded-2026-10-29). `branded.sqlite` (USDA Branded Foods 2026-10-29): **386,452 US products, 199 MB**, plus a barcode table so every size of a product (442k UPCs) scans to it. "fairlife", "cheerios" and "chobani" find the right products offline. Golden set with the pack: **189 queries, 97% top-1, 100% top-3.** Barcode scan (VisionKit camera, or typing the number on the simulator) checks foods you've scanned before, then the pack, then Open Food Facts. Scanned and logged foods are copied into `UserFood`, so they keep working if the pack changes. The app downloads the pack from a GitHub Release with progress, resume, a free-space check and a SHA-256 check. Tested on the simulator: the in-app download took about 30 s, passed the SHA-256 check and installed. **Left:** the 10-pantry-items scan test on a real phone. |
| M5 Make it fast | ✅ **Search speed done.** Measured over every keystroke on the way to each golden query (1,256 prefixes, `BrandedTests.keystrokeLatency`). Before: a lone 1–2 letter prefix ("b", "br") ranked 100k–300k grocery products, up to **1.6 s** in a debug build. Now the grocery pack matches a lone 1–2 letter word whole ("v8" still finds V8), skips a lone single letter, and reads columns and portions only for the rows it keeps. Optimized build on the simulator: **mean 20 ms, p95 57 ms**; worst is a 3-letter prefix such as "cas" (86k products, ~100 ms). Golden sets unchanged (97% / 100% with the pack). **Usage done:** foods you've logged or scanned matching every typed word are listed first under **Your foods** (up to 5, ordered by how often and how recently you log them), including Open Food Facts scans that no database has. The empty search shows **Usual for <meal>** and **Recent**, and every food opens pre-filled with the amount you logged last time. Usage is read from the diary (last 180 days, 30-day half-life) when Add Food opens, so there's no separate table to keep in sync. Checked on the simulator. **Favorites done:** a star on Food Detail (saved immediately, no need to log). Starred foods get a **Favorites** section at the top of the empty search (left out of the recents below it) and count as fully used in search, with a star on their rows. Inside **Your foods**, whole-word matches come before partial ones, then most used, so a logged "Egg" still beats a heavily logged "Eggplant parmesan" for "egg". Checked on the simulator. **Add Food redesign done:** a meal menu as the title ("Dinner ▾"), the search field, **History · Favorites · My Foods** tabs, **Barcode scan** and **Quick add** tiles, and food cards with a **+** that logs last time's amount (or the default serving) in one tap, with a 6 s Undo banner. **Quick Add done:** calories and macros with no food behind it (calories fill in from 4/4/9 when left blank). It's editable from Today and stays out of recents and ranking. **Custom foods done:** a **Create food** tile, a "Create “<search>” as a food" row in search (listed first when nothing matches every word), and **Create food from the label** when a barcode scan misses. You type the label per serving: name, brand, serving name and optional size in g or ml, then calories (from 4/4/9 when blank), macros, fiber, sugar and sodium. It's stored per 100 g as a `UserFood` (`custom:<uuid>`), so search, My Foods, favorites and barcode scans find it. Without a size it's logged by the serving only. Edit and Delete are on its Food Detail. Logged entries keep their numbers, a deleted food leaves History, and its old entries can still be deleted. Checked on the simulator, except the scan-miss button (its barcode path is unit-tested). **Copy meal done:** an empty meal on Today shows "Copy yesterday's dinner" (its foods, item count and kcal) when the day before had one, and every meal with entries has a **…** menu: "Copy to today's lunch" on other days, and **Copy to…** (any day and meal). Copies keep each entry's numbers and time of day, quick adds included, and a 6 s Undo banner removes them. Checked on the simulator. |
| M6 Goals, history, saved meals | ✅ **History:** Today has a **week strip** (a ring per day for calories vs goal; tap a day, swipe for other weeks), the title opens a **month calendar** (rings on logged days, "Logged 12 of 20 days · averaged 2,050 kcal"), and a **Today** button appears when you're on another day. **Week** (chart button) shows calories per day against the goal line, the **daily average** of calories and P/C/F vs goals over the days with food logged (empty days are left out), and each day's totals; tap a day to open it. **Saved meals:** "Save as a meal…" in a meal's **…** menu names it and picks which foods to keep. They log in one tap from a new **Meals** tab in Add Food (this meal's first), from **Your meals** at the top of search, or from the meal's screen (rename, remove foods, delete). Each item keeps its own numbers like a copied meal, so editing or deleting a food doesn't change it, and the one-tap **+** has Undo. **Goals:** macros in grams or **% of calories** (grams are still what's stored; in % mode a calorie change scales them). Checked on the simulator; unit tests cover saving and logging meals, day totals, weekly averages, week starts and goal percentages. |
| M7 Food data quality | 🟡 **Phases 1 and 3 done; Phase 2 five passes and Phase 4 two passes done:** data checks, a green check mark in the app, and **1,571 verified foods** (1,367 generic, 204 chain), with clean names, portions and first-place ranking. 100% of verified searches have the right numbers on top (was 76%); golden top-1 100%. Phase 3: duplicate foods left out of search, duplicate grocery listings merged, at most two brands on generic searches, a named brand's plain product first, real portions on rows. Phase 4: fresh results right after launch, gap foods (jasmine and basmati rice, deli meats), "Search online" via Open Food Facts, 2026 numbers for 30 Chick-fil-A, McDonald's and Taco Bell items, and grocery pack `branded-2026-10-29.3` (sizes of one product merged, adult servings, servings from older records). Phase 4 second pass: a named chain's menu before its groceries, a brand's own products first ("pringles"), 2026 numbers for Taco Bell's core menu and Chipotle's ingredients. The ~1,500 goal is met. Next: hand-check servings of unverified foods. See M7 below. |
| Apple Health | ✅ Goals → **Apple Health** connects. Logged food goes to Health as dietary samples (calories, protein, carbs, fat, plus fiber, sugar and sodium when known), each tagged with its entry's ID and a version of its numbers. A sync after every diary change (and when the app comes to the front) compares the last 30 days with what Tally saved: new entries are written, edited ones replaced, deleted ones removed, so copies, undo and edits all reach Health without duplicates. Today shows the day's **active calories burned** under the goal, and **Add exercise to calorie goal** (off by default) raises the day's goal by that amount. **Use calories burned as maintenance** (off by default) makes each day's goal what Health says was burned, resting plus active; today counts a full day of resting calories (the average of the last 7 days that have data) plus active so far, and in percent mode the macro goals scale with it. A **Daily goal** stepper moves it from maintenance in 50 kcal steps (up to 1,000 under to lose weight or over to gain), so Today reads e.g. "Goal 2,050 kcal · 🔥 2,550 burned − 500". Days without resting calories (no Apple Watch) fall back to the fixed goal, unadjusted. Today, the week strip, the Week screen (a goal mark per day, and the average goal of the logged days) and the month calendar all use each day's goal. **Remove food Tally sent to Health** deletes only Tally's samples. Checked on the simulator (connect, first send, relaunch with no duplicates, edit, delete); the burned line and the maintenance goal were checked with stand-in values because the simulator had no activity data. |
| Plan and Expenditure tabs | 🟡 **v3 layout (2026-12-20):** Plan and Progress are one **Plan** tab with two cards: **Weight** (trend, chart, goal, pace; body composition and weigh-ins a tap away) and **This week** (daily average, a tappable bar per day, macros, the target and next check-in). **Expenditure** has its own tab: the estimate, a 12-week chart, and the last 4 weeks as a sum (ate ± body stores = burned). The cards described below are from v2; the math is unchanged. **v2 (2026-12-07): adaptive expenditure and weekly check-ins.** **Weigh-ins:** weight and optional body fat, logged in Tally (sent to Apple Health, tagged so edits and deletes follow) or read from Health (a smart scale), last 365 days. **You:** sex, age and height, filled in from Health when allowed or typed in the plan. **Now:** trend weight (EMA, 10% a day), last weigh-in, 30-day change, body fat (two-week average, ignored after 90 days) with lean and fat mass. Without a body fat reading it's estimated from BMI, age and sex (Deurenberg) and marked "est.". **Goal:** a body fat % (goal weight = lean mass ÷ (1 − goal)) or a weight, and a pace of 0.25–1% of body weight a week. The finish date compounds (the weekly change shrinks as you get lighter). **Energy per kg** follows body composition (Forbes/Hall: lean share = 10.4 ÷ (10.4 + fat kg); 1,816 kcal/kg lean, 9,441 kcal/kg fat), so a lean person's loss costs fewer kcal per kg than a heavier person's. **Expenditure** starts from a formula (Katch-McArdle with body fat, Mifflin-St Jeor with height/age/sex, × activity 1.2–1.725) or a typed number, then is learned from data: each 28-day block gives intake − weight slope × energy per kg (slope is least squares over the block's daily weights, with its standard error). Blocks need 10+ logged days (days under half the estimate are left out as partly logged) and 4+ weigh-in days spread over 10+ days. A Kalman filter combines up to 8 blocks, starting at ±350 kcal, letting the true value drift ±100 a block, and weighting each block by its noise. The card shows the estimate ± its uncertainty, a 12-week chart with the band, and the latest block's intake, weight change and stored energy, or what's missing. **Weekly check-in:** every 7 days (or after a plan edit, or with **Check in now**) the targets are set for the week: kcal = expenditure ± the pace's energy (never under 1,200), protein 1.6–3.0 g (default 2.2) per kg of lean mass (at most 40% of kcal), fat at least 20% of kcal, carbs the rest in the plan's carb/fat split. With **Set my goals** on they're written as fixed goals (Health maintenance and add-exercise turn off, since the learned expenditure already counts activity); the last 26 check-ins are kept. Checked on the simulator with 60 days of sample weigh-ins and food (learned 2,640 ± 90 vs a 2,480 formula start); unit tests cover the math and the filter converging on a known expenditure. **Left:** a check-in history view; reading weigh-ins from Health on a real phone with a smart scale. |
| Siri and notifications | ✅ **Phases A to D done (2026-12-20).** iOS 26 minimum. **A:** `DiaryActions` is the one writer for one-tap logs, Quick Add, weigh-ins, widget imports and (next) Siri: log a food by ID with last time's amount, saved meals, quick add, copy a meal, undo the last log from anywhere, and what's left of the day's goals worked out like Today. **D:** local notifications planned by a pure `NotificationPlanner` (a rolling week, at most 60): meal reminders only while the meal is empty (at learned usual times, never 21:30–7:00, or set times), evening wrap-up with kcal and protein left (passive), protein nudge and missed-day nudge (off by default), weigh-in and weekly check-in with a Plan. Re-planned on every diary change and when the app opens; logging a meal removes its delivered reminder. Buttons: Log usual (top saved meal), Copy yesterday's, Add food (opens on that meal), Log weight (typed reply). Settings under Goals → Notifications; permission is asked on first use. Checked on the simulator: permission, a dinner reminder delivered and opening Add Food on Dinner, logging it clearing the reminder, and the wrap-up showing the new numbers. **Left:** Log usual, Copy yesterday's and Log weight buttons on a device (unit-tested, not tapped). Phases B (Siri) and C (Apple Intelligence) are done too; see M8. |

Rebuild the DB: `scripts/fetch_usda.sh` and `scripts/fetch_menustat.sh`, then `python3 -I scripts/build_core_db.py`. Grocery pack: `scripts/fetch_branded.sh`, then `python3 -I scripts/build_branded_db.py` (about 2 minutes, writes `data/build/branded.sqlite` and `Tally/Resources/branded_pack.json`; upload the file as release `branded-<release>`). Check search: `python3 -I scripts/eval_search.py` (or add a query to try it ad hoc). Install on your iPhone: `scripts/install_iphone.sh` (Release build, about 40 s; with a free Apple ID re-run it every 7 days, which keeps your data).

## Why the current app feels broken

1. **Search only knows 52 foods.** `CommonFoods.json` holds 52 hand-picked USDA items, and text search never goes online. "Bagel", "Fairlife", "turkey sandwich" and "Cheerios" all return nothing.
2. **The only online path is barcodes**, through Open Food Facts. OFF's US coverage is spotty, so a miss leads straight to manual entry.
3. **Search is a plain substring filter** (`localizedStandardContains`). There's no ranking, no typo tolerance, no synonyms, and no "you ate this before" boost.
4. **Portions are just grams, ml or "servings".** There's no "1 cup", "1 large egg" or "1 slice", which is how people actually think about food.
5. **The engineering went to edge cases instead of the core loop.** That includes 3-month barcode expiry and IU vs RAE vitamin A, while "find food → log it" was never solid.

## What we're building

A macro tracker where **logging a food takes under 10 seconds**: search, tap, pick an amount, add. Almost everything works offline.

Decisions made:
- **Everything is free.** No paid APIs, services or libraries. See "Cost" below.
- **Food data:** big offline databases (up to **512 MB**) covering generic foods, restaurant chains and grocery brands. Online lookups only fill gaps.
- **Logging style:** classic search → pick → set amount. No AI parsing in v1.
- **Scope:** start fresh. Old diary data is not migrated. The old app gets tagged in git so nothing is lost.

### Non-goals for v1
AI or photo logging, social features, and widgets. Micronutrients are **stored** for generic foods, but v1's UI shows calories, protein, carbs and fat, plus fiber, sugar and sodium. A full nutrient screen comes later.

---

## Architecture

```
┌──────────────────── SwiftUI app ────────────────────┐
│ Today · Add Food · Food Detail · Goals · History     │
└───────────────┬──────────────────────────┬──────────┘
                │                          │
        FoodSearchService             DiaryStore (SwiftData)
        ├─ core.sqlite     bundled: generic foods + restaurants
        ├─ branded.sqlite  downloaded once: ~450k grocery products + UPCs
        ├─ RemoteFoodDB    USDA FDC API (products newer than the pack)
        ├─ BarcodeService  saved UserFood → branded.sqlite → Open Food Facts
        └─ UserFoods       SwiftData: custom, cached remote, favorites
```

### Food data

| Layer | Source | Est. size | Offline? | Covers |
|---|---|---|---|---|
| Generic foods | USDA **FNDDS** (~5.4k "as eaten" foods) + **SR Legacy** (~7.8k) + **Foundation**, deduplicated, with full micronutrients | 25–40 MB | ✅ bundled | Whole foods, home dishes, household portions |
| Restaurants | **MenuStat** (NYC Health Dept, ~100 largest US chains) + USDA SR Legacy "Fast Foods" and "Restaurant Foods" groups + FNDDS fast-food items | 5–15 MB | ✅ bundled | McDonald's, Chipotle, Starbucks, Subway… |
| Grocery brands | USDA **Branded Foods** bulk download (~450k US products with UPCs) | 150–250 MB | ✅ downloaded once | Packaged foods, offline barcode scans |
| Newer products | USDA FDC API + Open Food Facts API | n/a | ❌ | Products newer than the pack |
| Yours | Custom foods, plus any online food you've logged (copied locally) | small | ✅ | Everything else |

**Why the branded pack is a download, not bundled:** at ~200 MB it would make every Xcode install to your phone slow. Grocery data also changes, and USDA republishes it every 6 months. The app fetches `branded.sqlite` from a **free GitHub Release** on first launch over Wi-Fi, and can refresh it later without an app update. Everything else ships in the app.

### Restaurant foods

- **MenuStat** is the main source. It's NYC Health Department data covering the ~100 largest US chains, and it's a free CSV download on data.gov. **Its most recent year appears to be 2018**, so some items are discontinued and some values have changed since. Each restaurant food shows the year its numbers were published (2018 for MenuStat, 2026 for override items).
- **USDA SR Legacy** adds a few hundred public-domain fast-food and sit-down restaurant items, and **FNDDS** adds generic ones like "Cheeseburger, from fast food".
- **`restaurant_overrides.csv`** is a hand-edited file for chains you eat at often. Add current items from the chain's own nutrition page and they override the old data on the next DB build. Nutrition numbers are facts, so this is fine for personal use.
- **Chain aliases** feed search ranking: "mcd", "mcdonalds", "mickey d's" → McDonald's; "cfa", "chick fil a" → Chick-fil-A. A query with a chain name ranks that chain's items first.
- **Build-your-own chains** (Chipotle, Subway, Cava) are logged per component: "Chipotle chicken", "Chipotle white rice" and so on. Saved meals in M6 make that one tap.

### Database schema (`core.sqlite` and `branded.sqlite` share it)

- `food(id, source, kind[generic|restaurant|branded], display_name, brand_or_chain, description, category, upc, data_year, kcal, protein, carbs, fat, fiber, sugar, sodium)`, nutrients per 100 g
- `nutrient(food_id, nutrient_id, amount)`: full micronutrients, generic foods only
- `portion(food_id, label, grams, is_default)`, e.g. "1 large (50 g)" or "1 sandwich (219 g)"
- `food_fts`: FTS5 over `display_name`, `brand_or_chain`, `description`, synonyms
- `synonym(term, expands_to)`, e.g. "pb" → "peanut butter" and "cfa" → "chick-fil-a"

**Swift access:** [GRDB.swift](https://github.com/groue/GRDB.swift) via SPM, read-only. It searches both files at once with `ATTACH`.

### Search ranking (the part that has to be great)

Score = FTS5 `bm25` relevance, adjusted by:
- **+ big:** foods you've logged before, weighted by how recently and how often
- **+ big:** the query names a chain or brand → that chain's or brand's items
- **+ medium:** prefix match on the first word of `display_name` ("egg" → "Egg, whole, scrambled" before "Eggplant")
- **+ small:** shorter and more generic names, and default preparations ("cooked" over "raw" for meats and grains)
- **− :** baby food, infant formula and other niche categories, unless the query asks for them

Everything is local, so results update **on every keystroke**. Grouped sections: **Your foods · Common · Restaurants · Brands**. Online results only appear when local search finds nothing good.

**Search quality is tested, not eyeballed.** `scripts/search_golden.tsv` holds ~100 real queries with the expected top-3 result. For example: `egg` → Egg, whole; `rice` → White rice, cooked; `bagel` → Bagel, plain; `pb` → Peanut butter; `big mac` → McDonald's Big Mac; `fairlife` → Fairlife milk; `cfa sandwich` → Chick-fil-A Chicken Sandwich. The Python eval runs against the SQLite files, and a Swift test runs the same file. Target: **≥ 90% of golden queries have the expected food in the top 3**, with search under 50 ms on a phone.

### User data (SwiftData)

- `LogEntry`: date, meal (Breakfast/Lunch/Dinner/Snacks), food snapshot (name, brand, source id), amount, unit label, grams, and the **computed nutrients stored on the entry**, so history never changes when food data does
- `UserFood`: custom foods, cached online foods, and a copy of every logged, scanned or starred food (same shape as a DB food, with portions), plus a `favorite` flag
- `FoodUsage`: food id → usage score, last amount and unit, per-meal weight. Computed from `LogEntry` (last 180 days) when Add Food opens, not stored. This drives recents, the "Your foods" group and pre-filled amounts.
- `Goals`: calories and macros, optionally by weekday

### Screens

1. **Today:** calorie ring, P/C/F bars, and four meal sections with their entries. A "+" on each meal opens Add Food with that meal preselected.
2. **Add Food (sheet):** search field focused immediately.
   - Title is a meal menu ("Dinner ▾"); the meal can be switched without closing the sheet
   - Empty query: tabs **History** (usual for this meal, then recent) · **Favorites** · **My Foods** (scanned products), and tiles for **Barcode scan** and **Quick add**
   - Every food is a card: tap opens Food Detail; **+** logs last time's amount in one tap, with Undo
   - Typing: **Your foods** first, then **All foods**
   - A **Create food** tile (custom food from a label). Voice log, meal scan, saved meals and recipes aren't in v1 (see Non-goals and M6)
3. **Food Detail:** amount field and unit picker built from the food's portions ("1 large (50 g)", "g", "oz", "1 sandwich"). Live macro preview, meal picker, Add. **Pre-filled with what you logged last time.**
4. **Barcode scanner:** VisionKit `DataScannerViewController`. Checks the branded pack first, so most scans work offline. On a miss, offer "Search by name" or "Create from label".
5. **Goals:** calories plus protein/carbs/fat in grams or as a percentage.
6. **History:** a week strip on Today and a month calendar from the title. Tap a day to see its log. **Week** shows calories per day and the daily average vs goals. Copying and saving meals live in each meal's **…** menu.

---

## Milestones

Each milestone ends with something you can run on your phone.

### M0: Reset (½ day)
- Tag the current state as `v0-archive` and start branch `rebuild`
- Delete the stray `project (1).pbxproj`, `xcshareddata (1)/` and `xcuserdata (1)/`, and add a proper `.gitignore` (xcuserdata, DerivedData, `*.sqlite` build outputs, raw USDA downloads)
- New clean Xcode project structure: `App/`, `Features/{Today,AddFood,FoodDetail,Goals,History}`, `Data/{FoodDB,Remote,User}`, `scripts/`
- Remove the hardcoded contact email from source; put it in an untracked `Config.xcconfig`

### M1: Core food database (2 days), Python before any Swift
- `scripts/build_core_db.py`: download FNDDS, SR Legacy and Foundation, then join nutrients and portions
- Clean `display_name`s using rules plus a hand-curated override CSV for the top ~500 foods
- Deduplicate, drop junk categories, build the FTS5 index and synonyms
- `scripts/eval_search.py` runs the golden queries and reports top-1 and top-3 hit rates
- **Done when:** `core.sqlite` has ≥ 8k generic foods and the generic golden queries pass

### M2: Restaurants (1–2 days)
- Import MenuStat (the latest year per chain), the SR Legacy restaurant groups and the FNDDS fast-food items
- Normalize chain names, write chain aliases, and turn serving sizes into portions ("1 burger (219 g)")
- `restaurant_overrides.csv` support, starting with whichever chains you actually eat at
- **Done when:** the restaurant golden queries pass ("big mac", "chipotle chicken", "starbucks latte", "cfa sandwich")

### M3: Core loop, offline (2–3 days)
- GRDB setup, `FoodDB.search(query)` with ranking, and a Swift port of the golden test
- Add Food sheet, Food Detail with portions, and logging to SwiftData
- Today screen with meal sections, totals and rings. Edit and delete entries.
- **Done when:** in airplane mode you can log "2 large eggs, 1 slice toast, 1 tbsp butter" plus a Big Mac in under 40 seconds total, and totals are correct

### M4: Grocery brands + barcodes (2–3 days)
- `scripts/build_branded_db.py`: USDA Branded CSV (~427 MB zipped, ~2.9 GB unzipped) → slim `branded.sqlite` with names, brands, UPCs, serving portions, key nutrients and FTS
- Publish it as a GitHub Release asset, and add an in-app first-launch download with progress, resume and a size check
- Barcode scan: `branded.sqlite` by UPC → Open Food Facts. Any food you log is copied into `UserFood`. (Dropped the USDA API step: it needs a key, and the pack already holds USDA's branded data.)
- **Done when:** "fairlife", "cheerios" and "chobani" return the right products offline, and scanning 10 random pantry items finds ≥ 8

### M5: Make it fast (1–2 days)
- ✅ Per-keystroke search speed: see Status. If 3-letter prefixes ever feel slow on the phone, raise `brandedMinPrefix` to 4 (worst case drops to ~70 ms, but "ore" stops finding Oreo products until "oreo").
- ✅ `FoodUsage`: "Your foods" first in search, pre-fills the last amount, and shows per-meal recents. (A plain score boost wasn't enough: a logged Chick-fil-A sandwich still ranked 22nd for "chicken sandwich" behind the chain penalty, hence the separate group.)
- ✅ Favorites (star on Food Detail)
- ✅ Create Custom Food from a nutrition label (tile, search row, scan miss; edit and delete on Food Detail)
- ✅ Quick Add (just calories and macros, no food), from a tile on Add Food
- ✅ Add Food redesign: meal menu title, History / Favorites / My Foods tabs, action tiles, one-tap **+** with Undo
- ✅ Copy yesterday's meal (row on an empty meal; **…** menu with Copy to today / Copy to…)

### M6: Goals, history, saved meals (2 days)
- ✅ Goals screen (grams or % of calories), week strip, calendar, and per-day view of past logs (Today on any day)
- ✅ Weekly averages vs goals (Week screen; averages over logged days only)
- ✅ Saved meals ("My Chipotle bowl" = 5 components, logged in one tap): saved from a logged meal, logged from the Meals tab or search. Or built from scratch: Add Food → Meals → Create a meal, then add foods by search, history, scan or quick add without logging them. Foods can be added to or removed from a saved meal later.

### M7: A food database you can trust (planned 2026-12-04)
Goal: MacroFactor-level data. Searching a common food gives one obviously right entry, with the right numbers, every time. An audit on 2026-12-04 found:
- **Defaults include cooking fat you didn't add.** FNDDS "NFS" and "NS as to fat" foods assume fat was added, and they win search: "salmon" 274 kcal / 18.4 g fat per 100 g (plain baked ≈ 206 / 12), "broccoli, cooked" 3 g fat (plain ≈ 0.4), "sweet potato" 4.5 g fat (plain baked ≈ 0.2), "shrimp" 6.7 g fat (≈ 1).
- **The same food, several times.** 2,467 generic foods are exact macro copies under different names ("Salmon" = "Salmon, baked or broiled"). About 4.9k near-duplicate grocery products.
- **Raw, cooked and dry aren't clear.** "white rice" lists dry rice (~360 kcal) next to cooked (129) with nothing on the row saying which. "jasmine rice" has no generic entry, so its top hit is dry.
- **Store brands crowd generic searches** ("ground beef", "olive oil", "white rice": 6–7 store brands with the same name).
- **Nothing checks the numbers.** 5% of grocery products fail a 4/4/9 energy check (off by more than 15%), and the golden set only checks names.
- **Restaurant data is 2018** (25,828 of 26,055 items), and 56% have no weight.

Phases:
1. **Make correctness testable (~1 day).** Build-time data checks with a report. `scripts/data/verified_foods.csv`: hand-picked foods, each checked against a second, independent USDA lab record, with the query it should answer. Those foods get a **verified check mark** in the app. The eval reports how often a query's top result has the right numbers, not just the right name.
2. **Curated common foods (~3–4 days, the big win).** Grow the verified list to ~1,500 foods people actually log, with clean names, raw/cooked/dry spelled out, plain preparation by default (no added fat or salt), the best USDA source (Foundation, then SR, then FNDDS), and real portions ("1 large", "1 cup cooked", "4 oz raw", "1 scoop"). They rank first; the rest of USDA stays below.
3. **Clean results (~1–2 days).** Merge exact duplicates. Generic queries show the common food first and at most a couple of brands ("ground beef" → 93/7, 85/15, 80/20, raw and cooked). Rows show raw/cooked/dry and calories for a real portion.
4. **More options (ongoing).** Fill gaps the common list exposes (jasmine and basmati rice, ground meats by lean %, deli meats, protein powder per scoop), 2026 numbers for the chains you eat at, an online fallback for text search (USDA FDC API, Open Food Facts) cached into your foods like scans, and a grocery pack rebuild each USDA release.

**What the check mark means:** a person picked this entry as the right one for that food, it passes every data check (`scripts/datacheck.py`), and its numbers are USDA lab measurements: SR Legacy and Foundation foods are measured directly, and FNDDS foods (calculated from recipes, which is where the added fat comes from) must agree with a lab record within 10% or 10 kcal, and 10% or 1 g for each macro. Separate lab analyses of the same food differ by about that much (bananas: 89 vs 97 kcal). Chain items get it when they're copied from the chain's own current (2025+) guide with the guide named, and their numbers add up. Grocery products (manufacturer-submitted) and 2018 MenuStat items never get it. The build fails if a verified food goes missing, gets a data issue or drifts from its reference.

**Phase 1 done (2026-12-04).** `scripts/datacheck.py` (checks, shared by the builds), `scripts/check_data.py` (report), `scripts/data/verified_foods.csv` (99 everyday foods), `food.issues` and `food.verified` in core.sqlite (schema 3), a green check mark (`checkmark.seal.fill`) in search, History, Favorites, My Foods and Food Detail, and a numbers check in `eval_search.py`. Results:
- **137 verified foods:** 99 generic, 38 chain items from 2026 guides. Six Five Guys override rows fail the energy check (calories don't add up from their macros), so they stay unverified until rechecked against the guide.
- **Baseline: 72 of 95 verified queries (76%) put a food with the right numbers on top.** The misses are Phase 2's list: fat-added defaults ("egg", "egg white", "salmon", "shrimp", "black beans", "lentils", "chickpeas", "oatmeal", "quinoa", "sweet potato", "cooked broccoli", "green beans"), raw vs cooked ("chicken breast raw"), and ranking ("tofu" → tempura tofu, "deli turkey" → sliders, "brown rice" → puffed brown rice, "sirloin steak" → a store brand).
- **Data issues:** generic foods 0.3–0.5% (sugar substitutes, high-fiber spices, a few USDA rounding slips); MenuStat 5% energy mismatches (mostly drinks with alcohol, which MenuStat doesn't list, and items missing fat or protein); 24 MenuStat items with impossible weights are now logged per serving. Grocery pack: 4.2% energy mismatches, 0.3% more sugar than carbs, 0.2% over 100 g of macros per 100 g. The pack wasn't rebuilt (that needs a new release); its checks run in the report.

**Phase 2, first pass done (2026-12-04): 388 of the ~1,500 common foods.** `verified_foods.csv` now sets each food's name, extra search words, portions ("1 large egg=50", "1 tbsp=14", "1 shot (1.5 fl oz)=42") and an optional ranking nudge. Verified foods rank first: they all get the same boost (`VERIFIED_BOOST`), so the name match decides among them, and the nudge settles ties (raw cuts get -1 so "ribeye" shows cooked first and "raw ribeye" shows raw; chocolate milk gets -3 so "chocolate" stays candy). No search code changed, so the Swift port needed nothing. Results:
- **426 verified foods:** 388 generic, 38 chain. Covered: eggs; chicken, turkey, beef cuts (ribeye, NY strip, filet, flank, sirloin, brisket, pot roast), ground beef, turkey, chicken, pork and lamb by lean %; pork cuts, ham, bacon, sausages, hot dogs, deli meats; 20+ fish and shellfish, raw and cooked; milk by fat %, yogurt, 20 cheeses, cream, ice cream, plant milks; rice, pasta, quinoa, couscous, barley, bulgur, cooked and dry; flours; 12 breads, buns, tortillas, pita, naan, bagels, English muffins; oats, grits, cream of wheat, waffles, crackers, popcorn, chips, pretzels; 10 beans and lentils; 15 nuts, seeds and nut butters; 8 oils and fats; about 75 fruits and vegetables; 15 condiments and sweeteners; coffee, tea, sodas, juice, beer, wine, spirits.
- **Right numbers: 343 of 343 verified queries (100%)**, up from 76%. Golden set: 189 queries, top-1 99%, top-3 100%. The one top-1 miss is "burger" (a branded "Burgers" comes first, and a sandwich has no lab reference to verify against).
- **Same name, other numbers:** the build now warns when an unverified food has a verified food's name and different numbers. Each one was renamed in `food_overrides.csv` to say what it is ("Egg, fried with fat", "American cheese food", "Tahini (USDA survey value)").
- **Where USDA sources disagree:** newer Foundation analyses of some nuts (hazelnuts, Brazil nuts, pine nuts) differ from SR Legacy by 10–20% in carbs and fat. The verified entries use the SR/FNDDS values, which match most package labels.

**Phase 2, second pass done (2026-12-04): 462 generic foods.** No new verification rule was needed: SR Legacy has lab analyses of many dishes and brand products that the newer FNDDS entries can be checked against.
- **Added:** 12 cereals matched to their SR brand records (FNDDS dropped brand names, so they're named "Cereal, toasted oats (Cheerios-style)", "Cereal, fruit rings (Froot Loops-style)"); milk, white and dark chocolate, candy-coated chocolate (M&M's-style), gummies, licorice, marshmallows, fruit snacks; Oreo-style, chocolate chip and oatmeal cookies; granola bars; whey and soy protein powder (USDA's averages, 1 scoop = 30 g); chocolate hazelnut spread; fast-food hamburger and cheeseburger, cheese pizza, fries, chicken tenders, tacos, bean burrito, boxed mac and cheese, scrambled eggs, omelet, poached egg, mashed and boiled potatoes, hash browns, fried chicken breast, canned chicken noodle and tomato soup, chili, lasagna, beef stew, potato salad, coleslaw; frozen fruit, canned fruit in juice or syrup, applesauce, canned vegetables and tomatoes, tomato sauce, grape, pineapple and grapefruit juice.
- **Search:** a hand-written nickname (from `verified_foods.csv` or `food_overrides.csv`) that is the whole query now ranks the food as if it were its name, so "burger" finds "Hamburger, fast food, plain" and "canned tomatoes" finds "Tomatoes, canned, diced". The build stores those nicknames after a "|" in `food.keywords`, one phrase per comma, so synonyms.tsv words ("muffin" for English muffin) don't trigger it. Same rule in `foodsearch.py` and `FoodSearch.swift`, with a Swift test.
- **Fast-food basics are generic:** an unbranded SR "Fast foods" item on the verified list is filed as a generic food, so it isn't buried like a chain item nobody named.
- **Brand names in the query still go to the brand:** "honey bunches of oats" shows Post's products first, as the branded golden set expects. The "-style" foods match the brand's name words but don't override it. Which of a brand's products comes first (plain Cheerios before Multi Grain) is Phase 3.
- **Results:** 500 verified foods (462 generic, 38 chain). Right numbers: 417 of 417 verified queries. Golden set: 189 queries, top-1 100%, top-3 100%.
- **Still not verifiable:** foods with no USDA lab record to compare against, such as most sandwiches and restaurant entrées, salads with dressing, smoothies and KIND-type bars. These stay unverified unless the label becomes an accepted reference.

**Phase 3 done (2026-12-04): clean results.**
- **Duplicates left out of search (252 foods).** The build marks a generic food `duplicate_of` another, and leaves it out of the search index, when another food has exactly its numbers (kcal, macros, fiber, sugar, sodium) under a name that says more. Mostly FNDDS "not further specified" foods, which copy their most common kind: "Rice, cooked" is "Rice, white, cooked, no added fat", "Grits" is "Grits, ..., fat added", "Yogurt, Greek" is the low-fat fruit one. Search now shows the name that says what the food is. Also a verified food's "no added fat" copy. Zero-calorie foods (water, tea, diet soda) share numbers without being the same food, so they're left alone. The rows stay in core.sqlite (schema 4), so History, recents and favorites that point at them still open. Results with the same name were already merged at search time.
- **At most two brands on a generic search.** Unless the best result is itself a product or chain item whose brand isn't typed, at most 2 of those rank among the other results and the rest follow them, so "white rice", "olive oil" and "greek yogurt" aren't crowded by store brands. Naming the brand ("chobani greek yogurt", "minute rice") lifts the limit, and a query that only products match well ("doritos") ranks as before. `BRAND_LIMIT` in `foodsearch.py`, `brandLimit` in `FoodSearch.swift`.
- **Rows show an amount people eat.** A row shows the food's first portion and its calories, and "+" logs it, so the build now orders USDA portions: a single small piece under 20 g ("1 grape", "1 berry", "1 leaf", "1 slice, snack-size") goes last unless it's a spoonful or packet; "1 fl oz" of a drink gives way to its cup, can, glass or bottle; small, miniature, thin, kids' and "any size" give way to medium or regular; "1 cup" of something with 300+ kcal per 100 g (oil, mayonnaise, sugar) gives way to a spoonful. ", NFS" is dropped from portion labels, and "1 oz yields" (a cooking yield) is left out. 73 verified foods got hand portions where USDA has none or only odd ones: juices per cup, nuts and seeds per ounce, dry grains per 1/4 cup, dry pasta per 2 oz, cooked meat and fish per 3 oz, raw per 4 oz, flours per 1/4 cup. Examples: blueberries 1 cup (was 1 berry), bread 1 regular slice (was snack-size), olive oil 1 tablespoon (was 1 cup), orange juice 1 cup (was 1 fl oz), rice cake 1 cake (was a 45 g bag).
- **Raw, cooked and dry on rows:** verified names already spell it out; the two vague defaults that top one-word searches are renamed "Steak, cooked (cut not specified)" and "Ground beef, cooked (fat % not specified)".
- **Results:** golden set 189 queries, top-1 100%, top-3 100%; right numbers 417 of 417; all Swift tests pass. New tests cover the brand limit, hidden duplicates still opening, row servings, a named brand's plain product and merged grocery duplicates.
- **Follow-up, same day:**
  - **A named brand's plain product first.** "cheerios" now opens with "Cheerios Cereal" (was Multi Grain), "lays" with "Lay's Regular". A grocery product whose name has every query word and otherwise only its brand and category or default-flavor words ("cereal", "chips", "original") takes the place of the brand's best-scored item. It only trades places with that brand's own items, so a brand named like a food ("Pistachio", "Oyster" crackers) can't climb over the generic food; a first try as a score bonus did exactly that and was dropped. Chain menus have no plain product, and a product that doesn't repeat the brand ("Chips" by Doritos) doesn't count. Across the 513 golden and verified queries, "cheerios" is the only top result that changed.
  - **Near-duplicate grocery products merged at search time.** About 7,000 products in the pack are the same item listed twice, with the words reordered, a plural, or the brand spelled two ways ("Fresh & Easy" / "Fresh&Easy", "Harris-Teeter Inc." / "Harris Teeter"). Results now show one of each: same name words in any order, same brand without company words, and kcal and macros within 5%. Products with the same name but different label numbers both stay. The pack wasn't rebuilt, so its published checksum is unchanged.
  - **Servings for unverified foods.** Two more rules: a whole cake, loaf, roast, recipe, package or head of lettuce (over 300 g, and over 400 kcal or named so) gives way to a slice, cup or piece (coffee cake 1 slice, not 2,100 kcal; milkshake 1 cup; instant gravy 1 serving); a drink USDA lists only per fluid ounce gets "1 cup (8 fl oz)" from its own fluid-ounce weight. Unverified foods whose first serving is over 1,200 kcal went from 21 to 5: two whole pepperonis, a kielbasa and a package of frosting mix with no smaller USDA portion, and a calzone, which really is one serving. No generic food defaults to "1 fl oz" any more. A dense food with only a cup has no spoonful to switch to, so sweetened condensed milk still opens at 1 cup (980 kcal).
**Phase 4, first pass (2026-12-04): more options.**
- **Fresh results right after launch.** Typing fast on a fresh launch could show an older keystroke's results: each keystroke's search queued behind the last on the database actor. A search whose task was cancelled now stops its SQLite queries (a progress handler checks `Task.isCancelled`), so the newest search runs at once. Search only: a cancelled detail or barcode lookup is never mistaken for "not found".
- **Gap foods.** USDA has no jasmine or basmati record, so `verified_foods.csv` can now add a food of Tally's own: a `tally:<name>` row takes the numbers and portions of its SR or Foundation reference ("Rice, jasmine, cooked" is long-grain white rice, SR 168878). Added jasmine and basmati rice (cooked and dry), deli roast beef, chicken breast and black forest ham (Foundation lab records), bologna, bratwurst, prosciutto, liverwurst, pastrami, mortadella, Polish sausage, turkey bacon, corned beef (cooked and canned).
- **Online search.** Below the results, "Search online for …" asks Open Food Facts (free, no key) for products named like the search. Results must have every typed word, calories that add up from their macros (shopper-entered typos drop out) and aren't repeats of each other or of the results already shown; a product the grocery pack has (same barcode) shows as the pack's copy. Opening or logging one keeps a copy in your foods, like a scan, so it comes back in search and History offline. It runs only when tapped, since Open Food Facts asks apps to keep searches to about 10 a minute. **The USDA FDC API was left out:** the grocery pack already is USDA's branded data, its search found nothing for "kodiak waffles" (Open Food Facts found it first try), and its demo key allows about 10 searches an hour.
- **2026 chain numbers, read from the chains' own sites in December 2026** (`restaurant_overrides.csv`, each row naming its page). Chick-fil-A: Chicken, Deluxe, Spicy and Grilled sandwiches, 8-ct nuggets and grilled nuggets, 3-ct strips, medium waffle fries, medium mac & cheese, Chick-fil-A Sauce, chicken biscuit. McDonald's: Big Mac, Quarter Pounder and Double Quarter Pounder with Cheese, Cheeseburger, McDouble, McChicken, McCrispy (plain, Spicy, Deluxe), Filet-O-Fish, 10 McNuggets, medium fries, Egg McMuffin, Sausage McMuffin with Egg, hash browns. Taco Bell: Crunchy Taco, Soft Taco, Crunchwrap Supreme, Burrito Supreme. Every row's calories add up from its macros. **Not done:** Chipotle and the rest of Taco Bell show nutrition only in JavaScript calculators (Chipotle's last PDF is from 2021, too old for the check mark), and McDonald's pages refuse automated reads, so they were read in a browser.
- **Third pass of common foods:** doughnuts, cookies, angel food and pound cake, Danish, apple pie, blueberry muffin, biscuits, homemade pancakes, French toast, cornbread, chocolate cake, beef jerky, pickles, olives, sauerkraut, kimchi, tempeh, egg substitute, canned coconut milk, ghee, ground bison, duck, Red Bull and Monster, energy drink, chicken salad, corned beef hash. Each FNDDS dish names an SR lab record of the same dish (numbers that happen to agree with a different food don't count).
- **Grocery pack rebuilt (release 2026-10-29.2, published 2026-12-05).** One product sold in several sizes is now stored once, with every size's barcode: same name words and brand, and the same label numbers allowing for rounding at small servings (a 20 g serving's protein rounds to the gram). Its serving is the one most of the sizes print, never an age-labelled one ("Cheerios Cereal" opens at 1 bowl, 28 g, not a toddler's 3/4 cup). A cereal serving "with 1/2 cup skim milk" has the milk clause dropped, or no serving at all when the grams include the milk. 375,697 foods (was 386,452; 50,899 other sizes merged). A diary entry saved under a merged size's barcode still opens: `detail(sourceID:)` falls back to the barcode table. `PACK_REVISION` in build_branded_db.py makes the release name new so installed apps see an update; `scripts/publish_branded.sh` uploads it as GitHub release `branded-<release>` and then updates `Tally/Resources/branded_pack.json`.
- **Results:** 583 verified foods (515 generic, 68 chain). Right numbers: 470 of 470 verified queries. Golden set: 189 queries, top-1 100%, top-3 100%.
- **Still open:** the pack has no plain Oreo cookie under the Nabisco brand. Unverified foods' servings are rule-based, not hand-checked.

**Phase 2 fourth pass and Phase 4 second pass (2026-12-05).**
- **A named chain's menu before its groceries.** A chain that also sells groceries now opens with its menu: "taco bell taco" → Crunchy Taco (was the seasoning mix), "chick fil a sauce" → the restaurant's Chick-fil-A Sauce (was the bottled one). The brand words in the query are set aside and the rest has to match the item (`brand_rest`, `matches_rest`); then `chain_first` moves the chain's matching menu items to the front of that brand's slots, counting grocery brands named like the chain ("Wendy's Frosty") as the same brand. Groceries the menu doesn't match keep their place ("taco bell taco seasoning" → Taco Seasoning Mix), and so does a grocery product named exactly what was typed when the menu has no such item ("arbys sauce" → bottled Arby's Sauce). A brand-only query lets brand words count as name words for grocery products only, so "pizza hut" still opens with the menu.
- **A brand's own products first.** A product that doesn't repeat its brand counts as the brand's plain product when its name is a default flavor ("original", "regular", "classic", "plain"): "pringles" → Pringles' "Crisps Original" (was Kellogg's "Pringles Crisps Sriracha"), "tostitos" → "Original Tortilla Chips", "hidden valley" → "The Original Ranch". Only grocery products take part, so chain menus aren't reordered. Same rules in `foodsearch.py` and `FoodSearch.swift`, with Swift tests and five new golden queries.
- **152 more verified foods** (667 generic): more produce, beef, pork, lamb and game cuts, wild salmon, dairy (kefir, buttermilk, evaporated and condensed milk, queso fresco), grains and noodles cooked and dry, condiments, vinegars and dressings, desserts and pies, coffee creamers, juices, spices, tofu, beans, soups and broths, frozen snacks. Thousand Island and cocoa powder were left out: their USDA records fail the data checks.
- **Chipotle:** 29 ingredients from the US Nutrition Facts menu PDF (March 2025, linked from chipotle.com's nutrition calculator), with portions in ounces and grams, plus Smoked Brisket from the calculator. **Taco Bell:** 111 items from tacobell.com's Full Nutrition Info table (served by Nutritionix, updated 2026-12-04): tacos, chalupas, gorditas, burritos, Cantina Chicken, quesadillas, nachos, sides, sauces, breakfast, Freezes and fountain drinks in 16/20/30 oz. Renamed items replace their 2018 entries ("Grilled Breakfast Burrito" → "Cheesy Toasted Breakfast Burrito", "Border Sauce, Hot" → "Hot Sauce"). Limited-time items were left out.
- **Results:** 871 verified foods (667 generic, 204 chain). Right numbers: 622 of 622 verified queries. Golden set: 194 queries, top-1 100%, top-3 100%.

**Phase 2 fifth pass (2026-12-05): past 1,500 verified foods.**
- **700 more verified foods** (1,367 generic). Produce, spices, nuts and juices; meat, fish, cheese and dairy; breads, crackers, chips, cookies, pies and desserts; drinks, wines, sauces, soups, dry beans and soy; cooked fish, meats and frozen meals. 264 of them are FNDDS dishes made from a single SR food, so that SR food is their reference (the build's auto-reference). They start one point lower (`boost` −1) so the hand-picked food of the same name keeps first place.
- **Each verified query was checked against all the others.** When a new food took a query from an older one, it got a nickname, a narrower query ("raw grouper", "coho salmon raw", "jarred cheese sauce") or a lower boost. The plain queries "chicken", "steak" and "water" still open with the plain food. Unverified foods named like a verified food with different numbers were renamed: "(USDA survey value)", "(older analysis)", "cooked with fat".
- **Servings for dense foods:** an ounce of nuts, brittle and almond paste; a tablespoon of dulce de leche, cream and dressings; 15 slices of pepperoni; a 1.5 fl oz shot of Scotch. No verified food opens above 620 kcal. Survey names were made plain ("Soft drink, pepper type" → "Soda, pepper type (Dr Pepper style)", "Fruit butter" → "Apple butter", "Topping, marshmallow" → "Marshmallow creme").
- **Left out:** hot chocolate (FNDDS, no reference), firm tofu, light unsweetened soy milk, Ensure, jarred salsa and Italian ice (their numbers disagree with every reference or fail the data checks).
- **Results:** 1,571 verified foods (1,367 generic, 204 chain). Right numbers: 1,322 of 1,322 verified queries. Golden set: 194 queries, top-1 100%, top-3 100%.

**Grocery pack revision 3 (published 2026-12-05).** `PACK_REVISION = 3`, GitHub release `branded-2026-10-29.3`, 375,685 foods, 193.8 MB; `Tally/Resources/branded_pack.json` points at it.
- **Servings from an older record of the same barcode.** The newest USDA record sometimes loses the serving an older record printed: weighed with the milk ("3/4 cup with 1/2 cup skim milk", 150 g, while older records say "3/4 cup (27g)"), missing, or a name instead of an amount ("Frosted Cheerios" vs "1 cup (36g)"). The build now borrows the older serving when the newest has none, and replaces a "1 serving" fallback only when the grams agree. 13,296 products changed: 3,276 more foods have a serving, and "1 serving" labels fell from 12,830 to 6,066. Blueberry Cheerios opens at 3/4 cup (27 g) instead of 100 g. A dry serving borrowed for a record weighed with milk is dropped when the numbers per 100 g are below 250 kcal, meaning they cover the milk too; no product hit that.
- **Qualifiers after a bar removed** from serving labels: "11 chips | about" → "11 chips" (4,274 labels).
- **App:** the grocery card keeps saying "update available", with an Update button, while an update downloads or after it fails (it switched to "Add grocery brands" mid-download).

### M8: Siri and notifications (planned 2026-12-15)

**Where it starts.** No notifications at all yet. App Intents exist only for widgets and controls (`Shared/WidgetIntents.swift`: `OpenTallyIntent`, plus the hidden `LogQuickItemIntent` / `UndoQuickLogIntent`), and there's no `AppShortcutsProvider`, so Siri and Shortcuts know almost nothing about Tally. Everything below is on-device and free: local notifications (no push server, which a free Apple ID can't sign anyway) and App Intents (no SiriKit entitlement needed).

**Decisions needed before starting**
1. **Deployment target 18 → 26.** Foundation Models (on-device language model), interactive snippets and the newer Siri context APIs need iOS 26. Raising the target is simpler than `@available` checks everywhere; keeping 18 means Phase C sits behind availability checks and does nothing on older phones.
2. **Plain-English logging.** "Non-goals for v1" says no AI parsing. Phase C reverses that, but only for Siri/Shortcuts, on-device, always matching against Tally's own database (the model splits the sentence into foods and amounts; it never makes up nutrition numbers), and it always confirms before logging.

#### Phase A: One place that writes the diary (½ day) ✅
Today the UI writes `LogEntry` itself and widgets queue `PendingLog`s. Siri and notification actions add two more writers, so first:
- `Tally/App/DiaryActions.swift`: `log(food:amount:meal:date:)`, `logSavedMeal`, `quickAdd(kcal:macros:meal:)`, `copyMeal(from:to:)`, `undo(batch:)`, `logWeight`, plus read helpers `dayTotals(date)` and `remaining(date)` that use the same per-day goal as Today (Health maintenance, exercise, plan targets).
- Intents defined in the **app target** run in the app's process (launched in the background), so they write SwiftData directly through `DiaryActions`. Widget-extension intents keep using the `PendingLog` queue.
- Move the existing screens' save paths onto it where it's a straight swap; don't refactor UI beyond that.
- Tests: `DiaryActionsTests` (log, saved meal, quick add, undo removes a whole batch, remaining matches Today's numbers).

#### Phase B: Siri and Shortcuts (2 days) ✅
**Entities** (`Tally/Intents/Entities/`)
- `FoodEntity`: id is the food's key (`core:`, `branded:`, `custom:`, `userfood:`). `EntityStringQuery` runs the real `FoodSearch` (Your foods first, so "log my protein shake" finds what you actually eat); `suggestedEntities` = favorites + usual for the current meal.
- `SavedMealEntity` (query by name), `MealSlot` AppEnum wrapping `Meal` ("breakfast", "lunch", "dinner", "snack"/"snacks"); meal defaults to the one for the time of day, as Add Food does.
- `IndexedEntity` on foods you've logged and saved meals so they show up in Spotlight and Siri can resolve them by name.

**Intents** (`Tally/Intents/`), each with a short spoken `dialog` and a small SwiftUI snippet in the app's slate look:
| Intent | Example | Notes |
|---|---|---|
| `LogFoodIntent` | "Log a banana to breakfast in Tally" | Amount defaults to last time's (as the one-tap +). Ambiguous name → `requestDisambiguation` with the top 3. |
| `LogSavedMealIntent` | "Log my usual breakfast in Tally" | |
| `QuickAddIntent` | "Add 400 calories to lunch in Tally" | Optional protein/carbs/fat. |
| `CopyMealIntent` | "Log yesterday's lunch again in Tally" | |
| `CaloriesLeftIntent` | "How many calories do I have left in Tally?" | Read-only. Snippet: ring + P/C/F left. |
| `DaySummaryIntent` | "What have I eaten today in Tally?" | Totals per meal, protein vs goal. |
| `LogWeightIntent` | "Log my weight, 82.4 kilos, in Tally" | Writes the weigh-in like `WeighInView` (and Health). |
| `UndoLastLogIntent` | "Undo my last Tally log" | Removes the last batch from Siri, a widget or a notification. |
| `OpenTallyIntent` | already exists | Add to shortcuts: "Scan a barcode in Tally". |

- `TallyShortcuts: AppShortcutsProvider` (max 10) with 2–4 phrases each and `\(.applicationName)`; parameterized phrases for saved meals and meal slots, `updateAppShortcutParameters()` called when saved meals change.
- Every logging intent returns `.result(dialog:view:)` with an Undo button in the snippet (iOS 26 interactive snippet; plain dialog + "say undo" before that).
- After a write: reload widget timelines, Health sync runs through the existing driver the next time the diary query changes.
- Show the Siri tip (`SiriTipView`) once on Today and in Add Food's empty state; a **Siri & Shortcuts** row in Goals that opens `ShortcutsLink`.
- Tests: intent `perform()` against an in-memory container (food resolves, default meal by time, disambiguation list, undo), `AppShortcuts` phrase count ≤ limits.

**As built (2026-12-15).** `Tally/Intents/`: `FoodEntity`, `SavedMealEntity`, `MealSlot`; nine App Shortcuts in `TallyShortcuts` (the eight intents above plus Scan barcode); a hidden `UndoLogIntent` behind each snippet's Undo button, which removes exactly that log.
- Siri answers in plain words: spoken filler ("a", "my", "some") is dropped. A food comes back alone when it's clearly the one meant: the only match, named exactly what was said, or one of your foods or a verified food whose name contains every word said. Otherwise Siri gets the top three to ask about ("chicken sandwich").
- "My usual breakfast" with no saved meal by that name finds the saved meal you usually have at breakfast.
- Before reading or undoing, intents bring in the Quick log widget's queue. After a write they update the widget snapshot's totals (no screen is running `WidgetDriver`) and re-plan notifications, so a Siri log also cancels that meal's reminder.
- Snippets are plain `ShowsSnippetView` with `Button(intent:)` (interactive since iOS 17), not iOS 26 `SnippetIntent`s.
- `ShortcutsDriver` updates the saved-meal parameters and re-indexes your foods and saved meals in Spotlight when they change.
- Siri tips: Calories left on Today, Log food in Add Food's empty History; each stays hidden once dismissed. Goals → **Siri & Shortcuts** lists the phrases and links to Shortcuts.
- Tests: `SiriIntentsTests` (17).

**To check on the phone:** say each phrase; "Log food to breakfast" → Siri asks which food; ambiguous name → pick from three; snippet Undo; Log my weight in lb and kg (and in Health); Today and the widgets update after a Siri log with Tally closed; a meal reminder disappears after logging that meal by Siri; saved meals appear in Spotlight.

**Follow-up (2026-12-15): Siri didn't recognize anything on the phone.** The shortcuts were registered fine; no phrase named a food, so "Log a banana in Tally" or any normal sentence matched nothing. Now:
- **Log What I Ate** (`DescribeMealIntent`) takes the generic phrases ("Log food in Tally", "Log what I ate in Tally", "Log breakfast in Tally"); Siri asks "What did you have?" and any sentence works. Apple Intelligence's on-device model splits it into foods when available (`MealUnderstanding`), else `MealParser`'s rules ("two eggs and toast with butter for breakfast", "a cup of rice", "150 g chicken", "half an avocado", "one and a half cups"). A dish named by the whole group ("mac and cheese") beats its parts. Anything but one clear food is shown to confirm first; it logs as one undoable batch.
- **Log Food** phrases now name the food: "Log banana in Tally", "I had a latte in Tally", for your favorites and the foods you usually log (`FoodEntityQuery.suggestedEntities`, 40).
- A spoken amount with no unit used to be dropped (the one-tap rule only knows unit labels); `SpokenAmount` handles numbers, weights and portion words ("cup" → 2 × "1/2 cup").
- 10 App Shortcuts (the limit). Tests: 23 in `SiriIntentsTests`.

**"Log 5 eggs into Tally" in one sentence (2026-12-20).** A Siri phrase can only hold one value from a list the app supplies, so `SpokenFoodEntity` puts the amount and food together ("5 eggs", "2 slices of toast") and `LogSpokenFoodIntent` logs it without asking. `SpokenFoods` builds the list: up to 25 of your foods by everyday name ("Apple, raw" → "apple"), then 18 everyday foods tied to fixed database entries; 240 values at most, with three phrases, to stay under iOS's limit of about 1,000. This replaced the by-name phrases on `LogFoodIntent`, which stays in the Shortcuts app. A spoken "slice" now means a regular slice, and a plain food ("butter") is no longer taken for one you log ("peanut butter") without asking.

**Any sentence, on iOS 27.3 (2026-12-20).** `TallyTools.swift` makes ten intents `ToolIntent`s, so Siri's model can pick one and fill it in from any sentence that names Tally: "In Tally, I had two eggs and toast with butter for breakfast". Earlier releases keep the fixed phrases.
- Siri chooses from each intent's title, description and parameter descriptions, so edit those with care, then check with `xcrun sirimetadataanalyzer <Tally.app>`. Left as they are: nine entity properties with no description, which needs a 27.3 deployment target.
- `LogFoodIntent` and `LogSpokenFoodIntent` aren't tools; they'd compete with `DescribeMealIntent`.
- Siri finds foods and saved meals for tools through Spotlight only, so both are indexed by everyday name too ("apple", "usual breakfast").
- `DescribeMealIntent` now logs clear foods right away, several at once included, and asks only when a food is a guess or missing (this replaces "always confirms" in decision 2; Undo is one tap).
- Articles report that Siri stops using an app's fixed phrases once it has tools; Apple's guide in Xcode says App Shortcuts keep working. Check on the phone.
- Tried on the phone (27.3, 2026-12-20): "Log 5 eggs into Tally" works. Still to try: several foods in one sentence, and the other actions.
- The simulator can't run this: it needs a phone with Apple Intelligence on 27.3. App Store builds reportedly can't use it yet.

**Coach (2026-12-21, branch `Siri`).** The Coach tab takes what you ate and where ("Big Mac and medium fries at McDonald's"), looks it up, and shows a card to check, adjust and add; one Undo removes it all. Lookup only for now: each message stands alone, and it logs to today. The screen follows the Siri app: full screen with a back button, a faint mark, and + / field / microphone in glass at the bottom. The microphone uses on-device speech recognition and sends after a 2-second pause.
- Shared with Siri: `SpokenItem.place` says where a food came from. `PlaceParser` finds it, `ChainNames` matches it to a chain in `core.sqlite` (nicknames included), and `MenuLookup` searches only that menu. Off the menu, or at a place with no menu, it's a typical food and says so.
- Build-your-own menus (Chipotle) list ingredients, so "chicken bowl with rice" is chicken and rice.
- Sentences the rules match clearly are answered at once; the rest go to the on-device model, with 8 seconds before the rules' answer is used. The model's meal, place and units count only when they were said.
- **Restaurants outside the database (2026-12-21).** `RestaurantLookup` finds the place in Apple Maps, reads the menu on its own website (pages, PDFs, pictures of menus, JavaScript menus) and shows the dish's menu line and photo when it has one. Free, no key, no server. The restaurant's name and rough location go to Apple Maps, and its website is opened.
  - **Real numbers first.** `NutritionTable` reads the restaurant's own nutrition guide (PDF or web table) when its site links one, e.g. Nation's "Two-Egger" 700 kcal, and takes off what wasn't eaten ("didn't eat the hash browns", −440) when the guide lists it. Rows whose calories don't match their macros aren't used. Sites that refuse plain requests are opened in a hidden web view.
  - Without a guide, calories come from `SimilarDishes`: the same kind of dish at 32 sit-down chains that publish numbers. On 244 published dishes with their own chain left out it's typically 36% off, and 61% fall in the range shown (±50%). Apple's model guessing calories was 70 to 90% off in a small trial (18 dishes), so it only says what kind of dish something is ("morning bun" → cinnamon roll), from the menu's words and photo.
  - Once logged, the dish is one of your foods, so next time there's no lookup; edit it if you find real numbers.
  - Not covered: Yelp and Google photos (paid keys), restaurants with no website, names with "and" in them. Apple's larger cloud model needs an entitlement from Apple.
- **Corrections (2026-12-21).** `MealFollowUp`: "that's wrong, it's a …", "I also had …", "no syrup" and "it was from …" change the answer before; adding the corrected one replaces what was logged. The rules put back foods the model drops.
- **The model reads the conversation (2026-12-21).** `MealReading`: Apple Intelligence's on-device model sees the meal so far and the new message, says whether it's a new meal, a change or a question, and labels each food (amount, left out, which earlier food it is). Code builds the meal from that and checks every label against the message's words (places, amounts, "no"/"skipped", units). One reader for the Coach and Siri. Scored on 77 written conversations: 72 right, against 31 for the rules and 17 of 32 new meals for the old model step; about 2 s on a Mac, 8–13 s in the simulator. `CoachReply`: the model only says what a question is about; meal and day questions are answered from Tally's numbers, and only general advice is the model's own words, with no numbers. Apple's Private Cloud Compute model needs a paid account and an entitlement, so it isn't used.
- **Photos (2026-12-21).** `PhotoReading`: take or choose a photo in the Coach, with words if you like ("from Nation's, no hashbrowns"). The on-device model only names the foods; `CoachModel.Size` is tapped for each (a bite to 3×), and Add waits for it unless the amount was said or it's a restaurant's own serving. Foods you name beat the photo's. The photo isn't saved or sent anywhere. Needs iOS 27 and Apple Intelligence; hidden otherwise.
  - Why taps: on 40 weighed cafeteria plates (Nutrition5k) the model's own calories were typically 29–30% off, against 39% for guessing the same number every time, and it said about 150 g for nearly everything. The right foods with taps about 30% off come to 22% (worked out, not measured with people).
  - The prompt has no example foods: the model reports seeing them. General names ("fish", "roasted mushrooms") are looked up by plainer ones, which otherwise find fish sauce and a flatbread.
- Gaps: Subway lists 6-inch subs only, so a footlong comes back as a typical sub. The model is much slower in the simulator than on the device itself, so judge its speed on the phone.

#### Phase C: Apple Intelligence (1½ days, needs decision 1 and 2) ✅ (on-screen awareness on Food Detail only)
- **"Log what I ate":** `DescribeMealIntent(text: String, meal: MealSlot?)`, phrase "Tell Tally what I ate". Foundation Models (`LanguageModelSession` with a `@Generable` `[ParsedItem { name, quantity, unit }]`) splits "two eggs, toast with butter and a coffee" into items; each goes through `FoodSearch` + `PortionParser` (cups/slices/large/grams). A confirmation snippet lists matches with amounts and kcal; you confirm, edit in the app, or cancel. Not available (older phone, AI off) → the intent opens Add Food with the text in the search box.
- **On-screen awareness:** Food Detail and Today publish an `NSUserActivity` with the entity identifier, so "log this to dinner" or "how much protein is in this" works while looking at a food.
- **Better Siri matching:** clear `IntentDescription`s, parameter summaries and synonyms on every intent and entity; Siri's language model uses these to route paraphrases ("put a coffee on my breakfast") without exact phrases.
- Tests: parser with a stubbed model output (multi-item, units, "a couple", unknown food), fallback path when the model is unavailable.

**As built (2026-12-16).** "Log what I ate" shipped with the Siri fix above. The rest:
- **Nothing found** → Tally comes to the front (`continueInForeground`, `supportedModes` background + dynamic foreground) with Add Food searching for the first food said, on the meal said. `AppRoute` carries the query.
- **On-screen awareness:** Food Detail publishes an `NSUserActivity` with the food's `appEntityIdentifier`, so "log this to dinner" fills `LogFoodIntent` and "how much protein is in this" runs the new `FoodNutritionIntent` (not an App Shortcut: the 10 are taken; Siri reaches it through its description and the entity). `FoodEntity` now has serving, calories, protein, carbs and fat as properties. Today has no entity to publish (a day isn't one), so it's left out.
- **Model output is checked:** a food the model names with no word of it in the sentence is dropped.
- Tests: 26 in `SiriIntentsTests`.

**To check on the phone:** open a food and say "log this to dinner" and "how much protein is in this"; "Log food in Tally" → a made-up food opens Add Food searching for it.

#### Phase D: Notifications (2 days) ✅
**Leftovers, as built (2026-12-20).**
- **Background refresh** (`BackgroundRefresh`, SwiftUI `.backgroundTask(.appRefresh)`; `Tally/Info.plist` holds the background mode and task identifier, the rest is still generated). Tally asks for a wake-up no sooner than 12 hours after it goes to the background, and again each time it runs; iOS picks the moment, and doesn't wake an app that was swiped away. It plans the next week but leaves today's reminders alone, since Health can't be read while the phone is locked. After 14 days with nothing logged or weighed it stops planning, so the reminders run out instead of going on forever.
- **New grocery database:** `PackUpdate` reads `branded_pack.json` from the latest GitHub release about once a day (in the background or when Tally opens), only with a pack installed. A newer release this build can read is offered in Add Food and announced once, the next morning at 10 (passive; toggle in Goals → Notifications). It's never downloaded by itself. `scripts/publish_branded.sh` now uploads the manifest with the pack; releases up to 2026-10-29.5 don't have it, so the first one announced is the next one published.
- Tests: `BackgroundRefreshTests` (6).

**Infrastructure**
- `Tally/Notifications/NotificationPlanner.swift`: a pure function `plan(settings, diary facts, plan, now) -> [PlannedNotification]` (id, date, title, body, category, interruption level). All the logic is here, so it's unit-tested without a device.
- `NotificationScheduler`: diffs the plan against pending requests and adds/removes. iOS keeps at most 64 pending, so it plans a rolling 7 days.
- `NotificationDriver` (same pattern as `HealthSyncDriver`): re-plans on diary changes and when the app becomes active. A `BGAppRefreshTask` re-plans if the app isn't opened for days (Info.plist: background modes + task identifier).
- `UNUserNotificationCenterDelegate` in the app: taps route through `AppRoute`; background actions call `DiaryActions`. Categories with actions, `threadIdentifier` per kind, `.passive` for summaries, `.active` for reminders.
- Permission is asked the first time you turn a notification on, never at launch. Denied → the settings row says so with a button to Settings.

**Notifications** (settings screen under Goals → **Notifications**, each with its own toggle and time)
| Kind | Default | When | Actions |
|---|---|---|---|
| Meal reminders | on (B/L/D) | Your usual time for each meal (median log time over 30 days, else 8:00 / 12:30 / 18:30), only if that meal is still empty; logging the meal cancels today's reminder | **Log usual** (top saved meal or usual foods, in the background), **Copy yesterday's**, **Add food** |
| Evening wrap-up | on, 20:00 | "650 kcal and 40 g protein left" or "You're 120 over"; re-planned on every diary change so the numbers are current | **Add food**, **Quick add** |
| Protein nudge | off | Afternoon, if protein is under X% of goal | **Add food** |
| Missed-day nudge | off | Next morning after a day with nothing logged; at most one, then quiet | **Open Today** |
| Weigh-in reminder | on if a Plan exists | Morning on chosen days; skipped if you already weighed in (Tally or Health) | **Log weight** (text input action → `logWeight`) |
| Weekly check-in | on if a Plan exists | When the 7-day check-in is due: "Your check-in is ready" (new targets are computed when you open it, since that needs the latest Health data) | **Open Plan** |
| Grocery pack update | on | 10:00 the morning after `PackUpdate` finds a newer pack, once per release | Tap opens Add Food |

- Widget logs (still in the `PendingLog` queue) count as logged for "meal still empty" checks, so a widget tap also silences the reminder.
- Quiet hours: nothing between 21:30 and 7:00 unless you set a time there yourself.
- Tests: `NotificationPlannerTests` (meal logged → no reminder; usual-time learning; wrap-up text for under/over; 64 cap; missed-day fires once; weigh-in skipped after a weigh-in; quiet hours; time zone and DST change).

#### Phase E (optional): Live Activity
A Lock Screen / Dynamic Island "calories left today" that updates as you log. Widgets already cover most of this; revisit after D.

#### How it gets checked
- **Without the simulator UI:** `xcodebuild build` and `xcodebuild test` run headless on the iPhone 18 Pro simulator, so every phase ends with the unit tests above passing. That covers the planner, `DiaryActions`, intent `perform()` logic and the parser.
- **Needs you, on the phone** (`scripts/install_iphone.sh`): saying each Siri phrase, the confirmation snippet, notification delivery and timing, background actions (Log usual from the Lock Screen), and that Health and widgets update after a Siri log. Each phase adds its checklist here.

**Order:** A → D → B → C. Notifications don't depend on the AI decisions and are the most testable headless; Siri's basic intents come next; Apple Intelligence last.

### Later (not v1)
Recipes with a per-serving calculator, a full micronutrient screen, and Live Activity (AI plain-English logging moved to M8 Phase C).

---

## Cost: everything is free

| Piece | Cost |
|---|---|
| USDA FoodData Central datasets (generic + branded) | Free, public domain |
| MenuStat restaurant data | Free download from NYC / data.gov (no license stated; see risks) |
| USDA FDC API (gap filling) | Free api.data.gov key, 1,000 requests/hour |
| Open Food Facts API (barcode fallback) | Free, open database (ODbL) |
| GitHub Releases (hosts `branded.sqlite`) | Free |
| GRDB.swift (SQLite library) | Free, MIT license |
| VisionKit barcode scanner, SwiftData | Built into iOS |

The one cost outside the code is Apple's. Running on **your own iPhone is free** with a personal Apple ID in Xcode, but the app has to be re-installed from Xcode every 7 days. TestFlight or the App Store needs the Apple Developer Program at $99/year.

## Storage budget (512 MB max)

| Part | Estimate |
|---|---|
| `core.sqlite`: 12.4k generic foods with full micronutrients, 28.8k portions, search index | **19.1 MB (measured)** |
| Restaurants inside `core.sqlite` (25.8k items, mostly search index for long menu descriptions) | **16 MB (measured)** |
| `branded.sqlite`: 386k products, key nutrients, 442k UPCs, search index | **199 MB (measured)** |
| **Total on the phone** | **~234 MB**, under 512 MB |

All sizes are measured from the build scripts. If the branded pack comes in large, the first thing to cut is products with no UPC and no serving size.

## Risks / open questions

- **Restaurant data is dated.** MenuStat's latest year appears to be 2018, so items and numbers will drift from today's menus. The overrides CSV is the fix for chains you actually eat at. **MenuStat has no stated license.** That's fine for personal use, but check with NYC before any App Store release.
- **USDA names are ugly** ("Chicken, broilers or fryers, breast, meat only, cooked, roasted"). The rule-based cleanup plus override CSV is the biggest manual effort in M1. It's worth it, because good names drive both search quality and how the app feels.
- **Branded data quality varies.** It's what manufacturers submit, so there will be duplicates and odd serving sizes. The build dedupes by UPC, keeping the newest entry.
- **The FDC API key ships in the app.** That's fine for personal and TestFlight use. Before an App Store release, move it behind a tiny proxy on the Cloudflare Workers free tier.
- **Large first download:** the ~200 MB branded pack needs Wi-Fi on first launch. Generic and restaurant foods work immediately without it.

## Sources
- [FoodData Central downloads](https://fdc.nal.usda.gov/download-datasets)
- [DOHMH MenuStat (Historical) on data.gov](https://catalog.data.gov/dataset/dohmh-menustat-historical)
- [MenuStat profile (NCCOR)](https://tools.nccor.org/css/system/105/)
- [SR Legacy documentation](https://www.ars.usda.gov/Arsuserfiles/80400525/Data/SR-Legacy/SR-Legacy_Doc.Pdf)
