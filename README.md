# Nosh

A food diary for iPhone. It tracks food and nothing else: no weight, no exercise, no account.

## Run it

Needs Xcode 26 or later and XcodeGen (`brew install xcodegen`).

1. Create `Local.xcconfig` with the line `DEVELOPMENT_TEAM = YOURTEAMID`, and change the `app.nosh.ios` bundle and group IDs to your own.
2. Run `xcodegen`, then open `Nosh.xcodeproj`.
3. Run on your iPhone. The barcode camera does not work in the simulator, where you type the number instead.

Once it is set up, `scripts/deploy.sh ios` builds, installs and opens it on your paired iPhone.

`tools/build.sh [simulator id]` builds from the terminal. `swift test --package-path NoshCore` runs the tests.
Launch with `-seedDemo` for a filled, in-memory diary, and `-url nosh://scan` to open a screen.

## Where foods come from

| Source | What | Where it lives |
| --- | --- | --- |
| USDA Foundation Foods (2026), FNDDS (2024), and SR Legacy | 13,432 everyday foods | in the app, works offline |
| OpenNutrition (2025.1) and NYC Health MenuStat (2018) | 29,969 items from 106 US chains | in the app, works offline |
| Open Food Facts, then USDA Branded | packaged products and barcodes | looked up online, then remembered |

`python3 tools/build_catalog.py` rebuilds `Nosh/Resources/catalog.sqlite`, and `python3 tools/check_catalog.py` checks it.

## Layout

- `NoshCore/`: food model, diary store, catalog search, phrase parsing, product lookup, label parsing. No UI, all tested.
- `Nosh/`: the app, one folder per area. Views change saved data only through `Store`.
- `NoshWidget/`: Home Screen and Lock Screen widgets, and the Control Center scan button.

Colors live in `Nosh/Design/Theme.swift`. Neutrals have zero saturation. Color is only for macros and state.

## License

The code is under the [MIT License](LICENSE). Two things in this repository are not covered by it:

- The offline food catalog combines USDA FoodData Central (Foundation Foods, FNDDS, and SR Legacy), NYC Health MenuStat, and [OpenNutrition](https://www.opennutrition.app) under the Open Database License (ODbL 1.0). Products looked up online come from Open Food Facts under the Open Database License.
- `.claude/skills/impeccable` is [Impeccable](https://github.com/pbakaus/impeccable), under its own Apache 2.0 license.
