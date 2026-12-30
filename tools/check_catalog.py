#!/usr/bin/env python3
"""Verify Nosh's built catalog.sqlite database."""

from __future__ import annotations

import json
import math
import sqlite3
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DB_PATH = ROOT / "Nosh" / "Resources" / "catalog.sqlite"

QUERIES = [
    "banana",
    "egg",
    "chicken breast",
    "white rice",
    "oatmeal",
    "coffee",
    "whole milk",
    "big mac",
    "chick fil a sandwich",
    "chipotle bowl",
    "peanut butter",
    "avocado",
    "greek yogurt",
    "ground beef",
]


def prefix_query(q: str) -> str:
    terms = [t for t in q.split() if t]
    return " AND ".join(f'"{t}"*' for t in terms)


def fail(msg: str) -> None:
    print(f"FAIL: {msg}", file=sys.stderr)
    sys.exit(1)


def main() -> int:
    if not DB_PATH.exists():
        fail(f"Database not found: {DB_PATH}")

    size_mb = DB_PATH.stat().st_size / (1024 * 1024)
    print(f"Database: {DB_PATH} ({size_mb:.2f} MB)")
    if size_mb >= 25.0:
        fail(f"Database exceeds 25 MB limit: {size_mb:.2f} MB")

    uri = f"file:{DB_PATH}?mode=ro"
    conn = sqlite3.connect(uri, uri=True)
    conn.row_factory = sqlite3.Row
    try:
        # Integrity & PRAGMAs
        integrity = conn.execute("PRAGMA integrity_check").fetchone()[0]
        if integrity != "ok":
            fail(f"PRAGMA integrity_check failed: {integrity}")
        uv = conn.execute("PRAGMA user_version").fetchone()[0]
        if uv != 1:
            fail(f"Expected user_version=1, got {uv}")
        jm = conn.execute("PRAGMA journal_mode").fetchone()[0]
        if jm.lower() != "delete":
            fail(f"Expected journal_mode=delete, got {jm}")

        # Row counts
        usda_cnt = conn.execute("SELECT COUNT(*) FROM food WHERE source='usda'").fetchone()[0]
        rest_cnt = conn.execute("SELECT COUNT(*) FROM food WHERE source='restaurant'").fetchone()[0]
        on_cnt = conn.execute("SELECT COUNT(*) FROM food WHERE key LIKE 'on:%'").fetchone()[0]
        brand_cnt = conn.execute("SELECT COUNT(*) FROM restaurant").fetchone()[0]
        print(f"Counts: usda={usda_cnt}, restaurant={rest_cnt} (opennutrition={on_cnt}), brands={brand_cnt}")

        if usda_cnt <= 13000:
            fail(f"Expected usda > 13000 (with Foundation Foods), got {usda_cnt}")
        if rest_cnt <= 25000:
            fail(f"Expected restaurant > 25000, got {rest_cnt}")
        if on_cnt <= 3500:
            fail(f"Expected OpenNutrition rows > 3500, got {on_cnt}")
        if brand_cnt < 100:
            fail(f"Expected brands >= 100, got {brand_cnt}")

        for chain in ("Cava", "Sweetgreen", "Shake Shack"):
            row = conn.execute("SELECT item_count FROM restaurant WHERE name=?", (chain,)).fetchone()
            if not row or row["item_count"] <= 0:
                fail(f"Expected modern chain '{chain}' in restaurant table")

        # Macros & servings validation
        bad_macros = conn.execute(
            """
            SELECT COUNT(*) FROM food
            WHERE kcal IS NULL OR protein IS NULL OR carbs IS NULL OR fat IS NULL
               OR kcal < 0 OR protein < 0 OR carbs < 0 OR fat < 0
            """
        ).fetchone()[0]
        if bad_macros:
            fail(f"Found {bad_macros} rows with null/negative macros")

        high_usda = conn.execute(
            "SELECT COUNT(*) FROM food WHERE source='usda' AND kcal > 905"
        ).fetchone()[0]
        if high_usda:
            fail(f"Found {high_usda} USDA rows with kcal > 905")

        for row in conn.execute("SELECT key, kcal, protein, carbs, fat, servings FROM food"):
            for col in ("kcal", "protein", "carbs", "fat"):
                v = row[col]
                if not isinstance(v, (int, float)) or math.isnan(v) or math.isinf(v):
                    fail(f"{row['key']}: invalid {col}={v}")
            try:
                servings = json.loads(row["servings"])
            except Exception as e:
                fail(f"{row['key']}: invalid servings JSON: {e}")
            if not isinstance(servings, list) or not servings:
                fail(f"{row['key']}: empty servings")
            for s in servings:
                sc = s.get("scale")
                if not isinstance(sc, (int, float)) or math.isnan(sc) or sc <= 0:
                    fail(f"{row['key']}: invalid serving scale {s}")

        # FTS prefix query check
        fts_test = conn.execute(
            "SELECT COUNT(*) FROM food_fts WHERE food_fts MATCH ?",
            (prefix_query("ban"),),
        ).fetchone()[0]
        if fts_test <= 0:
            fail("FTS prefix query 'ban'* returned 0 rows")

        # Spot checks
        # 1. Raw banana: 85-100 kcal/100g, default serving 90-140g
        banana = conn.execute(
            """
            SELECT f.name, f.kcal, f.servings
            FROM food_fts
            JOIN food f ON f.id = food_fts.rowid
            WHERE food_fts MATCH '"banana"*' AND f.source='usda' AND f.name LIKE '%raw%'
            ORDER BY (bm25(food_fts) - 6*f.rank)
            LIMIT 1
            """
        ).fetchone()
        if not banana:
            fail("Spot check: no raw banana found")
        bs0 = json.loads(banana["servings"])[0]
        bgrams = bs0.get("grams", 0)
        print(f"Spot check banana: {banana['name']} | {banana['kcal']} kcal/100g | default={bs0}")
        if not (85 <= banana["kcal"] <= 100):
            fail(f"Spot check banana kcal out of range: {banana['kcal']}")
        if not (90 <= bgrams <= 140):
            fail(f"Spot check banana default serving grams out of range: {bgrams}")

        # 2. Whole boiled egg default: 70-90 kcal
        egg = conn.execute(
            """
            SELECT f.name, f.kcal, f.servings
            FROM food_fts
            JOIN food f ON f.id = food_fts.rowid
            WHERE food_fts MATCH '"egg"* AND "whole"* AND "boiled"*' AND f.source='usda'
            ORDER BY (bm25(food_fts) - 6*f.rank)
            LIMIT 1
            """
        ).fetchone()
        if not egg:
            fail("Spot check: no whole boiled egg found")
        es0 = json.loads(egg["servings"])[0]
        ekcal = egg["kcal"] * es0["scale"]
        print(f"Spot check egg: {egg['name']} | {egg['kcal']} kcal/100g | default={es0} => {ekcal:.1f} kcal")
        if not (70 <= ekcal <= 90):
            fail(f"Spot check egg default kcal out of range: {ekcal:.1f}")

        # 3. Chick-fil-A "Waffle Fries, Medium" (OpenNutrition 2025) = 420 kcal, 24 fat, 45 carbs, 5 protein
        cfa = conn.execute(
            """
            SELECT key, brand, name, kcal, fat, carbs, protein
            FROM food
            WHERE brand='Chick-fil-A' AND name='Waffle Fries, Medium'
            """
        ).fetchone()
        if not cfa:
            fail("Spot check: Chick-fil-A Waffle Fries, Medium not found")
        print(f"Spot check CFA fries: {cfa['brand']} - {cfa['name']} ({cfa['key']}) | kcal={cfa['kcal']} F={cfa['fat']} C={cfa['carbs']} P={cfa['protein']}")
        if not cfa["key"].startswith("on:"):
            fail(f"Spot check CFA fries expected OpenNutrition key, got {cfa['key']}")
        if not (400 <= cfa["kcal"] <= 440 and 22 <= cfa["fat"] <= 26 and 43 <= cfa["carbs"] <= 47 and 4 <= cfa["protein"] <= 6):
            fail(f"Spot check CFA fries out of range: {dict(cfa)}")

        # 4. McDonald's OpenNutrition "Big Mac" (~580 kcal)
        bm = conn.execute(
            "SELECT key, brand, name, kcal FROM food WHERE brand=\"McDonald's\" AND name='Big Mac'"
        ).fetchone()
        if not bm:
            fail("Spot check: McDonald's Big Mac not found")
        print(f"Spot check Big Mac: {bm['brand']} - {bm['name']} ({bm['key']}, {bm['kcal']} kcal)")
        if not bm["key"].startswith("on:") or not (550 <= bm["kcal"] <= 610):
            fail(f"Spot check Big Mac unexpected: {dict(bm)}")

        # 5. Olive oil has a tablespoon serving of 13-14.5 g
        oils = conn.execute(
            """
            SELECT f.name, f.servings
            FROM food_fts
            JOIN food f ON f.id = food_fts.rowid
            WHERE food_fts MATCH '"olive"* AND "oil"*' AND f.source='usda'
            ORDER BY (bm25(food_fts) - 6*f.rank)
            LIMIT 5
            """
        ).fetchall()
        oil_ok = False
        for o in oils:
            for s in json.loads(o["servings"]):
                lbl = s.get("label", "").lower()
                g = s.get("grams", 0)
                if ("tablespoon" in lbl or "tbsp" in lbl) and 13 <= g <= 14.5:
                    print(f"Spot check olive oil: {o['name']} | {s}")
                    oil_ok = True
                    break
            if oil_ok:
                break
        if not oil_ok:
            fail("Spot check: no olive oil with 13-14.5g tablespoon serving found")

        print("\n--- Search Ranking Top 8 ---")
        for q in QUERIES:
            pq = prefix_query(q)
            rows = conn.execute(
                """
                SELECT f.source, f.brand, f.name, f.kcal, f.rank,
                       (bm25(food_fts) - 6*f.rank) AS score,
                       f.servings
                FROM food_fts
                JOIN food f ON f.id = food_fts.rowid
                WHERE food_fts MATCH ?
                ORDER BY score
                LIMIT 8
                """,
                (pq,),
            ).fetchall()
            print(f"\n[{q}] ({pq})")
            for i, r in enumerate(rows, 1):
                s0 = json.loads(r["servings"])[0]
                brand_s = f"[{r['brand']}] " if r["brand"] else ""
                print(
                    f"  {i}. {brand_s}{r['name']} "
                    f"| {r['kcal']:.0f} kcal | {s0['label']} "
                    f"| rank={r['rank']:.2f} score={r['score']:.2f}"
                )

        print("\nALL CHECKS PASSED")
        return 0
    finally:
        conn.close()


if __name__ == "__main__":
    raise SystemExit(main())
