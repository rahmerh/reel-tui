# Testing and releases

How the unit and e2e suites are built and run, coverage, the tool floors CI installs, and how a release ships.
The rules for what a change must test are in `CLAUDE.md` → "Testing policy".
Code: `src/**` (`#[cfg(test)] mod tests`), `tests/e2e.rs`, `tests/e2e/harness.rs`, `tests/e2e/fixtures.rs`,
`.github/workflows/publish.yml`, `.github/actions/media-tools/action.yml`, `Makefile`, `.githooks/`.

## Commands

| What | Command | Time |
|---|---|---|
| Format + lint (also the pre-commit hook) | `make check` | ~15 s cold |
| Unit tests (~1600) | `cargo test` | ~15 s |
| One e2e scenario | `cargo test --test e2e <scenario> -- --exact` | seconds to a minute |
| Full e2e (~150 scenarios) | `cargo test --test e2e` | release gate only |
| Install the binary | `cargo install --path .` | |

`make check` runs `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings` and
`cargo clippy --test e2e -- -D warnings` (`--all-targets` skips the e2e target). Hooks live in `.githooks/`
(`pre-commit` runs `make check`; `commit-msg` enforces Conventional Commits); enable them in a fresh clone
with `git config core.hooksPath .githooks`.

## Unit tests

- Beside the code in `#[cfg(test)] mod tests`. Real `ffmpeg`/`ffprobe` runs where the behaviour is a remux.
- Under `cfg(test)`, `DiskCache::cache_dir()` (`src/cache.rs`) is a throwaway directory, so unit tests never
  touch `~/.cache/reel-tui`.

## E2E suite

- `tests/e2e.rs` is a cargo target with `test = false` (`Cargo.toml` `[[test]]`), so plain `cargo test` skips
  it; it needs `--test e2e`. The lib/bin split (`reel_tui` + thin `src/main.rs`) exists so this target can
  link the app.
- `Harness` (`tests/e2e/harness.rs`) replays `main.rs`'s event loop in-process: the same directory monitor,
  probe, edit and preview workers, synthetic `KeyEvent`s through `handle_key`, rendering through `ui::render`
  into a `TestBackend`. Nothing is mocked. Not covered: crossterm setup, byte-to-key decoding, writing to a tty.
- Helpers: `Harness::start(scratch)`, `press`, `wait_until(label, predicate)` (90 s `DEFAULT_TIMEOUT`),
  `open`, `select_track_row`, and one helper per settings popup (`open_audio_settings`,
  `convert_subtitle_to`, `choose_video_rotation`, ...).
- The harness sets `XDG_CACHE_HOME` to `$TMPDIR/reel-tui-e2e-cache` once per process (cleared first), so the
  suite never reads or writes the real probe cache or `edit_errors.log`.
- Pictures use `Picker::halfblocks()`: the only image protocol `TestBackend` records. Production refuses
  halfblocks (`docs/preview.md`).
- Scenarios that render preview frames take `harness::frame_cache_lock()`, or parallel scenarios evict each
  other's frames and hang.
- Reversed-style cells are read as search hits and timing handles, so UI cursors use `choice_style`.

## Fixtures

`tests/e2e/fixtures.rs` builds media with `lavfi` sources over real codecs and containers (`Fixture::mkv()`,
`mp4()`, `.audio(..)`, `.duration(..)`, `.size(..)`, `.video_rotation(..)`, `SubtitleSpec::new(lang, codec)`
with optional `.cues(srt)`). Realism is the point: the real failures came from subtitle codecs legal in the
source container and illegal in the target (`subrip` into MP4, `mov_text` into Matroska).

## Coverage

Day to day: unit coverage of changed code. At the release gate, with the e2e target included:

```sh
cargo +nightly llvm-cov clean --workspace
cargo +nightly llvm-cov --no-report --branch
cargo +nightly llvm-cov --no-report --branch --test e2e
cargo +nightly llvm-cov report --branch --summary-only
```

Problems with these figures: `docs/problems.md`.

## Tool floors

Measured; don't lower one without re-measuring (`src/requirements.rs`). CI installs them from
`.github/actions/media-tools`, never from distro packages (ubuntu-latest ships FFmpeg 6.1).

- **FFmpeg 8.1**: below it, MP4/MOV track titles read as absent and a remux erases them while validation
  passes. CI uses BtbN's `n8.1-latest` static build.
- **seconv 5.1.0**: `--version` says 5.0.0, so detection probes `--help` for `--no-vobsub-isolate-colors`.
  Needs libicu to render subtitle images.
- **Tesseract 4.0** for OCR, plus language data.
- **`pkg-config` + ALSA headers** to build (`cpal`). No sound device needed: `audio::SilentOutput` is the
  production fallback.

## Releases

- Versioning: simplified semver, `MAJOR.MINOR` (next: `0.11`). Older tags (`0.10.0`) keep their patch digit.
- A tag is the deploy. A bare `MAJOR.MINOR` tag on `main` (no `v`) runs `.github/workflows/publish.yml`:
  checks the tag is on `main`, installs the media tools, writes `<tag>.0` into `Cargo.toml`/`Cargo.lock`
  (the manifest stays `0.1.0` in git), runs fmt, clippy, unit and e2e tests, builds, publishes to crates.io
  (`CARGO_REGISTRY_TOKEN` repo secret). Plain pushes run nothing.
- Before tagging: full `cargo test --test e2e` and the coverage run locally, on the toolchain CI uses
  (latest stable; a newer Clippy brings new lints).
- A release leaves a perfect history: no "fix the lint/test" commits and no failed CI runs. A failure found
  while releasing is folded into the commit that caused it (`fixup!` commits, then
  `git -c sequence.editor=: rebase -i --autosquash`), force-pushed (authorised for this), failed runs deleted
  with `gh run delete <id>`, and the tag goes on only once CI is green.
