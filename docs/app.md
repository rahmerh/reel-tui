# App

The application as a whole: layers and navigation, the file list and track list, dialogs, the notice line,
directory watching, network shares, probe cache, config file, CLI, tool floors, notifications, terminal setup.
Code: `src/main.rs`, `src/app.rs` (`App`, `Layer`, `Dialog`), `src/input.rs` (`handle_key`), `src/ui.rs`
(`render`), `src/files.rs`, `src/mount.rs`, `src/probe.rs`, `src/cache.rs`, `src/config.rs`, `src/cli.rs`,
`src/requirements.rs`, `src/notification.rs`

## Layers
`App::layer` is one of four (`Layer` in `app.rs`); `App::dialog` (an `Option<Dialog>`) sits on top of any of them.

| Layer | What shows | Reached by |
|---|---|---|
| `Files` | file list focused (left 30%), details pane (right 70%), footer row | start; back from `Streams` |
| `Streams` | same split, focus in the details pane: "the track list" | `Enter`/`l` on a file (only once it probed as video with tracks) |
| `StreamDetails` | read-only info popup over the split | `i` on a track row; `i` again or back closes it |
| `SubtitleEdit` | the subtitle edit page, replaces the whole frame | `c` on a subtitle row (docs/subtitle-edit.md) |

- `App::back()` peels one layer: `StreamDetails`→`Streams`→`Files`; on `Files` it returns false and the app quits.
  Quitting never asks, and staged edits live only in memory, so they are gone.
- On `Files`, a back key first clears a non-empty file search; on `SubtitleEdit` it peels playback, then cue
  filter, then timing mode, then asks about unwritten cue edits (`Dialog::ConfirmLeaveCues`) before leaving.
- `h` on the track list moves left between subtitle columns, and goes back to `Files` from the left column.
- Every dialog handles its own keys first (`handle_key` matches `app.dialog` before `handle_layer_key`); while a
  dialog is up, layer keys do nothing. `?` and the keybindings popup: docs/keybindings.md.
- Terminal below 50×10: the whole frame is "Terminal too small / Resize to at least 50×10".
- Moving the cursor (`select_next`/`select_previous`/`select_first`/`select_last`) clears the notice.

## File list
- Lists every regular file in the directory, not only media; names starting `.reel-tui-` (work files) and
  directories are hidden. Sorted case-insensitively. Title: `Files (N)`.
- Subtitle sidecars matching a media file are taken out of the top level and drawn as a tree under it
  (`├──`/`└──`, dim). Files with sidecars get a fold marker `▿` (open) / `▹` (folded); `z` chords fold
  (`za`/`zz` toggle, `zo`, `zc`, `zM` all, `zR` all open). Matching rules: docs/subtitles.md.
- `/` filters by substring, case-insensitive, over file and sidecar names; a file stays if it or one of its
  sidecars matches. While filtering, folds are ignored. Esc while typing cancels; Enter keeps the filter.
- Row status (`App::staged_file_status`): unstaged plain; staged and valid yellow italic; staged but invalid
  `⚠ ` plus warning colour. The highlight keeps that colour when focus is on the track list.
- `r` on a file row unstages that file, `R` unstages every file; both go through `Dialog::ConfirmReset`.
- Selecting a file starts a probe after 120 ms of no movement (`start_pending_probe`), so holding `j` does not
  queue a probe per file. The probe worker coalesces to the newest request; stale answers are dropped by
  `generation`.

## Details pane and track list
- Pane title is the file name. Content by state: directory read error ("Could not read directory", red);
  "No regular files in this directory."; "Loading metadata…" while ffprobe runs (navigation keeps working);
  probe outcome `Video` → the track overview; `NotVideo(reason)` → "Unsupported format"; `Error` → "Probe error".
- Overview sections: `Container`, `Video (n)`, `Audio (n)`, then two subtitle columns side by side:
  `Embedded subtitles (n)` (tracks that end up in the container) and `External subtitles (n)` (sidecars and
  tracks staged for export). Attachments and data streams have no row.
- Row order = `App::track_rows()`: container, video, audio, left subtitle column, right column. Rows show
  staged values; changed rows are yellow italic, deleted rows marked, conflicting ones flagged.
- `Enter` on a row opens that kind's settings dialog (`open_track_settings`): container → `ContainerSettings`,
  video → `VideoSettings`, audio → `AudioSettings`, subtitle (embedded or sidecar) → `SubtitleSettings`. What
  they change: docs/editing.md and docs/subtitles.md. Other track-list actions (move, delete, default, transfer
  between columns, `a` new track, `c` edit page, `Ctrl+S` save): docs/keybindings.md, docs/editing.md.
- `i` opens the info popup (`ui.rs` `details_popup_content`): `Container information`, `Video #n`, `Audio #n`,
  `Subtitle #n` or `External subtitle`. It shows the staged values, with changed fields marked.

## Dialogs
`Dialog` in `app.rs`; drawn by `ui.rs` `render_dialog` over a dimmed backdrop. Owner docs for the details:
- docs/keybindings.md: `Keybindings`.
- docs/editing.md: `ContainerSettings`, `VideoSettings`, `AudioSettings`, `ConfirmProcessAll`,
  `BatchProcessing`, `ConfirmCancel`, `ConfirmReset`, `ResolveConflicts`.
- docs/subtitles.md: `SubtitleSettings`, `CreateTrack`.
- docs/subtitle-edit.md: `EditCue`, `CueLength`, `ConfirmLeaveCues`, `PreviewSettings`, `AutoSyncing`.
- `Error`: a failed edit's message (`App::show_error`); Enter or a back key dismisses it.

General behaviour:
- Two-option confirms default to the safe answer (keep, stay), except `ConfirmProcessAll`, which defaults to
  Start so a bare Enter starts the batch.
- `ResolveConflicts` opens itself whenever a staged file changed on disk and no other dialog is up; it takes
  no back key, and its button stays inert for 5 s (`CONFLICT_COUNTDOWN`) so a keystroke in flight cannot
  dismiss it.
- `AutoSyncing` takes no key at all and closes itself when the worker answers.
- No dialog opens over a running or decoding playback, and `?` is refused then too (docs/preview.md).
- Text fields share one editor (`TextInputState`, `CharClass`: `Text`, `Word`, `Digits`, `Timecode`); a
  rejected character shows a reason under the field. A bracketed paste lands in the active field as one edit.

## Notice line
- The bottom row (`render_footer`) normally shows the directory path (dim), `[Network Mode]` (yellow) on a
  network mount, and ` ? keybinds ` at the right.
- `App::notice` replaces that row, in yellow, truncated to the width. Cleared by moving the cursor and by
  several actions; an error dialog clears it too.
- The subtitle edit page shows notices in its own status line (`edit_status_line`), not the footer.

## Directory watching
`files.rs` `spawn_directory_monitor` (own thread) sends a `DirectorySnapshot` (`Files` or `Error`) only when the
listing changed.
- Watches the directory non-recursively with `notify`; after an event it waits for 150 ms of quiet
  (`EVENT_DEBOUNCE`) and rescans.
- Also rescans regardless every 1 s locally, every 10 s on a network mount (`reconcile_interval`), since
  `notify` misses changes on shares.
- A file's identity is `FileFingerprint` (length + mtime). `App::reconcile_files` keeps staged edits across a
  rescan, remaps staged sidecar changes by path and fingerprint, re-probes changed staged files on the
  conflict worker (answers every request in order, unlike the selection worker), and says so in a notice
  when a staged change had to be dropped.
- A directory that becomes unreadable shows its error in the details pane instead of an empty listing.

## Network shares
`mount.rs`: the target directory is network when its longest matching `/proc/mounts` entry has fstype `nfs`,
`nfs4`, `cifs`, `smb3`, `smbfs`, `ceph`, `glusterfs`, `9p`, `afs`, `nfsd`, or starts with `fuse.sshfs`,
`fuse.rclone`, `sshfs`, `rclone`. Non-Linux: always local. Decided once at start (`App::is_network_mount`).
- Override: `REEL_NETWORK_MODE` = `1|true|yes|on` (network) or `0|false|no|off` (local); other values fall
  through to detection.
- Network mode changes: rescan every 10 s; scans stat 8 files concurrently; ffprobe gets `-probesize 2000000
  -analyzeduration 3000000`; worker counts and preview prefetch come from the `network` config keys; edit
  intermediates go to local `$TMPDIR/reel-tui-scratch` (docs/editing.md).

## Probe cache
`cache.rs` `DiskCache`: `probe_cache.json` in `$XDG_CACHE_HOME/reel-tui/` or `~/.cache/reel-tui/` (empty
values count as unset; neither set → no cache). Same directory holds `edit_errors.log`, `icon.png` and the
frame cache (docs/preview.md).
- Keyed by path, valid only while length and mtime match. Loaded once at start; the in-memory cache is filled
  per file on demand. Saved at most once per drained batch of probe results, via a temp file and rename.
- Unreadable or malformed cache → empty cache, never a failed launch. A `Video` entry with no real video stream
  (only cover art or a still image) is dropped on load and re-probed.
- Tests never touch it: `cache_dir()` is a throwaway dir under `cfg(test)`; e2e sets `XDG_CACHE_HOME`.

## Config file
`$XDG_CONFIG_HOME/reel/config.toml`, else `~/.config/reel/config.toml` (`reel`, not `reel-tui`). Read once at
start. Missing, unreadable or malformed → defaults; each omitted key keeps its own default.

| Key | Default | Limits / meaning |
|---|---|---|
| `notifications.enabled` | `true` | desktop notification per finished file |
| `workers.transcode` | `1` | clamped 1–16 |
| `workers.remux` | `5` | clamped 1–16 |
| `workers.network.transcode` | `1` | clamped 1–16, used on a network mount |
| `workers.network.remux` | `1` | clamped 1–16, used on a network mount |
| `preview.cache_tracks` | `10` | media files kept in the frame cache, 0–1024 |
| `preview.cache_megabytes` | `2048` | disk backstop for the frame cache, 0 allowed |
| `preview.prefetch.enabled` | `true` | render every cue's frame in the background on opening the edit page |
| `preview.prefetch.network` | `false` | the same on a network mount |
| `preview.playback.fps` | `30` | scrub playback target, clamped 5–60 |
| `preview.playback.pad` | `1.0` | seconds either side of the cue, float, max 10; negative or NaN → default |

Session-only playback settings (speed, loop, sound) are not in the file; they live in the subtitle edit page's
`:` popup, whose reset returns to the config file's values (docs/preview.md).

## CLI
Usage: `reel --help`. Not in help:
- An argument starting with `-` (except `-` itself) that is not a known option → `error: unknown option '…'`,
  usage, exit 2. A second directory → `unexpected argument '…'; only one DIRECTORY may be provided`, exit 2.
  `--` ends option parsing.
- A runtime failure (no FFmpeg, unreadable cwd, …) prints `Error: …` to stderr, exit 1. `--version` prints
  `reel <version>`.
- The directory is canonicalized before use.

## Tool floors
`requirements.rs`. Before the terminal is touched, `check_ffmpeg_suite` runs `ffprobe -version` and
`ffmpeg -version`; either missing, too old (< 8.1), or with no release version in its banner (git snapshot
builds like `N-119779-g…`) refuses to start with a plain stderr message. Banner parsing accepts distro
decorations (`n8.1.2`, `6.1.1-3ubuntu5`, `5.1.6-0+deb12u1`, …). `seconv` (5.1.0, detected by capability) and
`tesseract` (4.0) are optional: missing or old ones disable individual subtitle choices
(`subtitle::ToolCapabilities`, docs/subtitles.md). Why each floor: CLAUDE.md → "Tool floors".

## Desktop notifications
`notification.rs`: one worker thread, via `notify-rust`. Sent when a file finishes processing successfully,
only if `notifications.enabled` and the terminal last reported losing focus (xterm focus reporting). A
terminal that never reports focus counts as focused, so it never notifies. App name `reel`, summary `Reel`,
body `<file name> finished processing.`; icon is `assets/icon.png`, written once to the cache dir. Failures
are ignored. Under `cfg(test)` nothing reaches the desktop.

## Terminal and event loop
`main.rs`. Before raw mode: tool check, directory canonicalize, directory monitor, probe workers, config,
mount check, edit worker pools, image-protocol query (`Picker::from_query_stdio`, halfblocks refused by
`preview::drawing_picker`), audio device format. Then `ratatui::run` (raw mode, alternate screen, restored on
exit and on panic) with bracketed paste and focus reporting, each undone in `Drop` guards.
- Loop: drain directory, probe, conflict-probe, edit and preview channels; start pending probe and preview;
  advance playback; maybe open the conflict dialog; draw; poll keys.
- Draws only when something changed or an animation runs, plus one trailing frame after it stops
  (`ui::RedrawState`). Poll interval 50 ms, 5 ms while a playback runs.
- Only key presses count (not repeats/releases). `Ctrl+C` is an ordinary unbound key; quitting is a back
  key on the file list.

## Decisions
- A back key (`Esc`/`q`) peels layers: dialogs, modes, running playbacks, filters, pages. It never moves
  focus between panes drawn on one page (the edit page's timeline focus comes home with `Ctrl+K`, not `Esc`);
  leaving a page takes focus home with it. Otherwise leaving a page you entered once costs two presses.
- When an action does not work for the selected kind of thing, the message says the feature is missing and
  names the type ("Editing video tracks is not implemented yet.", `App::unimplemented_track_notice`), never
  an instruction to pick something else.
- No inline control help in any dialog, popup or view: key help lives only in the keybindings popup. Its own
  footer naming `?` and `K` is the one exception; `the_edit_page_should_not_carry_inline_control_hints`
  guards it.
- FFmpeg check and image/audio queries run before the alternate screen: their output or terminal round trip
  would otherwise corrupt or hang the UI.
- Config and cache failures fall back to defaults: a bad file is never worth failing a launch over.
- Network mode slows rescans, caps probes and serialises remuxes: every round trip to a share costs.
- `ResolveConflicts` cannot be dismissed with a back key: a deferred conflict leaves a staged edit pointing
  at tracks the file no longer has.
- `Keybindings` context is captured on `?`, not at render time, since by then the dialog is the popup itself.
- A back key (`Esc`/`q`) peels layers (dialogs, modes, running playbacks, pages), never a focus move between
  panes drawn on one page: a reader who moved between panes is no deeper in. Focus moves back with its own key
  (`Ctrl+K` on the subtitle edit page), and leaving a page takes the focus home with it.
