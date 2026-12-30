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
