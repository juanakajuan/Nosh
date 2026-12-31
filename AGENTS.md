On “ship it”, run `scripts/deploy.sh ios` only after checks pass.

For catalog work, run `python3 tools/check_catalog.py` once per database revision and capture the output if you need multiple excerpts. Rebuild with `python3 tools/build_catalog.py` only when the inputs or builder change, or when testing the rebuild itself. Linked worktrees can read missing versioned downloads from the primary checkout. Set `NOSH_LOCAL_CACHE_ONLY=1` to test local cache misses.

## Quick lookups

- For deployment options, run `scripts/deploy.sh --help`. The shipping rule above is local to Nosh. Keep convention searches in this checkout unless the task calls for another project.
- For SF Symbol names on macOS, try `plutil -p /System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/symbol_order.plist | grep -i fork`. Replace `fork` with the search term. If the file is missing, use the SF Symbols app. Verify availability on the target iOS version separately.
- When a command continues in the background, use the original tool session for status and output. Avoid a second shell waiting on the same PID. For rate-limited downloads, respect the retry window and work on independent checks while waiting.
