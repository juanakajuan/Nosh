import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import build_catalog as catalog


class CatalogCacheTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.local = self.root / "tools" / ".cache" / "food.zip"
        self.primary = self.root / "main checkout" / "tools" / ".cache"
        self.primary.mkdir(parents=True)
        self.shared = self.primary / self.local.name

    def test_missing_empty_and_local_inputs(self):
        self.assertEqual(catalog.cached_input(self.local, self.primary), self.local)
        self.shared.touch()
        self.assertEqual(catalog.cached_input(self.local, self.primary), self.local)
        self.shared.write_bytes(b"cached")
        self.assertEqual(catalog.cached_input(self.local, self.primary), self.shared)
        self.assertEqual(catalog.cached_input(self.local, None), self.local)
        self.local.parent.mkdir(parents=True)
        self.local.write_bytes(b"override")
        self.assertEqual(catalog.cached_input(self.local, self.primary), self.local)

    def test_worktree_discovery(self):
        (self.root / ".git").touch()
        listing = b"worktree " + os.fsencode(self.primary.parents[1]) + b"\0HEAD abc\0\0"
        with patch.object(catalog, "ROOT", self.root), patch.dict(os.environ, NOSH_LOCAL_CACHE_ONLY="0"), \
                patch.object(catalog.subprocess, "check_output", return_value=listing) as git:
            self.assertEqual(catalog.primary_cache(), self.primary)
            git.return_value = b"worktree /bare\0bare\0\0"
            self.assertIsNone(catalog.primary_cache())
            git.side_effect = FileNotFoundError
            self.assertIsNone(catalog.primary_cache())
            os.environ["NOSH_LOCAL_CACHE_ONLY"] = "1"
            git.reset_mock()
            self.assertIsNone(catalog.primary_cache())
            git.assert_not_called()
