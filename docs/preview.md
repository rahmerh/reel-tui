# Preview

The picture side of the subtitle edit page: still frames with the subtitles burned in, the on-disk frame cache,
the background warm pass, and scrub playback with sound.
Code: `src/preview.rs` (workers, ffmpeg commands, sizing), `src/framecache.rs` (disk cache),
`src/audio.rs` (sound and clock), `src/subtitle_edit.rs` (`Playback`, frame window, `FRAME_DEBOUNCE`),
`src/app.rs` (`start_pending_preview`, `toggle_playback`, `PreviewSettings`), `src/ui.rs` (`render_edit_preview`,
`edit_status_line`), `src/main.rs` (picker and audio format queried at startup).

Keys are in docs/keybindings.md; the page itself (cues, timeline, retiming, auto sync `A`) in
docs/subtitle-edit.md; config file keys and the cache directory in docs/app.md.

## When there is a picture
- Startup (`main.rs`, before raw mode): `Picker::from_query_stdio()`, then `preview::drawing_picker` drops a
  **halfblocks** answer, so only kitty, iTerm2 and sixel terminals get frames. Also `audio::device_format()`.
- No picker: `PreviewHandles` has no frame worker; page says once, in the pane,
  "Preview is not possible: this terminal cannot display images." (`PreviewSupport::NoImageProtocol`).
- FFmpeg without the `subtitles` filter (no libass): "Preview is not possible: this FFmpeg was built without
  libass, so a cue cannot be drawn onto a frame." (`NoSubtitleBurn`). Cues stay editable either way.
- Both gates also switch off the warm pass and playback: a frame that can only fail is never requested.
- The page still works as text without a picture. Auto sync has its own worker and needs no picker.

## Workers and workspace
- `spawn_preview_workers` starts threads, all reporting on one `PreviewEvent` channel:
  - **prepare**: reads the track's cues (sidecar read directly; embedded stream extracted with `ffmpeg`
    into the workspace as `cues.srt`/`.ass`, `-c:s copy` for formats the crate parses, SubRip transcode for the
    rest). ASS keeps `[Script Info]`, `[V4+ Styles]` and the `Format:` line as `CueStyle::Ass`.
  - **frame**: the selected cue's still (`wanted`), its neighbours from cache only (`nearby`), and the timeline
    cursor's moment (`scrub`). Also decodes playback spans.
  - **warm**: renders the whole track into the cache in the background.
  - **sync**: decodes the track's audio (mono `f32le`, 16 kHz) for auto sync (`src/sync.rs`).
- Requests carry a page **generation** (`AtomicU64`); `abandon` bumps it and running `ffmpeg` is killed
  (25 ms poll, `run_cancellable`). Playback has its own generation so stopping it leaves the warm pass running.
- Queued frame requests coalesce to the newest (`newest_frame`); a dropped `wanted`/`scrub` is carried forward.
- Workspace: `$TMPDIR/reel-tui-preview/<unique>/` (`PreviewWorkspace`), removed when the page closes. `ffmpeg`
  runs with it as cwd and gets bare relative names, so no filter-graph escaping is ever needed.
- Staged subtitle names per renderer (`CueSlot`): `cue.<ext>` (interactive), `warm-<n>.<ext>` (warm worker n),
  `playback.<ext>`, `scrub.<ext>`; extension `srt` or `ass` from the track. Sound: `playback.f32`.
- Stream choice (video, audio, subtitle) comes from the preview-settings popup (`:`), lives on `App`, and is
  passed as **absolute** ffprobe indices (`-map 0:N`). Default video = first video stream that is not cover art
  (`default_video_stream`); a stale index falls back to it. Changing a track row reopens the page on close.
- Errors from these paths go to the page's status line, never to `edit_errors.log`.

## Still frames
- Seek: the cue's **start** (`seek_for`), clamped to `duration - 200 ms` (`SEEK_BACKOFF`) only when the duration
  is known (zero = unknown, no clamp). The timeline cursor is clamped by the same `seek_ceiling`.
- Burned in: every cue on screen at that instant (`cue::on_screen_at`), the anchor cue always included. Each is
  retimed to cover a 600 s window from zero (`BURN_WINDOW`), since `-ss` before `-i` resets timestamps.
  Animated ASS effects are frozen at one phase in a still; playback keeps real timings.
- Timeline-cursor moment: what a viewer sees there, nothing forced in; nothing on screen means no
  `subtitles` filter at all.
- Command (`frame_command`): `ffmpeg -ss <t> -i <media> -map 0:<v> -frames:v 1
  -vf subtitles=<staged>,scale=W:H:force_original_aspect_ratio=decrease -f image2pipe -vcodec mjpeg
  -pix_fmt yuvj420p -q:v 2 -`. `subtitles` before `scale` so libass lays out at source resolution.
- Size (`target_pixels`): source resolution shrunk to fit 1920x1080 (`MAX_FRAME_PIXELS`), never enlarged, even
  dimensions; unknown resolution takes the cap. Fixed so one cached frame serves every pane size.
- Decode and protocol encode happen on the worker, not the UI thread. A failed frame leaves the pane empty and
  shows the reason in red on the status line (`frame_error`, `scrub_error`).

## Frame window and debounce
- `FRAME_DEBOUNCE` 120 ms: only a selected cue that must be **rendered** waits for the cursor to settle; a cached
  one is requested at once.
- The page keeps the selected cue plus up to `NEARBY_FRAMES` (2) either side encoded, so a cursor move draws
  in the same frame. `window_radius()` lowers that to fit `FRAME_WINDOW_BUDGET` (48 MB of encoded protocol
  data), floored at 1. Cost per cell from the protocol (`frame_bytes_per_cell`: kitty RGBA base64, iTerm2
  base64 PNG bounded uncompressed, sixel ~1 byte/pixel).
- Neighbours are encoded from the cache only; misses and failures are skipped silently.
- Editing a cue's text drops its encoded frame; the disk cache needs no invalidation (the key changes).
- A pane resize drops every encoded frame; `Image` draws nothing if a protocol is larger than its area.

## Frame cache
- Location: `<cache dir>/preview_frames/{media_key}/{cue_key}.jpg` (cache dir: docs/app.md; under `cfg(test)`
  a throwaway dir, in e2e a redirected `XDG_CACHE_HOME`). JPEG, ~90 KB at 1080p.
- Content-addressed, no index, no lock. Writes go to a temp file in the media dir, then rename.
  Every failure is swallowed: an unwritable cache is a slow page, not a broken one.
- `media_key` = FNV-1a 128-bit (hand-written, stable across Rust releases) of media path, `video_identity`,
  render `pixels` and `CACHE_FORMAT_VERSION` (now 6).
- `video_identity` (from the existing probe, no subprocess): the chosen video stream's codec name, codec tag,
  profile, width, height, pix_fmt, avg_frame_rate, duration (stream's own, else its Matroska `DURATION` tag),
  bit_rate, extradata_size; absent fields count as empty. A remux keeps all of these, so a save keeps every frame.
- `cue_key` = hash of the staged subtitle file handed to libass (all cues on screen, with styles) plus the
  cue's start and end in ms. `moment_key` = tag + staged file (or empty) + instant in ms, same media dir.
- `.used` marker in each media dir is touched on every page open (`touch`), so eviction is least recently used,
  not least recently written.
- `prune(tracks, bytes, open)` runs once per page open on the warm worker, before the pass: deletes whole
  LRU media dirs until at most `tracks` remain and the total fits `bytes`; never the open one (counted, never
  reclaimed). Also deletes any non-directory in the root. Config: `[preview] cache_tracks` (default 10),
  `cache_megabytes` (default 2048).
- Scrub playback frames are never cached.

## Warm pass
- On page open when prefetch is on (`[preview.prefetch] enabled`, default true; `network`, default false, on
  network mounts). Off on a network mount shows "Preview frames are not generated on network mounts."
- Workers: half the cores, clamped 1..3 (`MAX_WARM_WORKERS`), each on a **contiguous slice** in list order,
  each staging under its own `warm-<n>` name. Groups of on-screen cues come from the whole cue list.
- Existence is checked with a stat, not a read. Gives up on the track after 3 consecutive failures
  (`WARM_FAILURE_TOLERANCE`); the real error then shows when that cue is selected.
- Progress (`WarmProgress`, at most every 100 ms, first and last always): `done` and `rendered` (cues that cost
  an `ffmpeg` run) on the cue panel border. `rendered == 0` on reopen means the cache did its job.

## Scrub playback
- `p` plays a span: around the selected cue (`playback_pad` either side, `[preview.playback] pad`, default 1 s),
  or with the timeline focused, 500 ms either side of the cursor (`CURSOR_PLAYBACK_REACH`) plus the pad.
  Clamped to the media. `p` again stops it, also while decoding ("Preparing playback…" in cyan).
- Burned in: every cue appearing anywhere in the span at its real timing relative to the span start
  (`stage_span`; cues starting earlier clamp to 0). Cursor spans force nothing in.
- One `ffmpeg` decodes the whole span before it plays (`playback_command`): video as `rawvideo rgb24` on stdout,
  sound as `f32le` at the device's rate and channels into `playback.f32`. No sound (no audio stream, muted,
  or no device) means no audio output and the old `playback.f32` deleted first.
- Filters: `subtitles=<staged>`, `setpts=PTS/<speed>` (only when not 1x), `fps=<n>`, `scale=W:H` (literal).
  Audio speed: `atempo` chained in 0.5..2.0 steps (0.25x = `atempo=0.5,atempo=0.5`).
- Speeds (`PlaybackSpeed::STEPS`): 2, 1.5, 1.25, 1, 0.75, 0.5, 0.25x. Speed, loop, mute are session-only
  (popup `:`); fps (`[preview.playback] fps`, default 30) and pad come from config.
- Frame rate: requested fps, capped by `source_capped_fps` (ceil(source rate x speed)), then lowered by
  `affordable_fps` so `pixels x 3 x fps x span/speed` fits `PLAYBACK_BUDGET` (384 MB), floored at 5 fps
  (`MIN_PLAYBACK_FPS`; below that the budget is overshot instead).
- Size: `playback_cells` fits the source aspect into the pane in cells using the font's cell size;
  `playback_pixels` = cells x font cell size, so frames are decoded at the exact drawn resolution.
- Drawing (`Playback::advance`): the clock is read once per step, the frame index is `floor(position x fps)`
  (`frame_index_at`), only that frame is encoded, and only when it changes. Playhead in media time =
  frame time x speed. Before the first frame the still stays in the pane. Loop opens a fresh device from
  the in-memory samples (`AudioSource`), no new `ffmpeg`.
- A pane resize does not stop a playback; frames are re-encoded for the current cell area.
- Dialogs: `:` and `?` are refused while a playback runs or decodes; a self-raised dialog (conflict notice)
  stops it. The still picture is not drawn while any dialog is up.
- The preview pane title shows a badge for speed, loop, mute and a non-first audio track when they differ.

## Audio
- `audio::device_format()` queries the default output device once in `main` before the alternate screen;
  failure gives `OutputFormat::FALLBACK` (48 kHz stereo).
- `audio::open` builds a `CpalOutput` on its own parked thread (stream never leaves it); dropping the output
  stops it, the single stop path for Esc, cue change and quit. Device must answer within 1 s
  (`DEVICE_TIMEOUT`) else `SilentOutput`.
- `SilentOutput` is production code: no device, no audio track or muted all play a silent slideshow at the
  right rate, clocked by wall time. Tests and e2e take this path.
- `PlaybackClock`: anchored in each callback from the device's reported playback time (`now + lead -
  already_queued`), not from samples written; `None` until the first callback. `span_slice` clamps the copy
  start so a video span outlasting its sound does not panic the audio thread.
- Build needs `pkg-config` and ALSA headers (`cpal`); no sound device is needed at run time.

## Decisions
- Halfblocks refused (`drawing_picker`), no cells-and-colours fallback: a coloured smear cannot show whether
  a burned-in line lands.
- Preview code does not use `edit.rs`: a read-only preview must not write `edit_errors.log`.
- Still frame at cue start, not midpoint: the arrival frame is what is being judged.
- Stills retime staged cues across a 600 s window: at real timing a seek a rounding off draws nothing.
- No `subtitles` filter when nothing is on screen and no dangling comma: libass rejects an empty file,
  `ffmpeg` an empty filter.
- `-pix_fmt yuvj420p` on stills: mjpeg refuses limited-range YUV.
- `media_key` describes the video stream, not the file: every save is a remux; keying on size/mtime orphaned
  the track's frames on every save. Use the stream's duration, never the file's (FFmpeg 8.1 shifts audio ends
  on remux). Do not reintroduce `migrate`, `frames_survive_edit`, `App::move_frame_cache` or
  `pending_frame_moves`.
- `cue_key` hashes the staged file, not cue text: two ASS cues with equal text can draw differently. It
  covers every cue on screen.
- Evict whole media directories only, never single frames, never the open one: half a track re-renders on
  every visit, and every past cache bug came from evicting single frames.
- Two eviction bounds: track count is the real unit; bytes is a backstop against `No space left on device`.
- Bump `CACHE_FORMAT_VERSION` when a stored frame changes meaning: keys do not encode format, so stale
  files would collide with live keys.
- Warm groups from the whole cue list and one staged file per worker: otherwise a wrong picture is filed under
  the right key, and only the bytes show it.
- Warm workers = half the cores, max 3: three on two cores made the foreground grab 157% slower.
- `FRAME_DEBOUNCE` holds back only a cue that must be rendered: a cached frame is a read plus an encode.
- `newest_frame` carries a coalesced-away `wanted`/`scrub` forward: the page never re-asks, so the pane stays
  empty.
- `window_radius()`, `prune_frames`, `nearby_frame_targets` and `has_missing_nearby` use the same radius.
- Playback `scale` is literal `W:H`, no `force_original_aspect_ratio`: output is sliced by `w*h*3`, a frame one
  row short shears the rest. Proportions come from `playback_cells`.
- `playback_cells` and `playback_pixels` apply the font's cell aspect in opposite directions and must cancel;
  never a constant 2. Both errors distort the picture with no count or key noticing.
- Sound to a file, not a second pipe: two pipes deadlock. A silent run deletes the file first and never reads
  it, or the previous cue's audio plays.
- `setpts` after `subtitles` (libass times against source timestamps) and before `fps` (rate samples output
  time). `atempo=0.25` is refused, so chain 0.5s. Budget the stretched span (`span / speed`), and cap fps at
  the source rate first so the budget is not charged for duplicated frames.
- The audio device is the clock: counting written samples leads by the device latency and looks like an early
  subtitle.
- A pane resize must not stop a playback: starting one adds a status row, which resizes the pane.
- No dialog over a running or decoding playback, no still under any dialog: image protocols bypass the cell
  buffer, giving an invisible key-eating dialog or a stale border. `TestBackend` cannot see it; tests assert
  the rule.
- Playback frames are not cached: a run of frames keyed on time has no unit of use to evict by.
