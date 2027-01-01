# Nosh

A food diary for iPhone. It tracks food and nothing else: no weight, no exercise, no account.

## Run it

Needs Xcode 26 or later and XcodeGen (`brew install xcodegen`).

1. Create `Local.xcconfig` with the line `DEVELOPMENT_TEAM = YOURTEAMID`, and change the `app.nosh.ios` bundle and group IDs to your own.
2. Run `xcodegen`, then open `Nosh.xcodeproj`.
3. Run on your iPhone. The barcode camera does not work in the simulator, where you type the number instead.

Once it is set up, `scripts/deploy.sh ios` builds, installs and opens it on your paired iPhone.

`tools/build.sh [simulator id]` builds from the terminal without generating an editor index. With no simulator ID it targets the host architecture. Use `NOSH_UNIVERSAL_SIM=1 tools/build.sh` to check both architectures. `swift test --package-path NoshCore` runs the tests.
Launch with `-seedDemo` for a filled, in-memory diary, and `-url nosh://scan` to open a screen.

## Where foods come from

| Source | What | Where it lives |
| --- | --- | --- |
| USDA FNDDS and SR Legacy | 13,012 everyday foods | in the app, works offline |
| NYC Health MenuStat and US chain guides | 26,486 items from 96 US chains. 422 use newer guides and 26,064 use 2018 data. | in the app, works offline |
| Open Food Facts, then USDA Branded | packaged products and barcodes | looked up online, then remembered |
| Google Gemini | estimates for a photographed meal | estimated online from the photo, then remembered |

Photo estimates need your own [Gemini API key](https://aistudio.google.com/apikey), entered in the app and kept in the Keychain. Everything else works without one.

`python3 tools/build_catalog.py` rebuilds `Nosh/Resources/catalog.sqlite`, and `python3 tools/check_catalog.py` checks it.

### Restaurant nutrition

[MenuStat (2018)](https://data.cityofnewyork.us/d/qgc5-ecnb) supplies menu IDs, names and categories. [Selected serving and nutrient facts](tools/restaurant_facts.csv) replace whole panels for exact brand and item matches. The dates below refer to the guide edition or the date checked. They do not establish when a recipe changed.

| Official US guide | Items | Date |
| --- | ---: | --- |
| [Arby's](https://www.arbys.com/nutrition/) | 58 | January 2027 edition |
| [Chick-fil-A](https://www.chick-fil-a.com/nutrition-allergens) | 40 | Checked 2026-12-31 |
| [Chipotle](https://www.chipotle.com/content/dam/chipotle/menu/nutrition/US-Nutrition-Facts-Paper-Menu-3-2025.pdf), page 2 | 25 | March 2025 edition |
| [Dunkin'](https://www.dunkindonuts.com/en/menu/nutrition) | 109 | W1 2027 edition (updated 2026-12-22) |
| [In-N-Out Burger](https://www.in-n-out.com/menu/nutrition-info) | 13 | Checked 2026-12-31 |
| [Panda Express](https://www.pandaexpress.com/nutritioninformation) | 27 | Checked 2026-12-31 |
| [Sonic](https://www.sonicdrivein.com/nutrition/) | 150 | Fall 2026 edition (December 2026) |

The CSV uses kcal, milligrams for sodium, cholesterol and potassium, and grams for other nutrients. Empty fields mean unknown, including potassium for every guide except Dunkin' and Chipotle's less-than-1-g fiber value for large queso. Weight ounces convert to grams. Fluid ounces and count servings stay weightless.

For unqualified Chick-fil-A items, the portions are four Minis, eight Nuggets, small hash browns, a cup of noodle soup and the default sandwiches. Chipotle's flour tortilla is the burrito size and queso is Queso Blanco. Panda Express spring rolls are a pair. Existing diary entries retain their saved nutrients and source.

## Layout

- `NoshCore/`: food model, diary store, catalog search, phrase parsing, product lookup, label parsing. No UI, all tested.
- `Nosh/`: the app, one folder per area. Views change saved data only through `Store`.
- `NoshWidget/`: Home Screen and Lock Screen widgets, and the Control Center scan button.

Colors live in `Nosh/Design/Theme.swift`. Neutrals have zero saturation. Color is only for macros and state.

## License

The code is under the [MIT License](LICENSE). Two things in this repository are not covered by it:

- The food data comes from USDA FoodData Central, NYC Health MenuStat and the restaurant guides above. The guides have no verified open redistribution license. This repository uses selected numerical facts with existing MenuStat identities and excludes guide text, artwork and layouts. See the [US Copyright Office guidance on facts](https://www.copyright.gov/help/faq/faq-protect.html). Products looked up online come from Open Food Facts under the Open Database License.
- `.claude/skills/impeccable` is [Impeccable](https://github.com/pbakaus/impeccable), under its own Apache 2.0 license.
