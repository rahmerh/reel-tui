# Problems

Errors and failing tests met before, by symptom, with cause and fix. For a failed save on a real file, read
`~/.cache/reel-tui/edit_errors.log` first (`docs/editing.md`).

## An edit fails on a real file but every test passes

- **Seen as**: an entry in `~/.cache/reel-tui/edit_errors.log` with the full `EditRequest` (destination,
  container, stream order, deletions, defaults, subtitle changes); nothing fails in `cargo test`.
- **Cause**: real failures cluster in codec x container combinations on multi-track files (tracks both kept
  and deleted, `subrip` handed to the MP4 muxer, MP4 forcing a default flag on a lone subtitle, `mov_text`
  in a Matroska intermediate), which simple fixtures don't express.
- **Fix**: ignore `/tmp/` paths in the log (test noise). Reproduce with a `tests/e2e/fixtures.rs` fixture of
  the same codecs and containers, add the unit regression test quoting the log line in its doc comment.

## E2E scenarios hang waiting for a preview frame

- **Seen as**: a scenario times out in `wait_until` after 90 s while waiting for a picture.
- **Cause**: parallel scenarios evict each other's frames from the shared frame cache.
- **Fix**: take `harness::frame_cache_lock()` in every scenario that renders preview frames.

## `raw profile version mismatch` from llvm-cov

- **Seen as**: that error from `cargo llvm-cov`.
- **Cause**: `LLVM_COV`/`LLVM_PROFDATA` set to the `/usr/bin` LLVM tools, older than the toolchain's.
- **Fix**: unset them and use `cargo +nightly llvm-cov` (`docs/testing.md` → "Coverage").

## Coverage figures look halved

- **Seen as**: about twice the expected function count and zero branch counters in `llvm-cov report`.
- **Cause**: `report` merged unexecuted objects (`debug/reel`, `build/*/out/reel`, `deps/reel_tui-*`).
- **Fix**: list the objects with `--verbose`, then run `llvm-cov report` on only the `out/reel_tui-*` and
  `out/e2e-*` binaries.

## Coverage misses the e2e suite

- **Seen as**: e2e-only paths show as unexecuted.
- **Cause**: plain `cargo llvm-cov` silently drops the `test = false` e2e target.
- **Fix**: run the separate `--test e2e` step from `docs/testing.md` → "Coverage".
