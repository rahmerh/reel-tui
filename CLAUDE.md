# reel-tui

Rust 2024 TUI for inspecting and remuxing media with `ffmpeg`/`ffprobe`, and editing subtitle tracks against the
picture. Library `reel_tui` holds everything; binary `reel` (`src/main.rs`) stays thin so tests drive the same code.

## Docs

`docs/` holds how the project behaves, one file per area, and is the first place to look. Don't load them up
front: read the one for an area when you need it, or before changing its behaviour, and update it in the same
commit as the change (`~/projects/knowledge-hub/howto/docs.md`). Each doc's **Decisions** section holds traps:
changes already tried that broke. Don't undo one without reading its reason. On an error or a failing test,
look in `docs/problems.md` first; once a new one is solved, add it there.

- `docs/app.md`: layers and moving between pages, file and track lists, dialogs, notices, directory watching,
  network shares, probe cache, config file and settings, CLI, tool detection, notifications, terminal setup;
  UI rules (back keys, "not implemented yet" wording, no inline key help)
- `docs/keybindings.md`: every key per page and popup, key routing, the `?` popup and `key_context`, how to
  add a key (vim conventions, modifiers on directional pairs)
- `docs/editing.md`: staging track and container edits, conflicts, Ctrl+S save and batch processing, the remux
  command, validation, publish/rollback/cleanup, progress phases, `edit_errors.log`, chapter tracks
- `docs/subtitles.md`: embedded vs sidecar tracks, import, export, conversion, OCR, seconv, new empty tracks,
  languages, which container takes which format
- `docs/subtitle-edit.md`: the subtitle edit page (`c`): cue list, timeline, timing mode, retiming, auto sync
  (`A`), search, staged cue edits and how they are written
- `docs/preview.md`: burned-in still frames, image protocols, the frame cache, warm pass, scrub playback, audio
- `docs/testing.md`: commands and timings, unit and e2e suites, harness and fixtures, coverage, tool floors and
  CI, versioning and releases
- `docs/problems.md`: errors and failing tests met before, by symptom, with cause and fix

Unbuilt work: `BACKLOG.md` (not tracked; public repo).

## Workflow

A change is done when all of these pass, in this order:

1. `make check` (fmt check, clippy on all targets and on `tests/e2e.rs`, warnings as errors; also run by
   `.githooks/pre-commit`, enabled with `git config core.hooksPath .githooks`)
2. `cargo test`
3. `cargo install --path .` — always, so `~/.cargo/bin/reel` is current.
4. Report unit coverage method and totals, or say it could not be measured.

**E2E runs are restricted**: `cargo test --test e2e <scenario> -- --exact` only for a scenario you are writing or
changing; the full `cargo test --test e2e` only as the release gate (`docs/testing.md`).

Everything goes straight to `main`, no feature branches. Commit quick and often and push, one coherent change
each; subjects are Conventional Commits (`.githooks/commit-msg`).

**Releases**: a tag is the deploy (`docs/testing.md` → "Releases", with the release gate).

## Code rules

- Keep blocking `ffmpeg`/`ffprobe` work off the event loop; keep terminal cleanup guaranteed; `anyhow::Result`
  for recoverable failures.
- **No inline control help text** in any dialog, popup or view. Key help lives only in the keybindings popup
  (`?`, rows from `src/keybindings.rs`). Its own footer naming `?` and `K` is the single exception;
  `the_edit_page_should_not_carry_inline_control_hints` guards the rest.
- **Save-path progress**: every blocking subprocess, slow filesystem step, validation, transaction phase,
  rollback and cleanup emits a short typed progress phase right before it runs. Measured progress only when the
  operation reports reliable units, otherwise the indeterminate loader, never an estimate. Changed edit paths
  need tests for progress sequence, cancellation and cleanup.
- **Never resolve the real cache directory in a test.** `DiskCache::cache_dir()` is throwaway under `cfg(test)`
  and the e2e harness redirects `XDG_CACHE_HOME`. Without both, tests overwrite the user's probe cache and fill
  `~/.cache/reel-tui/edit_errors.log` — the log to read first when hunting edit regressions.

## Testing policy

- **Tests never skip** — no `#[ignore]`, early returns or environment-based passes. A missing program, codec or
  language pack fails with an actionable message.
- **Assert the observable result.** For editing features that means reading the file back off disk (and
  re-probing the container for muxed tracks); for picture features, comparing rendered bytes. Every layer
  short of those agrees while these features are broken.
- **Every new or materially changed behaviour needs an e2e scenario** in `tests/e2e.rs` as well as unit tests.
  Pure styling needs focused render/unit tests instead.
- **Every bug fix needs a unit regression test** that fails before and passes after, covering effects on
  neighbouring data too. A regression found in `edit_errors.log` quotes the log line in its doc comment.
- **New or changed production paths need 100% line and branch coverage from unit tests** (e2e does not count);
  project floor 90% lines. No inflation: no assertion-free tests, no exclusions, and no tests for unreachable
  code — delete that code and say so.
- Unit tests live in `#[cfg(test)] mod tests` beside the code. E2E fixtures (`tests/e2e/fixtures.rs`) are
  `lavfi` sources over real codecs and containers; that realism is the point.
- **E2E scenarios that render preview frames take `harness::frame_cache_lock()`**, or parallel scenarios evict
  each other's frames and hang.
