#!/usr/bin/env python3
"""Build Nosh's offline food catalog SQLite database.

Stdlib-only. Downloads & caches:
  - USDA FoodData Central FNDDS survey foods (2024-10-31)
  - USDA FoodData Central SR Legacy foods (2018-04)
  - NYC MenuStat restaurant nutrition data (year=2018)

Applies reviewed per-serving facts from restaurant_facts.csv (see README).

Outputs:
  Nosh/Resources/catalog.sqlite
"""

from __future__ import annotations

import csv
import gzip
import io
import json
import math
import os
import re
import sqlite3
import subprocess
import urllib.parse
import urllib.request
import zipfile
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CACHE_DIR = ROOT / "tools" / ".cache"
OUT_DB = ROOT / "Nosh" / "Resources" / "catalog.sqlite"

FNDDS_URL = (
    "https://fdc.nal.usda.gov/fdc-datasets/"
    "FoodData_Central_survey_food_csv_2024-10-31.zip"
)
SR_LEGACY_URL = (
    "https://fdc.nal.usda.gov/fdc-datasets/"
    "FoodData_Central_sr_legacy_food_csv_2018-04.zip"
)
MENUSTAT_URL = "https://data.cityofnewyork.us/resource/qgc5-ecnb.json"

FNDDS_ZIP = CACHE_DIR / "fndds_2024.zip"
SR_LEGACY_ZIP = CACHE_DIR / "sr_legacy_2018.zip"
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
    tmp = dest.with_suffix(dest.suffix + ".part")
    count = 0
    with open(tmp, "w", encoding="utf-8") as f:
        f.write("[")
        for page in menustat_pages():
            if count:
                f.write(", ")
            f.write(json.dumps(page)[1:-1])
            count += len(page)
            print(f"  MenuStat fetched {count} rows ...")
        f.write("]")
    tmp.replace(dest)
    print(f"Cached {dest.name} ({count} rows, {dest.stat().st_size / 1e6:.2f} MB)")


def menustat_pages():
    limit = 10_000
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
        req.add_header("Accept-Encoding", "gzip")
        with urllib.request.urlopen(req, timeout=60) as resp:
            data = resp.read()
            if resp.headers.get("Content-Encoding", "").lower() == "gzip":
                data = gzip.decompress(data)
            page = json.loads(data)
            del data
        if not page:
            break
        yield page
        if len(page) < limit:
            break
        offset += limit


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


def load_nutrients(zf: zipfile.ZipFile, nmap: dict[str, str]) -> dict[str, dict[str, float]]:
    nutrients: dict[str, dict[str, float]] = defaultdict(dict)
    with zf.open(find_zip_member(zf, "food_nutrient.csv")) as f:
        # Resolve columns once. Most rows describe nutrients we don't use.
        reader = csv.reader(io.TextIOWrapper(f, "utf-8-sig"))
        header = next(reader)
        nutrient = header.index("nutrient_id")
        amount = header.index("amount")
        food = header.index("fdc_id")
        for row in reader:
            if not row:
                continue
            canon = nmap.get(row[nutrient].strip())
            if not canon or len(row) <= amount:
                continue
            value = parse_float(row[amount])
            if value is not None and value >= 0:
                nutrients[row[food].strip()][canon] = value
    return nutrients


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


def compute_usda_rank(name: str, category: str, is_fndds: bool) -> float:
    if is_baby_food(name, category):
        return 0.05

    nl = name.lower().strip()
    if nl in PLAIN_STAPLES:
        return 0.98 if is_fndds else 0.95

    # Base score: FNDDS slightly higher than SR Legacy
    score = 0.60 if is_fndds else 0.48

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


def compute_restaurant_rank(name: str, category: str) -> float:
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


def build_usda_record(
    fdc_id: str,
    name: str,
    category: str | None,
    nmap_food: dict[str, float],
    food_portions: list[tuple[str, float]],
    qns_grams: float | None,
    is_fndds: bool,
    drop_prefix: str,
    drops: Counter,
) -> dict | None:
    kcal = nmap_food.get("kcal")
    if kcal is None:
        kcal = nmap_food.get("kcal_atwater_gen")
    if kcal is None:
        kcal = nmap_food.get("kcal_atwater_spec")
    if kcal is None:
        drops[f"{drop_prefix}_missing_energy"] += 1
        return None
    if kcal > 905:
        drops[f"{drop_prefix}_kcal_over_905"] += 1
        return None
    return {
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
        "servings": build_usda_servings(food_portions, qns_grams),
        "rank": compute_usda_rank(name, category or "", is_fndds=is_fndds),
    }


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

        nutrients = load_nutrients(zf, nmap)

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
                rec = build_usda_record(
                    fdc_id=fdc_id,
                    name=name,
                    category=fdc_to_cat.get(fdc_id),
                    nmap_food=nutrients.get(fdc_id, {}),
                    food_portions=portions.get(fdc_id, []),
                    qns_grams=qns_map.get(fdc_id),
                    is_fndds=True,
                    drop_prefix="fndds",
                    drops=drops,
                )
                if rec is not None:
                    records.append(rec)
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

        nutrients = load_nutrients(zf, nmap)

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

                rec = build_usda_record(
                    fdc_id=fdc_id,
                    name=name,
                    category=category,
                    nmap_food=nutrients.get(fdc_id, {}),
                    food_portions=portions.get(fdc_id, []),
                    qns_grams=None,
                    is_fndds=False,
                    drop_prefix="sr",
                    drops=drops,
                )
                if rec is not None:
                    records.append(rec)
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


def menustat_rows(path: Path):
    # Keep the existing JSON array cache, but retain only one decoded row at a time.
    text = path.read_text(encoding="utf-8")
    decoder = json.JSONDecoder()
    whitespace = re.compile(r"[ \n\r\t]*")

    def skip_space(pos: int) -> int:
        return whitespace.match(text, pos).end()

    pos = skip_space(0)
    if text[pos:pos + 1] != "[":
        raise ValueError("Expected a MenuStat array")
    pos = skip_space(pos + 1)
    if text[pos:pos + 1] != "]":
        while True:
            row, pos = decoder.raw_decode(text, pos)
            yield row
            pos = skip_space(pos)
            if text[pos:pos + 1] != ",":
                break
            pos = skip_space(pos + 1)
    if text[pos:pos + 1] != "]" or skip_space(pos + 1) != len(text):
        raise ValueError("Invalid end of MenuStat array")


def chain_prefixes_for(brands: set[str]) -> list[str]:
    prefix_set: set[str] = set()
    for raw_b in brands:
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
    # Add common SR Legacy abbreviations for chains in MenuStat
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
    for spaced, compact in (
        ("applebee s", "applebees"),
        ("chili s", "chilis"),
        ("denny s", "dennys"),
        ("papa john s", "papa johns"),
        ("carl s jr", "carls jr"),
        ("hardee s", "hardees"),
    ):
        if spaced in prefix_set or compact in prefix_set:
            prefix_set.add(spaced)
            prefix_set.add(compact)
    return sorted(prefix_set, key=len, reverse=True)


def load_menustat(json_path: Path, drops: Counter) -> tuple[list[dict], list[str]]:
    brands: set[str] = set()
    dedup: dict[tuple[str, str], tuple[int, dict]] = {}

    for r in menustat_rows(json_path):
        item_id = tidy_ws(r.get("menu_item_id"))
        raw_brand = tidy_ws(r.get("restaurant"))
        # SR Legacy dedup includes brands even when the menu item is dropped.
        if raw_brand:
            brands.add(raw_brand)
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
            "rank": compute_restaurant_rank(name, category or ""),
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
    return records, chain_prefixes_for(brands)


def refresh_restaurants(records: list[dict], facts: Path) -> None:
    # Match exact MenuStat identities so sizes, kids' meals and modifiers stay distinct.
    remaining = {(r["brand"], r["name"]): r for r in records}
    with facts.open(encoding="utf-8", newline="") as f:
        for row in csv.DictReader(f):
            identity = row["brand"], row["name"]
            item = remaining.pop(identity, None)
            if item is None:
                raise ValueError(f"Unknown or repeated restaurant item: {identity}")
            year = int(row["guide_year"])
            if year not in (2025, 2026, 2027):
                raise ValueError(f"Unexpected guide year for {identity}")

            label = row["serving"]
            amount, unit = label.split(" ", 1)
            quantity = parse_float(amount)
            valid_units = (
                "g", "oz", "fl oz", "tortilla", "item", "drink",
                "donut", "bagel", "muffin", "sandwich", "wrap",
                "fritter", "stick", "coffee roll", "bagel twist",
            )
            if not quantity or quantity <= 0 or unit not in valid_units:
                raise ValueError(f"Invalid serving for {identity}: {label}")
            serving = {"label": label, "scale": 1.0}
            if unit in ("g", "oz"):
                serving["grams"] = round(quantity * (28.349523125 if unit == "oz" else 1), 2)

            # Replace the entire nutrient panel. Never inherit values for the old portion.
            nutrients = {}
            for field in ("kcal", "protein", "carbs", "fat", "fiber", "sugar", "satfat", "sodium", "cholesterol", "potassium"):
                raw = row.get(field, "")
                value = parse_float(raw)
                if raw == "" and field not in ("kcal", "protein", "carbs", "fat"):
                    nutrients[field] = None
                elif value is None or value < 0:
                    raise ValueError(f"Invalid {field} for {identity}")
                else:
                    nutrients[field] = value
            item.update(nutrients, guide_year=year, servings=json.dumps([serving], separators=(",", ":")))
    print(f"  Restaurant guide updates: {len(records) - len(remaining)}")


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
              rank REAL NOT NULL, guide_year INTEGER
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
              servings, rank, guide_year
            ) VALUES (
              :key, :source, :name, :brand, :category,
              :kcal, :protein, :carbs, :fat,
              :fiber, :sugar, :satfat, :sodium, :cholesterol, :potassium,
              :servings, :rank, :guide_year
            )
            """,
            ({"guide_year": None, **row} for row in rows),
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

        conn.execute("PRAGMA user_version=2")
        conn.execute("INSERT INTO food_fts(food_fts) VALUES('optimize')")
        conn.execute("ANALYZE")
        conn.commit()
        conn.execute("VACUUM")
        conn.execute("PRAGMA journal_mode=DELETE")
    finally:
        conn.close()

    tmp_path.replace(out_path)


def primary_cache() -> Path | None:
    if not (ROOT / ".git").is_file() or os.environ.get("NOSH_LOCAL_CACHE_ONLY") == "1":
        return None
    try:
        entries = subprocess.check_output(
            ["git", "worktree", "list", "--porcelain", "-z"], cwd=ROOT,
            stderr=subprocess.DEVNULL,
        )
    except (OSError, subprocess.CalledProcessError):
        return None
    first = entries.split(b"\0\0", 1)[0].split(b"\0")
    if b"bare" in first or not first[0].startswith(b"worktree "):
        return None
    return Path(os.fsdecode(first[0][len(b"worktree "):])) / "tools" / ".cache"


def cached_input(local: Path, primary: Path | None) -> Path:
    # Only borrow completed downloads. Never give the downloader a shared path.
    if primary is not None and not local.exists():
        candidate = primary / local.name
        if candidate.is_file() and candidate.stat().st_size:
            print(f"Reusing {candidate.name} from the primary worktree")
            return candidate
    return local


def main() -> int:
    primary = primary_cache()
    fndds = cached_input(FNDDS_ZIP, primary)
    legacy = cached_input(SR_LEGACY_ZIP, primary)
    menu = cached_input(MENUSTAT_JSON, primary)
    if fndds == FNDDS_ZIP:
        download_file(FNDDS_URL, FNDDS_ZIP)
    if legacy == SR_LEGACY_ZIP:
        download_file(SR_LEGACY_URL, SR_LEGACY_ZIP)
    if menu == MENUSTAT_JSON:
        download_menustat(MENUSTAT_JSON)

    drops: Counter = Counter()
    print("Loading MenuStat ...")
    menu_rows, chain_prefixes = load_menustat(menu, drops)
    print(f"  MenuStat kept: {len(menu_rows)} rows ({len(chain_prefixes)} dedup prefixes)")

    refresh_restaurants(menu_rows, ROOT / "tools" / "restaurant_facts.csv")

    print("Loading FNDDS ...")
    fndds_rows = load_fndds(fndds, drops)
    print(f"  FNDDS kept: {len(fndds_rows)} rows")

    print("Loading SR Legacy ...")
    sr_rows = load_sr_legacy(legacy, chain_prefixes, drops)
    print(f"  SR Legacy kept: {len(sr_rows)} rows")

    all_rows = fndds_rows + sr_rows + menu_rows
    print(f"Writing {len(all_rows)} rows to {OUT_DB} ...")
    write_db(OUT_DB, all_rows)

    size_mb = OUT_DB.stat().st_size / (1024 * 1024)
    print(f"Done: {OUT_DB} ({size_mb:.2f} MB)")
    print(f"Rows: total={len(all_rows)}, usda={len(fndds_rows)+len(sr_rows)} (fndds={len(fndds_rows)}, sr={len(sr_rows)}), restaurant={len(menu_rows)}")
    print("Dropped rows by reason:")
    for reason, count in sorted(drops.items()):
        print(f"  {reason}: {count}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
