On “ship it”, run `scripts/deploy.sh ios` only after checks pass.

For catalog work, run `python3 tools/check_catalog.py` once per database revision and capture the output if you need multiple excerpts. Rebuild with `python3 tools/build_catalog.py` only when the inputs or builder change, or when testing the rebuild itself. Linked worktrees can read missing versioned downloads from the primary checkout. Set `NOSH_LOCAL_CACHE_ONLY=1` to test local cache misses.
