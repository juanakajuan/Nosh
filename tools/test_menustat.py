import gzip
import io
import json
import tempfile
import unittest
import urllib.parse
from pathlib import Path
from unittest.mock import patch

import build_catalog as catalog


class MenuStatCacheTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.cache = Path(folder.name) / "menu.json"

    def test_download_paginates_compressed_and_plain_responses(self):
        rows = [{"id": i} for i in range(10_001)]
        first = io.BytesIO(gzip.compress(json.dumps(rows[:-1]).encode()))
        first.headers = {"Content-Encoding": "gzip"}
        last = io.BytesIO(json.dumps(rows[-1:]).encode())
        last.headers = {}
        with patch.object(catalog.urllib.request, "urlopen", side_effect=[first, last]) as fetch:
            catalog.download_menustat(self.cache)

        self.assertEqual(json.loads(self.cache.read_bytes()), rows)
        self.assertEqual(fetch.call_count, 2)
        for call, offset in zip(fetch.call_args_list, ("0", "10000")):
            request = call.args[0]
            self.assertEqual(request.get_header("Accept-encoding"), "gzip")
            params = urllib.parse.parse_qs(urllib.parse.urlsplit(request.full_url).query)
            self.assertEqual(params["$limit"], ["10000"])
            self.assertEqual(params["$offset"], [offset])
            self.assertEqual(params["$order"], ["menu_item_id"])

    def test_bad_gzip_does_not_publish_cache(self):
        response = io.BytesIO(b"invalid")
        response.headers = {"Content-Encoding": "gzip"}
        with patch.object(catalog.urllib.request, "urlopen", return_value=response):
            with self.assertRaises(gzip.BadGzipFile):
                catalog.download_menustat(self.cache)
        self.assertFalse(self.cache.exists())

    def test_pages_round_trip_as_one_array(self):
        rows = [{"restaurant": 'A, "B" [café]'}, {"name": "two"}]
        with patch.object(catalog, "menustat_pages", return_value=[[rows[0]], [rows[1]]]):
            catalog.download_menustat(self.cache)
        self.assertEqual(json.loads(self.cache.read_text()), rows)
        self.assertEqual(list(catalog.menustat_rows(self.cache)), rows)

    def test_existing_cache_with_whitespace(self):
        for rows in ([], [{"a": 1}, {"b": [2, 3]}]):
            self.cache.write_text(" " + json.dumps(rows, indent=2) + "\n")
            self.assertEqual(list(catalog.menustat_rows(self.cache)), rows)

    def test_invalid_cache_fails(self):
        for text in ("", "{}", "[{} {}]", "[{},]", "[{}", "[] extra"):
            with self.subTest(text=text), self.assertRaises(ValueError):
                self.cache.write_text(text)
                list(catalog.menustat_rows(self.cache))

    def test_interrupted_download_is_not_published(self):
        def interrupted():
            yield [{"name": "one"}]
            raise TimeoutError

        with patch.object(catalog, "menustat_pages", interrupted), self.assertRaises(TimeoutError):
            catalog.download_menustat(self.cache)
        self.assertFalse(self.cache.exists())


class RestaurantGuideTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name) / "facts.csv"
        self.header = "brand,name,guide_year,serving,kcal,protein,carbs,fat,fiber,sugar,satfat,sodium,cholesterol\n"
        self.row = "Chain,Soup,2026,8 fl oz,120,6,15,4,,0,1,400,5\n"
        self.item = {"brand": "Chain", "name": "Soup", "fiber": 2, "potassium": 120}

    def test_full_panel_replaces_old_portion_without_filling_unknowns(self):
        self.path.write_text(self.header + self.row)
        catalog.refresh_restaurants([self.item], self.path)
        self.assertIsNone(self.item["fiber"])
        self.assertIsNone(self.item["potassium"])
        self.assertEqual(self.item["sugar"], 0)
        self.assertEqual(json.loads(self.item["servings"]), [{"label": "8 fl oz", "scale": 1}])

    def test_optional_potassium_and_2027_count_servings(self):
        header = self.header.rstrip("\n") + ",potassium\n"
        row = "Chain,Soup,2027,1 donut,270,5,39,11,1,18,4.5,320,0,81\n"
        item = self.item.copy()
        self.path.write_text(header + row)
        catalog.refresh_restaurants([item], self.path)
        self.assertEqual(item["guide_year"], 2027)
        self.assertEqual(item["potassium"], 81)
        self.assertEqual(json.loads(item["servings"]), [{"label": "1 donut", "scale": 1}])

    def test_rejects_bad_guides_and_ambiguous_matches(self):
        for rows in (self.row * 2, self.row.replace("Soup", "Soup Kids"),
                     self.row.replace("8 fl oz", "0 g"), self.row.replace(",6,", ",,"),
                     self.row.replace("400", "nan"), self.row.replace("2026", "2018")):
            with self.subTest(rows=rows), self.assertRaises(ValueError):
                self.path.write_text(self.header + rows)
                catalog.refresh_restaurants([self.item.copy()], self.path)
