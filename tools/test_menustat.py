import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import build_catalog as catalog


class MenuStatCacheTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.cache = Path(folder.name) / "menu.json"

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
