#!/usr/bin/env python3
"""Build Nosh's offline food catalog SQLite database.

Stdlib-only. Downloads & caches:
  - USDA FoodData Central Foundation Foods (2026-10-29)
  - USDA FoodData Central FNDDS survey foods (2024-10-31)
  - USDA FoodData Central SR Legacy foods (2018-04)
  - OpenNutrition restaurant items (2025.1, ODbL 1.0)
  - NYC MenuStat restaurant nutrition data (year=2018)

Outputs:
  Nosh/Resources/catalog.sqlite
"""

from __future__ import annotations

import csv
import io
import json
import math
import os
import re
import sqlite3
import sys
import urllib.parse
import urllib.request
import zipfile
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CACHE_DIR = ROOT / "tools" / ".cache"
OUT_DB = ROOT / "Nosh" / "Resources" / "catalog.sqlite"

FOUNDATION_URL = (
    "https://fdc.nal.usda.gov/fdc-datasets/"
    "FoodData_Central_foundation_food_csv_2026-10-29.zip"
)
FNDDS_URL = (
    "https://fdc.nal.usda.gov/fdc-datasets/"
    "FoodData_Central_survey_food_csv_2024-10-31.zip"
)
SR_LEGACY_URL = (
    "https://fdc.nal.usda.gov/fdc-datasets/"
    "FoodData_Central_sr_legacy_food_csv_2018-04.zip"
)
OPENNUTRITION_URL = (
    "https://raw.githubusercontent.com/deadletterq/mcp-opennutrition/"
    "main/data/opennutrition-dataset-2025.1.zip"
)
MENUSTAT_URL = "https://data.cityofnewyork.us/resource/qgc5-ecnb.json"

FOUNDATION_ZIP = CACHE_DIR / "foundation_2026.zip"
FNDDS_ZIP = CACHE_DIR / "fndds_2024.zip"
SR_LEGACY_ZIP = CACHE_DIR / "sr_legacy_2018.zip"
OPENNUTRITION_ZIP = CACHE_DIR / "opennutrition_2025_1.zip"
MENUSTAT_JSON = CACHE_DIR / "menustat_2018.json"

# Canonical FDC nutrient.id -> output column key
CANONICAL_NUTRIENT_IDS = {
    "1008": "kcal",
    "2047": "kcal_atwater_gen",
    "2048": "kcal_atwater_spec",
    "1003": "protein",
    "1005": "carbs",
    "1004": "fat",
    "1079": "fiber",
    "2000": "sugar",
    "1258": "satfat",
    "1093": "sodium",
    "1253": "cholesterol",
    "1092": "potassium",
}

BRAND_NORMALIZATION = {
    "Chick-Fil-A": "Chick-fil-A",
    "Dominos": "Domino's",
    "7 Eleven": "7-Eleven",
    "Checker's Drive-In/Rallys": "Checkers & Rally's",
    "Ci Ci's Pizza": "Cicis",
    "PF Chang's": "P.F. Chang's",
    "Baskin Robbins": "Baskin-Robbins",
    "Dunkin' Donuts": "Dunkin'",
    "Chili's Grill & Bar": "Chili's",
    "Chipotle Mexican Grill": "Chipotle",
    "Domino's Pizza": "Domino's",
    "Jamba Juice": "Jamba",
    "Popeyes Louisiana Kitchen": "Popeyes",
    "Sonic Drive-In": "Sonic",
    "TGI Friday's": "TGI Fridays",
}

# Small explicit list of plain everyday staples to boost slightly
PLAIN_STAPLES = {
    "banana, raw",
    "egg, whole, boiled or poached",
    "egg, whole, cooked, hard-boiled",
    "egg, whole, raw, fresh",
    "egg, whole, cooked, scrambled",
    "chicken breast, baked, broiled, or roasted, skin not eaten",
    "chicken breast, nfs",
    "chicken, broilers or fryers, breast, meat only, cooked, roasted",
    "rice, white, cooked, no added fat",
    "rice, white, long-grain, regular, cooked",
    "oatmeal, nfs",
    "oatmeal, cooked, regular",
    "oatmeal, regular or quick, made with water",
    "coffee, brewed",
    "coffee, brewed, prepared with tap water",
    "milk, whole",
    "milk, whole, 3.25% milkfat, with added vitamin d",
    "peanut butter",
    "peanut butter, smooth style, with salt",
    "avocado, raw",
    "avocados, raw, all commercial varieties",
    "yogurt, greek, plain, nfs",
    "yogurt, greek, plain, whole milk",
    "yogurt, greek, plain, lowfat",
    "yogurt, greek, plain, nonfat",
    "yogurt, greek, whole milk, plain",
    "yogurt, greek, nonfat milk, plain",
    "yogurt, greek, low fat milk, plain",
    "ground beef, nfs",
    "beef, ground, 80% lean meat / 20% fat, patty, cooked, broiled",
    "beef, ground, 85% lean meat / 15% fat, patty, cooked, broiled",
    "beef, ground, 90% lean meat / 10% fat, patty, cooked, broiled",
    "apple, raw",
    "bread, white",
    "oil, olive",
    "olive oil",
    "butter, salted",
    "butter, stick, salted",
    "water, tap",
}

ALCOHOL_NAME_RE = re.compile(
    r"\b("
    r"beer|wine|cocktail|margarita|martini|mojito|vodka|whiskey|whisky|"
    r"bourbon|tequila|rum|gin|scotch|brandy|cognac|ale|lager|ipa|stout|"
    r"pilsner|cider|sangria|prosecco|champagne|mimosa|bellini|daiquiri|"
    r"spritz|negroni|manhattan|old fashioned|seltzer|hard\s+cider|"
    r"mai\s+tai|pina\s+colada|piña\s+colada|long\s+island|bloody\s+mary|"
    r"cabernet|merlot|chardonnay|pinot|sauvignon|riesling|malbec|zinfandel|"
    r"ros[eé]|moscato|sake|soju|michelada|shandy|paloma|mule|fizz|"
    r"corona|budweiser|bud light|coors|miller|heineken|stella artois|"
    r"guinness|modelo|dos equis|blue moon|sam adams|shock top|yuengling|"
    r"sierra nevada|lagunitas|ballast point|angry orchard|white claw|"
    r"draft|draught|on the rocks|neat|shot\b|shots\b|liquor|liqueur|spirits"
    r")\b",
    re.IGNORECASE,
)

SHAREABLE_RE = re.compile(
    r"\b(gallon|half gallon|tray|platter|party|catering|pack of \d+|"
    r"family|bundle|box of \d+|bucket|pitcher|carafe|tote|dozen|"
    r"\b(1[2-9]|[2-9]\d+)\s*(pc|pcs|piece|pieces|count|ct|wing|wings|nugget|nuggets|tender|tenders|slider|sliders))\b",
    re.IGNORECASE,
)

CONDIMENT_CAT_RE = re.compile(
    r"topping|sauce|dressing|condiment|dip|spread|syrup|marinade|seasoning",
    re.IGNORECASE,
)

MAIN_CAT_RE = re.compile(
    r"burger|sandwich|entree|main|pizza|salad|side|breakfast|taco|burrito|bowl|pasta|soup",
    re.IGNORECASE,
)

NATURAL_PORTION_RE = re.compile(
    r"\b(large|medium|small|whole|cup|cups|tbsp|tablespoon|tablespoons|"
    r"tsp|teaspoon|teaspoons|slice|slices|piece|pieces|patty|patties|"
    r"fillet|filet|breast|thigh|drumstick|wing|egg|banana|apple|orange|"
    r"bagel|roll|bun|biscuit|muffin|tortilla|waffle|pancake|cookie|"
    r"cracker|link|strip|spear|stalk|floret|clove|ear|wedge|bowl|glass|"
    r"bottle|can|serving|bar|scoop|sandwich|item|regular|unit|avocado|"
    r"half|quarter)\b",
    re.IGNORECASE,
)

BAD_DEFAULT_PORTION_RE = re.compile(
    r"\b(cubic inch|cu in|cubic foot|cubic feet|sq inch|square inch|"
    r"guideline|quantity not specified|nlea serving|package|container|"
    r"box|case|bulk|pound|lb|lbs|kg|kilogram|gram|grams|100\s*g|"
    r"fl\s*oz|fluid\s*oz|fluid\s*ounce|ounce|oz|ml|milliliter|liter|quart|pint|gallon)\b",
    re.IGNORECASE,
)


def tidy_ws(text: str | None) -> str:
    if not text:
        return ""
    return re.sub(r"\s+", " ", text).strip()


def normalize_brand(name: str) -> str:
    s = tidy_ws(name)
    return BRAND_NORMALIZATION.get(s, s)


def normalize_match_key(text: str) -> str:
    s = text.lower()
    s = s.replace("&", "and")
    s = re.sub(r"[^a-z0-9\s]", " ", s)
    return re.sub(r"\s+", " ", s).strip()


def parse_float(val: str | None) -> float | None:
    if val is None:
        return None
    s = str(val).strip()
    if not s:
        return None
    try:
        v = float(s)
    except ValueError:
        return None
    if math.isnan(v) or math.isinf(v):
        return None
    return v


def fmt_amount(val: float) -> str:
    rounded = round(val, 2)
    if rounded == int(rounded):
        return str(int(rounded))
    s = f"{rounded:.2f}".rstrip("0").rstrip(".")
    return s


def download_file(url: str, dest: Path) -> None:
    if dest.exists() and dest.stat().st_size > 0:
        print(f"Using cached {dest.name} ({dest.stat().st_size / 1e6:.2f} MB)")
        return
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".part")
    print(f"Downloading {url} -> {dest.name} ...")
    req = urllib.request.Request(url, headers={"User-Agent": "NoshCatalogBuilder/1.0"})
    with urllib.request.urlopen(req, timeout=120) as resp, open(tmp, "wb") as out:
        while True:
            chunk = resp.read(65536)
            if not chunk:
                break
            out.write(chunk)
    tmp.replace(dest)
    print(f"Downloaded {dest.name} ({dest.stat().st_size / 1e6:.2f} MB)")


def download_menustat(dest: Path) -> None:
    if dest.exists() and dest.stat().st_size > 0:
        print(f"Using cached {dest.name} ({dest.stat().st_size / 1e6:.2f} MB)")
        return
    dest.parent.mkdir(parents=True, exist_ok=True)
    rows: list[dict] = []
    limit = 1000
    offset = 0
    while True:
        params = urllib.parse.urlencode(
            {
                "$where": "year='2018'",
                "$order": "menu_item_id",
                "$limit": str(limit),
                "$offset": str(offset),
            }
        )
        url = f"{MENUSTAT_URL}?{params}"
        req = urllib.request.Request(url, headers={"User-Agent": "NoshCatalogBuilder/1.0"})
        with urllib.request.urlopen(req, timeout=60) as resp:
            page = json.loads(resp.read().decode("utf-8"))
        if not page:
            break
        rows.extend(page)
        if len(rows) % 5000 == 0 or len(page) < limit:
            print(f"  MenuStat fetched {len(rows)} rows ...")
        if len(page) < limit:
            break
        offset += limit
    tmp = dest.with_suffix(dest.suffix + ".part")
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(rows, f)
    tmp.replace(dest)
    print(f"Cached {dest.name} ({len(rows)} rows, {dest.stat().st_size / 1e6:.2f} MB)")


def find_zip_member(zf: zipfile.ZipFile, filename: str) -> str | None:
    for name in zf.namelist():
        if name == filename or name.endswith("/" + filename):
            return name
    return None


def detect_nutrient_map(zf: zipfile.ZipFile, label: str) -> dict[str, str]:
    """Detect whether food_nutrient.nutrient_id references nutrient.id or nutrient.nutrient_nbr."""
    n_member = find_zip_member(zf, "nutrient.csv")
    fn_member = find_zip_member(zf, "food_nutrient.csv")
    if not n_member or not fn_member:
        raise RuntimeError(f"{label}: missing nutrient.csv or food_nutrient.csv")

    id_map: dict[str, str] = {}
    nbr_map: dict[str, str] = {}
    all_ids: set[str] = set()
    all_nbrs: set[str] = set()

    with zf.open(n_member) as f:
        reader = csv.DictReader(io.TextIOWrapper(f, "utf-8-sig"))
        for r in reader:
            nid = (r.get("id") or "").strip()
            nbr = (r.get("nutrient_nbr") or "").strip()
            unit = (r.get("unit_name") or "").strip().upper()
            if nid:
                all_ids.add(nid)
            if nbr:
                all_nbrs.add(nbr)
            canon = CANONICAL_NUTRIENT_IDS.get(nid)
            if canon:
                if canon.startswith("kcal") and unit != "KCAL":
                    continue
                id_map[nid] = canon
                if nbr:
                    nbr_map[nbr] = canon

    sample_ids: set[str] = set()
    with zf.open(fn_member) as f:
        reader = csv.DictReader(io.TextIOWrapper(f, "utf-8-sig"))
        for i, r in enumerate(reader):
            if i >= 5000:
                break
            val = (r.get("nutrient_id") or "").strip()
            if val:
                sample_ids.add(val)

    id_hits = len(sample_ids & all_ids)
    nbr_hits = len(sample_ids & all_nbrs)
    if nbr_hits > id_hits:
        print(f"  {label}: food_nutrient.nutrient_id matches nutrient.nutrient_nbr ({nbr_hits} vs {id_hits})")
        return nbr_map
    if id_hits == 0:
        raise RuntimeError(f"{label}: could not detect nutrient_id mapping")
    print(f"  {label}: food_nutrient.nutrient_id matches nutrient.id ({id_hits} vs {nbr_hits})")
    return id_map


def portion_priority(label: str, is_qns_match: bool) -> tuple:
    ll = label.lower().strip()
    is_cubic = "cubic inch" in ll or "cu in" in ll or "cubic foot" in ll
    is_bad = bool(BAD_DEFAULT_PORTION_RE.search(ll))
    is_natural = bool(NATURAL_PORTION_RE.search(ll))
    starts_with_one = ll.startswith("1 ")
    # Prefer: not cubic, qns_match, natural & not bad, starts with "1 ", shorter
    prefer_unit = 0
    for idx, kw in enumerate(
        ("large", "medium", "cup", "slice", "tbsp", "tablespoon", "whole", "piece", "egg", "banana", "breast", "patty", "serving", "small", "tsp", "teaspoon")
    ):
        if kw in ll:
            prefer_unit = idx
            break
    else:
        prefer_unit = 50
    return (
        1 if is_cubic else 0,
        1 if is_bad else 0,
        0 if is_qns_match else 1,
        0 if is_natural else 1,
        0 if starts_with_one else 1,
        prefer_unit,
        len(ll),
        ll,
    )


def build_usda_servings(raw_portions: list[tuple[str, float]], qns_grams: float | None) -> str:
    """Build JSON servings array for a USDA food (base = 100 g)."""
    seen_labels: set[str] = set()
    candidates: list[tuple[tuple, dict]] = []

    for label, grams in raw_portions:
        label = tidy_ws(label)
        if not label or grams is None or grams <= 0:
            continue
        norm = label.lower()
        # Skip labels that duplicate the appended 1 oz / 1 g or meaningless 100 g
        if norm in ("1 oz", "1 g", "1 gram", "1 ounce", "100 g", "100 grams", "100g"):
            continue
        if norm in seen_labels:
            continue
        seen_labels.add(norm)
        is_qns_match = False
        if qns_grams is not None and qns_grams > 0:
            is_qns_match = abs(grams - qns_grams) <= max(0.5, 0.01 * qns_grams)
        prio = portion_priority(label, is_qns_match)
        scale = round(grams / 100.0, 4)
        if scale <= 0:
            continue
        candidates.append(
            (prio, {"label": label, "scale": scale, "grams": round(grams, 2)})
        )

    candidates.sort(key=lambda x: x[0])
    chosen = [item for _, item in candidates[:8]]

    if not chosen:
        chosen = [{"label": "100 g", "scale": 1.0, "grams": 100}]

    chosen.append({"label": "1 oz", "scale": 0.2835, "grams": 28.35})
    chosen.append({"label": "1 g", "scale": 0.01, "grams": 1})
    return json.dumps(chosen, separators=(",", ":"))


def is_baby_food(name: str, category: str) -> bool:
    c = (category or "").lower()
    n = (name or "").lower()
    return (
        "baby food" in c
        or "infant formula" in c
        or "formula, prepared from" in n
        or n.startswith("babyfood")
        or n.startswith("baby food")
        or n.startswith("infant formula")
    )


def compute_usda_rank(name: str, category: str, tier: str = "fndds") -> float:
    if is_baby_food(name, category):
        return 0.05

    nl = name.lower().strip()
    if nl in PLAIN_STAPLES:
        return 0.98 if tier in ("fndds", "foundation") else 0.95

    # Base score: FNDDS > Foundation Foods > SR Legacy
    if tier == "fndds":
        score = 0.60
    elif tier == "foundation":
        score = 0.56
    else:
        score = 0.48

    # Penalize length and number of comma-separated qualifiers
    commas = nl.count(",")
    if commas == 0:
        score += 0.04
    elif commas == 1:
        score += 0.02
    elif commas == 2:
        score += 0.0
    elif commas == 3:
        score -= 0.05
    else:
        score -= min(0.24, 0.05 + (commas - 3) * 0.04)

    # Length penalty
    if len(nl) <= 22:
        score += 0.04
    elif len(nl) <= 35:
        score += 0.01
    elif len(nl) > 55:
        score -= min(0.18, (len(nl) - 55) * 0.004)

    # Bonus for plain generic descriptors
    if re.search(r"\b(raw|nfs|brewed|plain|boiled or poached|hard-boiled|cooked|roasted|whole)\b", nl):
        score += 0.03

    # Mild penalty for heavily qualified or niche items
    if re.search(
        r"\b(commercial|restaurant|fast foods|dehydrated|freeze-dried|"
        r"canned|pickled|cured|imitation|substitute|with added|from concentrate|"
        r"fortified|enriched|unprepared|dry mix|powder|concentrate|leavening|"
        r"spices,|game meat|seal|whale|bear|beaver|muskrat|opossum|raccoon|"
        r"squirrel|turtle|frog|emu|ostrich|bison|caribou|elk|moose|venison|"
        r"alaska native|navajo|shoshone|apache|hopi|kiowa)\b",
        nl,
    ):
        score -= 0.14

    if "restaurant" in (category or "").lower() or "fast foods" in (category or "").lower():
        score -= 0.18

    if "american indian" in (category or "").lower():
        score -= 0.25

    if "baby" in (category or "").lower() or "infant" in (category or "").lower():
        return 0.05

    return round(max(0.05, min(0.99, score)), 4)


def compute_restaurant_rank(brand: str, name: str, category: str) -> float:
    score = 0.50
    cat = (category or "").lower()
    nl = name.lower()

    if MAIN_CAT_RE.search(cat):
        score += 0.08
    elif CONDIMENT_CAT_RE.search(cat):
        score -= 0.18
    elif "beverage" in cat:
        score -= 0.05
    elif "dessert" in cat or "baked good" in cat:
        score -= 0.03

    if SHAREABLE_RE.search(nl):
        score -= 0.22

    # Penalty for long combo/modifier descriptions
    if len(nl) > 55:
        score -= min(0.10, (len(nl) - 55) * 0.002)

    # Slight bump for iconic short menu items
    if len(nl) <= 20:
        score += 0.03

    return round(max(0.10, min(0.85, score)), 4)


def load_fndds(zf_path: Path, drops: Counter) -> list[dict]:
    records: list[dict] = []
    with zipfile.ZipFile(zf_path) as zf:
        nmap = detect_nutrient_map(zf, "FNDDS")

        # Categories
        wweia_desc: dict[str, str] = {}
        with zf.open(find_zip_member(zf, "wweia_food_category.csv")) as f:
            for r in csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")):
                wweia_desc[r["wweia_food_category"].strip()] = tidy_ws(
                    r["wweia_food_category_description"]
                )

        fdc_to_cat: dict[str, str] = {}
        with zf.open(find_zip_member(zf, "survey_fndds_food.csv")) as f:
            for r in csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")):
                cnum = r.get("wweia_category_number", "").strip()
                if cnum in wweia_desc:
                    fdc_to_cat[r["fdc_id"].strip()] = wweia_desc[cnum]

        # Nutrients
        nutrients: dict[str, dict[str, float]] = defaultdict(dict)
        with zf.open(find_zip_member(zf, "food_nutrient.csv")) as f:
            for r in csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")):
                canon = nmap.get(r["nutrient_id"].strip())
                if not canon:
                    continue
                val = parse_float(r.get("amount"))
                if val is None or val < 0:
                    continue
                nutrients[r["fdc_id"].strip()][canon] = val

        # Portions
        portions: dict[str, list[tuple[str, float]]] = defaultdict(list)
        qns_map: dict[str, float] = {}
        with zf.open(find_zip_member(zf, "food_portion.csv")) as f:
            for r in csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")):
                fdc_id = r["fdc_id"].strip()
                grams = parse_float(r.get("gram_weight"))
                if grams is None or grams <= 0:
                    continue
                desc = tidy_ws(r.get("portion_description"))
                if desc.lower() == "quantity not specified":
                    qns_map[fdc_id] = grams
                    continue
                if not desc:
                    mod = tidy_ws(r.get("modifier"))
                    amt = parse_float(r.get("amount"))
                    if amt is not None and mod:
                        desc = f"{fmt_amount(amt)} {mod}"
                    elif mod:
                        desc = mod
                if desc:
                    portions[fdc_id].append((desc, grams))

        # Foods
        with zf.open(find_zip_member(zf, "food.csv")) as f:
            for r in csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")):
                fdc_id = r["fdc_id"].strip()
                name = tidy_ws(r.get("description"))
                if not name:
                    drops["fndds_empty_name"] += 1
                    continue
                nmap_food = nutrients.get(fdc_id, {})
                kcal = nmap_food.get("kcal")
                if kcal is None:
                    kcal = nmap_food.get("kcal_atwater_gen")
                if kcal is None:
                    kcal = nmap_food.get("kcal_atwater_spec")
                if kcal is None:
                    drops["fndds_missing_energy"] += 1
                    continue
                if kcal > 905:
                    drops["fndds_kcal_over_905"] += 1
                    continue
                category = fdc_to_cat.get(fdc_id)
                records.append(
                    {
                        "key": f"usda:{fdc_id}",
                        "source": "usda",
                        "name": name,
                        "brand": None,
                        "category": category,
                        "kcal": round(kcal, 2),
                        "protein": round(nmap_food.get("protein", 0.0), 2),
                        "carbs": round(nmap_food.get("carbs", 0.0), 2),
                        "fat": round(nmap_food.get("fat", 0.0), 2),
                        "fiber": round(nmap_food["fiber"], 2) if "fiber" in nmap_food else None,
                        "sugar": round(nmap_food["sugar"], 2) if "sugar" in nmap_food else None,
                        "satfat": round(nmap_food["satfat"], 2) if "satfat" in nmap_food else None,
                        "sodium": round(nmap_food["sodium"], 2) if "sodium" in nmap_food else None,
                        "cholesterol": round(nmap_food["cholesterol"], 2) if "cholesterol" in nmap_food else None,
                        "potassium": round(nmap_food["potassium"], 2) if "potassium" in nmap_food else None,
                        "servings": build_usda_servings(portions.get(fdc_id, []), qns_map.get(fdc_id)),
                        "rank": compute_usda_rank(name, category or "", tier="fndds"),
                    }
                )
    return records


def load_foundation(zf_path: Path, drops: Counter) -> list[dict]:
    records: list[dict] = []
    with zipfile.ZipFile(zf_path) as zf:
        nmap = detect_nutrient_map(zf, "Foundation")

        # Categories
        cat_desc: dict[str, str] = {}
        with zf.open(find_zip_member(zf, "food_category.csv")) as f:
            for r in csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")):
                cat_desc[r["id"].strip()] = tidy_ws(r["description"])

        # Measure units
        units: dict[str, str] = {}
        with zf.open(find_zip_member(zf, "measure_unit.csv")) as f:
            for r in csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")):
                units[r["id"].strip()] = tidy_ws(r["name"])

        # Foods: filter strictly to data_type == "foundation_food"
        foundation_foods: list[tuple[str, str, str]] = []
        foundation_ids: set[str] = set()
        with zf.open(find_zip_member(zf, "food.csv")) as f:
            for r in csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")):
                if (r.get("data_type") or "").strip() != "foundation_food":
                    continue
                fdc_id = r["fdc_id"].strip()
                name = tidy_ws(r.get("description"))
                if not fdc_id or not name:
                    drops["foundation_empty_name"] += 1
                    continue
                category = cat_desc.get(r.get("food_category_id", "").strip(), "")
                foundation_foods.append((fdc_id, name, category))
                foundation_ids.add(fdc_id)

        # Nutrients
        nutrients: dict[str, dict[str, float]] = defaultdict(dict)
        with zf.open(find_zip_member(zf, "food_nutrient.csv")) as f:
            for r in csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")):
                fdc_id = r["fdc_id"].strip()
                if fdc_id not in foundation_ids:
                    continue
                canon = nmap.get(r["nutrient_id"].strip())
                if not canon:
                    continue
                val = parse_float(r.get("amount"))
                if val is None or val < 0:
                    continue
                nutrients[fdc_id][canon] = val

        # Portions
        portions: dict[str, list[tuple[str, float]]] = defaultdict(list)
        with zf.open(find_zip_member(zf, "food_portion.csv")) as f:
            for r in csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")):
                fdc_id = r["fdc_id"].strip()
                if fdc_id not in foundation_ids:
                    continue
                grams = parse_float(r.get("gram_weight"))
                if grams is None or grams <= 0:
                    continue
                desc = tidy_ws(r.get("portion_description"))
                if desc.lower() == "quantity not specified":
                    continue
                if not desc:
                    amt = parse_float(r.get("amount"))
                    uname = units.get(r.get("measure_unit_id", "").strip(), "")
                    mod = tidy_ws(r.get("modifier"))
                    desc = build_sr_portion_label(amt, uname, mod)
                if desc:
                    portions[fdc_id].append((desc, grams))

        for fdc_id, name, category in foundation_foods:
            nmap_food = nutrients.get(fdc_id, {})
            kcal = nmap_food.get("kcal")
            if kcal is None:
                kcal = nmap_food.get("kcal_atwater_gen")
            if kcal is None:
                kcal = nmap_food.get("kcal_atwater_spec")
            if kcal is None:
                drops["foundation_missing_energy"] += 1
                continue
            if kcal > 905:
                drops["foundation_kcal_over_905"] += 1
                continue

            records.append(
                {
                    "key": f"usda:{fdc_id}",
                    "source": "usda",
                    "name": name,
                    "brand": None,
                    "category": category or None,
                    "kcal": round(kcal, 2),
                    "protein": round(nmap_food.get("protein", 0.0), 2),
                    "carbs": round(nmap_food.get("carbs", 0.0), 2),
                    "fat": round(nmap_food.get("fat", 0.0), 2),
                    "fiber": round(nmap_food["fiber"], 2) if "fiber" in nmap_food else None,
                    "sugar": round(nmap_food["sugar"], 2) if "sugar" in nmap_food else None,
                    "satfat": round(nmap_food["satfat"], 2) if "satfat" in nmap_food else None,
                    "sodium": round(nmap_food["sodium"], 2) if "sodium" in nmap_food else None,
                    "cholesterol": round(nmap_food["cholesterol"], 2) if "cholesterol" in nmap_food else None,
                    "potassium": round(nmap_food["potassium"], 2) if "potassium" in nmap_food else None,
                    "servings": build_usda_servings(portions.get(fdc_id, []), None),
                    "rank": compute_usda_rank(name, category, tier="foundation"),
                }
            )
    return records


def build_sr_portion_label(amount: float | None, unit_name: str, modifier: str) -> str:
    parts: list[str] = []
    if amount is not None and amount > 0:
        parts.append(fmt_amount(amount))
    unit = tidy_ws(unit_name)
    if unit.lower() in ("undetermined", "none", ""):
        unit = ""
    mod = tidy_ws(modifier)
    if unit and mod:
        if mod.lower().startswith(unit.lower()):
            parts.append(mod)
        else:
            parts.append(f"{unit}, {mod}")
    elif unit:
        parts.append(unit)
    elif mod:
        parts.append(mod)
    return tidy_ws(" ".join(parts))


def load_sr_legacy(
    zf_path: Path,
    chain_prefixes: list[str],
    drops: Counter,
) -> list[dict]:
    records: list[dict] = []
    with zipfile.ZipFile(zf_path) as zf:
        nmap = detect_nutrient_map(zf, "SR Legacy")

        # Categories
        cat_desc: dict[str, str] = {}
        with zf.open(find_zip_member(zf, "food_category.csv")) as f:
            for r in csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")):
                cat_desc[r["id"].strip()] = tidy_ws(r["description"])

        # Measure units
        units: dict[str, str] = {}
        with zf.open(find_zip_member(zf, "measure_unit.csv")) as f:
            for r in csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")):
                units[r["id"].strip()] = tidy_ws(r["name"])

        # Nutrients
        nutrients: dict[str, dict[str, float]] = defaultdict(dict)
        with zf.open(find_zip_member(zf, "food_nutrient.csv")) as f:
            for r in csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")):
                canon = nmap.get(r["nutrient_id"].strip())
                if not canon:
                    continue
                val = parse_float(r.get("amount"))
                if val is None or val < 0:
                    continue
                nutrients[r["fdc_id"].strip()][canon] = val

        # Portions
        portions: dict[str, list[tuple[str, float]]] = defaultdict(list)
        with zf.open(find_zip_member(zf, "food_portion.csv")) as f:
            for r in csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")):
                fdc_id = r["fdc_id"].strip()
                grams = parse_float(r.get("gram_weight"))
                if grams is None or grams <= 0:
                    continue
                desc = tidy_ws(r.get("portion_description"))
                if desc.lower() == "quantity not specified":
                    continue
                if not desc:
                    amt = parse_float(r.get("amount"))
                    uname = units.get(r.get("measure_unit_id", "").strip(), "")
                    mod = tidy_ws(r.get("modifier"))
                    desc = build_sr_portion_label(amt, uname, mod)
                if desc:
                    portions[fdc_id].append((desc, grams))

        # Foods
        with zf.open(find_zip_member(zf, "food.csv")) as f:
            for r in csv.DictReader(io.TextIOWrapper(f, "utf-8-sig")):
                fdc_id = r["fdc_id"].strip()
                name = tidy_ws(r.get("description"))
                if not name:
                    drops["sr_empty_name"] += 1
                    continue
                category = cat_desc.get(r.get("food_category_id", "").strip(), "")

                # Drop Fast Foods / Restaurant Foods starting with a chain in MenuStat
                if category in ("Fast Foods", "Restaurant Foods"):
                    nkey = normalize_match_key(name)
                    if any(nkey == p or nkey.startswith(p + " ") for p in chain_prefixes):
                        drops["sr_duplicate_chain_item"] += 1
                        continue

                nmap_food = nutrients.get(fdc_id, {})
                kcal = nmap_food.get("kcal")
                if kcal is None:
                    kcal = nmap_food.get("kcal_atwater_gen")
                if kcal is None:
                    kcal = nmap_food.get("kcal_atwater_spec")
                if kcal is None:
                    drops["sr_missing_energy"] += 1
                    continue
                if kcal > 905:
                    drops["sr_kcal_over_905"] += 1
                    continue

                records.append(
                    {
                        "key": f"usda:{fdc_id}",
                        "source": "usda",
                        "name": name,
                        "brand": None,
                        "category": category or None,
                        "kcal": round(kcal, 2),
                        "protein": round(nmap_food.get("protein", 0.0), 2),
                        "carbs": round(nmap_food.get("carbs", 0.0), 2),
                        "fat": round(nmap_food.get("fat", 0.0), 2),
                        "fiber": round(nmap_food["fiber"], 2) if "fiber" in nmap_food else None,
                        "sugar": round(nmap_food["sugar"], 2) if "sugar" in nmap_food else None,
                        "satfat": round(nmap_food["satfat"], 2) if "satfat" in nmap_food else None,
                        "sodium": round(nmap_food["sodium"], 2) if "sodium" in nmap_food else None,
                        "cholesterol": round(nmap_food["cholesterol"], 2) if "cholesterol" in nmap_food else None,
                        "potassium": round(nmap_food["potassium"], 2) if "potassium" in nmap_food else None,
                        "servings": build_usda_servings(portions.get(fdc_id, []), None),
                        "rank": compute_usda_rank(name, category, tier="sr"),
                    }
                )
    return records


def format_restaurant_serving(raw_row: dict) -> str:
    hh = tidy_ws(raw_row.get("serving_size_household"))
    if hh:
        if re.match(r"^\d", hh):
            label = hh[0] + hh[1:].lower()
        else:
            label = "1 " + hh.lower()
    else:
        label = "1 item"
    serving: dict = {"label": label, "scale": 1.0}
    unit = tidy_ws(raw_row.get("serving_size_unit")).lower()
    ssize = parse_float(raw_row.get("serving_size"))
    if unit in ("g", "gram", "grams") and ssize is not None and ssize > 0:
        serving["grams"] = round(ssize, 2)
    return json.dumps([serving], separators=(",", ":"))


def is_alcohol_item(name: str, category: str) -> bool:
    c = (category or "").lower()
    if "alcohol" in c:
        return True
    if "beverage" in c and ALCOHOL_NAME_RE.search(name):
        return True
    return False


def collect_chain_prefixes(raw_brands: list[str]) -> list[str]:
    prefix_set: set[str] = set()
    for raw_b in raw_brands:
        raw_b = tidy_ws(raw_b)
        if not raw_b:
            continue
        norm_b = normalize_brand(raw_b)
        for cand in (raw_b, norm_b):
            mk = normalize_match_key(cand)
            if len(mk) >= 3:
                prefix_set.add(mk)
            # Handle slashed brands like "Checkers & Rally's"
            for part in re.split(r"[/&]", cand):
                pmk = normalize_match_key(part)
                if len(pmk) >= 4:
                    prefix_set.add(pmk)
    # Add common SR Legacy abbreviations for chains
    if "kentucky fried chicken" in prefix_set or "kfc" in prefix_set:
        prefix_set.add("kfc")
        prefix_set.add("kentucky fried chicken")
    if "mcdonald s" in prefix_set or "mcdonalds" in prefix_set:
        prefix_set.add("mcdonald s")
        prefix_set.add("mcdonalds")
    if "wendy s" in prefix_set or "wendys" in prefix_set:
        prefix_set.add("wendy s")
        prefix_set.add("wendys")
    if "domino s" in prefix_set or "dominos" in prefix_set:
        prefix_set.add("domino s")
        prefix_set.add("dominos")
    if "arby s" in prefix_set or "arbys" in prefix_set:
        prefix_set.add("arby s")
        prefix_set.add("arbys")
    if "applebee s" in prefix_set:
        prefix_set.add("applebee s")
    if "chili s" in prefix_set:
        prefix_set.add("chili s")
    if "denny s" in prefix_set:
        prefix_set.add("denny s")
    if "papa john s" in prefix_set:
        prefix_set.add("papa john s")
    if "carl s jr" in prefix_set:
        prefix_set.add("carl s jr")
    if "hardee s" in prefix_set:
        prefix_set.add("hardee s")
    return sorted(prefix_set, key=len, reverse=True)


def restaurant_dedup_key(brand: str, name: str) -> tuple[str, str]:
    brand_mk = normalize_match_key(brand)
    name_mk = normalize_match_key(name)
    for prefix in (brand_mk, brand_mk.replace(" s", "s")):
        if prefix and name_mk.startswith(prefix + " "):
            name_mk = name_mk[len(prefix) + 1 :]
            break
    return (brand, name_mk)


def load_opennutrition_restaurants(zf_path: Path, drops: Counter) -> tuple[list[dict], list[str]]:
    records: list[dict] = []
    raw_brands: list[str] = []
    with zipfile.ZipFile(zf_path) as zf:
        tsv_member = find_zip_member(zf, "opennutrition_foods.tsv")
        if not tsv_member:
            raise RuntimeError("OpenNutrition: missing opennutrition_foods.tsv")
        with zf.open(tsv_member) as f:
            reader = csv.DictReader(io.TextIOWrapper(f, "utf-8-sig"), delimiter="\t")
            for row in reader:
                if (row.get("type") or "").strip() != "restaurant":
                    continue
                row_id = tidy_ws(row.get("id"))
                full_name = tidy_ws(row.get("name"))
                if not row_id or not full_name or " by " not in full_name:
                    drops["on_missing_identity"] += 1
                    continue
                item_name, raw_brand = full_name.rsplit(" by ", 1)
                item_name = tidy_ws(item_name)
                raw_brand = tidy_ws(raw_brand)
                brand = normalize_brand(raw_brand)
                if not item_name or not brand:
                    drops["on_missing_identity"] += 1
                    continue
                raw_brands.append(raw_brand)

                try:
                    serving = json.loads(row.get("serving") or "{}")
                except json.JSONDecodeError:
                    drops["on_invalid_serving"] += 1
                    continue
                metric = serving.get("metric") or {}
                qty = parse_float(metric.get("quantity"))
                unit = (metric.get("unit") or "").strip().lower()
                if qty is None or qty <= 0:
                    drops["on_missing_serving"] += 1
                    continue
                factor = qty / 100.0

                try:
                    n100 = json.loads(row.get("nutrition_100g") or "{}")
                except json.JSONDecodeError:
                    drops["on_invalid_nutrition"] += 1
                    continue

                kcal_100 = parse_float(n100.get("calories"))
                if kcal_100 is None or kcal_100 < 0:
                    drops["on_missing_calories"] += 1
                    continue
                kcal = kcal_100 * factor
                if kcal > 20000:
                    drops["on_calories_over_20000"] += 1
                    continue

                def scaled_req(field: str) -> float:
                    v = parse_float(n100.get(field))
                    if v is None or v < 0:
                        return 0.0
                    return round(v * factor, 2)

                def scaled_opt(field: str) -> float | None:
                    v = parse_float(n100.get(field))
                    if v is None or v < 0:
                        return None
                    return round(v * factor, 2)

                common = serving.get("common") or {}
                c_qty = parse_float(common.get("quantity"))
                c_unit = tidy_ws(common.get("unit"))
                if c_qty is not None and c_qty > 0 and c_unit:
                    label = f"{fmt_amount(c_qty)} {c_unit.lower()}"
                elif c_unit:
                    label = f"1 {c_unit.lower()}"
                else:
                    label = "1 item"
                serving_obj: dict = {"label": label, "scale": 1.0}
                if unit == "g":
                    serving_obj["grams"] = round(qty, 2)

                rank = round(min(0.89, compute_restaurant_rank(brand, item_name, c_unit) + 0.04), 4)
                records.append(
                    {
                        "key": f"on:{row_id}",
                        "source": "restaurant",
                        "name": item_name,
                        "brand": brand,
                        "category": None,
                        "kcal": round(kcal, 2),
                        "protein": scaled_req("protein"),
                        "carbs": scaled_req("carbohydrates"),
                        "fat": scaled_req("total_fat"),
                        "fiber": scaled_opt("dietary_fiber"),
                        "sugar": scaled_opt("total_sugars"),
                        "satfat": scaled_opt("saturated_fats"),
                        "sodium": scaled_opt("sodium"),
                        "cholesterol": scaled_opt("cholesterol"),
                        "potassium": scaled_opt("potassium"),
                        "servings": json.dumps([serving_obj], separators=(",", ":")),
                        "rank": rank,
                    }
                )
    return records, raw_brands


def load_menustat(json_path: Path, drops: Counter) -> tuple[list[dict], list[str]]:
    with open(json_path, "r", encoding="utf-8") as f:
        raw_rows = json.load(f)

    raw_brands = [tidy_ws(r.get("restaurant")) for r in raw_rows if r.get("restaurant")]

    dedup: dict[tuple[str, str], tuple[int, dict]] = {}
    optional_fields = (
        "dietary_fiber",
        "sugar",
        "saturated_fat",
        "sodium",
        "cholesterol",
        "potassium",
    )

    for r in raw_rows:
        item_id = tidy_ws(r.get("menu_item_id"))
        raw_brand = tidy_ws(r.get("restaurant"))
        brand = normalize_brand(raw_brand)
        name = tidy_ws(r.get("item_name"))
        category = tidy_ws(r.get("food_category")) or None

        if not item_id or not brand or not name:
            drops["menu_missing_identity"] += 1
            continue

        kcal = parse_float(r.get("calories"))
        if kcal is None or kcal < 0:
            drops["menu_missing_calories"] += 1
            continue
        if kcal > 20000:
            drops["menu_calories_over_20000"] += 1
            continue

        p_raw = parse_float(r.get("protein"))
        c_raw = parse_float(r.get("carbohydrates"))
        f_raw = parse_float(r.get("total_fat"))
        has_missing_macro = p_raw is None or c_raw is None or f_raw is None

        p = p_raw if p_raw is not None and p_raw >= 0 else 0.0
        c = c_raw if c_raw is not None and c_raw >= 0 else 0.0
        f_val = f_raw if f_raw is not None and f_raw >= 0 else 0.0

        if has_missing_macro and not is_alcohol_item(name, category or ""):
            est = 4.0 * p + 4.0 * c + 9.0 * f_val
            if abs(kcal - est) > max(30.0, 0.25 * kcal):
                drops["menu_macro_calorie_mismatch"] += 1
                continue

        opt_vals = {}
        completeness = 0
        for src_key, dst_key in (
            ("dietary_fiber", "fiber"),
            ("sugar", "sugar"),
            ("saturated_fat", "satfat"),
            ("sodium", "sodium"),
            ("cholesterol", "cholesterol"),
            ("potassium", "potassium"),
        ):
            v = parse_float(r.get(src_key))
            if v is not None and v >= 0:
                opt_vals[dst_key] = round(v, 2)
                completeness += 1
            else:
                opt_vals[dst_key] = None
        if not has_missing_macro:
            completeness += 3
        if r.get("serving_size_household"):
            completeness += 1
        if r.get("serving_size_unit"):
            completeness += 1

        rec = {
            "key": f"menu:{item_id}",
            "source": "restaurant",
            "name": name,
            "brand": brand,
            "category": category,
            "kcal": round(kcal, 2),
            "protein": round(p, 2),
            "carbs": round(c, 2),
            "fat": round(f_val, 2),
            "fiber": opt_vals["fiber"],
            "sugar": opt_vals["sugar"],
            "satfat": opt_vals["satfat"],
            "sodium": opt_vals["sodium"],
            "cholesterol": opt_vals["cholesterol"],
            "potassium": opt_vals["potassium"],
            "servings": format_restaurant_serving(r),
            "rank": compute_restaurant_rank(brand, name, category or ""),
        }

        dkey = (brand, name)
        prev = dedup.get(dkey)
        if prev is None:
            dedup[dkey] = (completeness, rec)
        else:
            drops["menu_duplicate_item"] += 1
            if completeness > prev[0]:
                dedup[dkey] = (completeness, rec)

    records = [rec for _, rec in dedup.values()]
    return records, raw_brands


def write_db(out_path: Path, rows: list[dict]) -> None:
    out_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = out_path.with_suffix(".sqlite.tmp")
    if tmp_path.exists():
        tmp_path.unlink()

    conn = sqlite3.connect(str(tmp_path))
    try:
        conn.execute("PRAGMA journal_mode=DELETE")
        conn.execute("PRAGMA synchronous=OFF")
        conn.executescript(
            """
            CREATE TABLE food(
              id INTEGER PRIMARY KEY,
              key TEXT NOT NULL UNIQUE,
              source TEXT NOT NULL,
              name TEXT NOT NULL,
              brand TEXT,
              category TEXT,
              kcal REAL NOT NULL, protein REAL NOT NULL, carbs REAL NOT NULL, fat REAL NOT NULL,
              fiber REAL, sugar REAL, satfat REAL, sodium REAL, cholesterol REAL, potassium REAL,
              servings TEXT NOT NULL,
              rank REAL NOT NULL
            );
            CREATE VIRTUAL TABLE food_fts USING fts5(
              name, brand,
              content='food', content_rowid='id',
              tokenize='porter unicode61 remove_diacritics 2',
              prefix='2 3 4'
            );
            CREATE TABLE restaurant(name TEXT PRIMARY KEY, item_count INTEGER NOT NULL);
            CREATE INDEX food_brand ON food(brand);
            """
        )

        conn.executemany(
            """
            INSERT INTO food(
              key, source, name, brand, category,
              kcal, protein, carbs, fat,
              fiber, sugar, satfat, sodium, cholesterol, potassium,
              servings, rank
            ) VALUES (
              :key, :source, :name, :brand, :category,
              :kcal, :protein, :carbs, :fat,
              :fiber, :sugar, :satfat, :sodium, :cholesterol, :potassium,
              :servings, :rank
            )
            """,
            rows,
        )

        conn.execute(
            "INSERT INTO food_fts(rowid, name, brand) SELECT id, name, brand FROM food"
        )
        conn.execute(
            """
            INSERT INTO restaurant(name, item_count)
            SELECT brand, COUNT(*) FROM food
            WHERE source='restaurant' AND brand IS NOT NULL
            GROUP BY brand
            ORDER BY brand
            """
        )

        conn.execute("PRAGMA user_version=1")
        conn.execute("INSERT INTO food_fts(food_fts) VALUES('optimize')")
        conn.execute("ANALYZE")
        conn.commit()
        conn.execute("VACUUM")
        conn.execute("PRAGMA journal_mode=DELETE")
    finally:
        conn.close()

    tmp_path.replace(out_path)


def main() -> int:
    download_file(FOUNDATION_URL, FOUNDATION_ZIP)
    download_file(FNDDS_URL, FNDDS_ZIP)
    download_file(SR_LEGACY_URL, SR_LEGACY_ZIP)
    download_file(OPENNUTRITION_URL, OPENNUTRITION_ZIP)
    download_menustat(MENUSTAT_JSON)

    drops: Counter = Counter()
    print("Loading OpenNutrition restaurants ...")
    on_rows, on_raw_brands = load_opennutrition_restaurants(OPENNUTRITION_ZIP, drops)
    print(f"  OpenNutrition kept: {len(on_rows)} rows")

    print("Loading MenuStat ...")
    menu_rows, menu_raw_brands = load_menustat(MENUSTAT_JSON, drops)
    print(f"  MenuStat loaded: {len(menu_rows)} rows")

    # Merge restaurant items: OpenNutrition (2025) supersedes MenuStat (2018) on matching (brand, normalized item)
    merged_rest: dict[tuple[str, str], dict] = {}
    for rec in on_rows:
        dkey = restaurant_dedup_key(rec["brand"], rec["name"])
        if dkey in merged_rest:
            drops["on_duplicate_item"] += 1
            continue
        merged_rest[dkey] = rec
    menu_kept = 0
    for rec in menu_rows:
        dkey = restaurant_dedup_key(rec["brand"], rec["name"])
        if dkey in merged_rest:
            drops["menu_superseded_by_on"] += 1
            continue
        merged_rest[dkey] = rec
        menu_kept += 1
    restaurant_rows = list(merged_rest.values())
    on_kept = len(restaurant_rows) - menu_kept
    chain_prefixes = collect_chain_prefixes(on_raw_brands + menu_raw_brands)
    print(f"  Restaurants merged: {len(restaurant_rows)} rows (opennutrition={on_kept}, menustat={menu_kept}, {len(chain_prefixes)} dedup prefixes)")

    print("Loading Foundation Foods ...")
    foundation_rows = load_foundation(FOUNDATION_ZIP, drops)
    print(f"  Foundation Foods kept: {len(foundation_rows)} rows")

    print("Loading FNDDS ...")
    fndds_rows = load_fndds(FNDDS_ZIP, drops)
    print(f"  FNDDS kept: {len(fndds_rows)} rows")

    print("Loading SR Legacy ...")
    sr_rows = load_sr_legacy(SR_LEGACY_ZIP, chain_prefixes, drops)
    print(f"  SR Legacy kept: {len(sr_rows)} rows")

    # Deduplicate USDA records by key: prefer Foundation > FNDDS > SR Legacy
    usda_by_key: dict[str, dict] = {}
    for rec in foundation_rows + fndds_rows + sr_rows:
        if rec["key"] in usda_by_key:
            drops["usda_duplicate_key"] += 1
            continue
        usda_by_key[rec["key"]] = rec
    usda_rows = list(usda_by_key.values())

    all_rows = usda_rows + restaurant_rows
    print(f"Writing {len(all_rows)} rows to {OUT_DB} ...")
    write_db(OUT_DB, all_rows)

    size_mb = OUT_DB.stat().st_size / (1024 * 1024)
    print(f"Done: {OUT_DB} ({size_mb:.2f} MB)")
    print(
        f"Rows: total={len(all_rows)}, usda={len(usda_rows)} "
        f"(foundation={len(foundation_rows)}, fndds={len(fndds_rows)}, sr={len(sr_rows)}), "
        f"restaurant={len(restaurant_rows)} (opennutrition={on_kept}, menustat={menu_kept})"
    )
    print("Dropped rows by reason:")
    for reason, count in sorted(drops.items()):
        print(f"  {reason}: {count}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
