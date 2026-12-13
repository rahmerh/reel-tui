# Editing and saving

Track and container edits are staged per file without touching disk; Ctrl+S saves every staged file in one batch
by remuxing into a temporary file, re-probing it, and publishing it transactionally.
Code: `src/edit.rs` (validation, ffmpeg command, `apply_edits`, publish, workers, log), `src/staging.rs`
(`StagedEdit`, `BatchState`), `src/app.rs` (staging, `request_process_all`, `confirm_process_all`,
`apply_batch_event`, `reconcile_files`, conflicts), `src/probe.rs` (`probe_file`, `is_chapter_track`),
`src/config.rs` (worker counts).

## What can be staged
Per file (container row in the track list, Container settings dialog):
- **Container conversion**: MKV, MP4, MOV, WebM. Choices a file's tracks cannot fit are shown disabled with a reason.
- **Container metadata**: title, comment, date, genre, artist (written as `-metadata key=value`).

Per embedded track (keys: docs/keybindings.md):
- **Order**: tracks move only within their type group (video/audio/subtitle/other); groups keep the source's
  positions (`final_stream_order`). Subtitles have their own left-column order (`left_subtitle_order`).
- **Delete**: refused for the container, the last/every playable video track and every audio track. Deleting
  drops that track's video settings and subtitle change. Sidecars are converted, not deleted, here.
- **Default flag** per track, and per sidecar going into the file (`default_sidecars`).
- **Video** (Video settings): codec Original/H.264/HEVC/AV1; resolution presets 2160p, 1440p, 1080p, 960p (2:1),
  720p, 480p or Custom W×H (even, >= 16, Fit & pad or Stretch); rotation 0/90/180/270 clockwise; language,
  title, commentary flag. No upscaling. Resizing an original codec other than H.264/HEVC/AV1 requires picking one.
- **Audio** (Audio settings): codec Original/AAC/AC-3/E-AC-3/Opus/FLAC/ALAC/MP3/Vorbis; layout Original/7.1/5.1/
  stereo/mono (downmix only; upmix refused); language, title, roles commentary, hearing impaired, audio
  description, original, dubbed (original and dubbed exclude each other).
- **Subtitles**: conversions, OCR, import/export, flags, metadata and cue edits: docs/subtitles.md and
  docs/subtitle-edit.md. They ride the same save.

Encode settings are fixed, not user choices: video `libx264` CRF 22 medium, `libx265` CRF 24 medium,
`libsvtav1` CRF 30 preset 8; audio bitrate per codec and channel count (`audio_bitrate_kbps`); sample rate is the
source's when the codec accepts it, else the highest accepted rate below it.

Container support is a conservative shortlist (`ContainerFormat::supports_codec`): MKV takes all video/audio and
SubRip/ASS/SSA/WebVTT/PGS/VobSub, no data streams; MP4/MOV take H.264/HEVC/AV1/MPEG-4/MJPEG (+ProRes in MOV),
AAC/ALAC/AC-3/E-AC-3/MP3/Opus (+PCM in MOV), only MOV Text subtitles, `bin_data` data; WebM takes VP8/VP9/AV1,
Opus/Vorbis, WebVTT. MOV stores no stream language; MOV and WebM store no commentary flag (fields are hidden, not
offered); WebM stores no display rotation.

## Staged state
- The open file's edits live in `App` fields; selecting another file snapshots them into `App::staged_edits`
  (`StagedEdit`, keyed by path, with the fingerprint they were staged against) and loads that file's snapshot
  (`load_staged_or_reset`). Staged edits survive switching files and are lost only on quit, save, or discard.
- `App::staged_file_status`: `Unstaged`, `Valid`, or `Invalid(reason)`; drives the file list's yellow/warning
  markers. Checks: conflicts, staleness, `validate_edit`, the installed FFmpeg has each needed audio encoder,
  subtitle languages (never `und`), no empty sidecar import, container conflicts.
- `r`/`R` resets a field or more; anything beyond one field asks first (`Dialog::ConfirmReset`).

## Files changing on disk and ResolveConflicts
- `reconcile_files` runs on every directory rescan (directory monitor). A file that vanished loses its staged
  entry. A staged file whose fingerprint moved is marked `stale` (blocks Ctrl+S) and sent once per fingerprint to
  the conflict probe worker (`probe::spawn_conflict_probe_worker`). If the open file changes and has edits, its
  live edits are snapshotted first so it takes the same path; without edits it just reloads ("Selected file
  changed; reloaded latest metadata.").
- The probe answer runs `reconcile_untouched_groups`: a type group the edit does not touch is rebuilt from the
  new file silently (notice says the edits were kept); a group the edit touches whose set of tracks changed becomes
  a `conflict_groups` entry. Any subtitle change counts as touching the whole subtitle group. A file that no
  longer probes as video stays stale until it settles.
- Any conflict opens `Dialog::ResolveConflicts` on its own (stops a playback first). It lists per file what
  will be reverted and what is kept. Its single button is inert for 5 s (`CONFLICT_COUNTDOWN`, counted down in
  its label); acknowledging reverts only the conflicting groups, rebuilt from the file's current tracks; container
  target and metadata survive. An edit left staging nothing is discarded.
- For the open file, `remap_subtitle_changes` keeps sidecar-keyed changes whose sidecar is still the same path
  and fingerprint and re-points `left_subtitle_order` sidecar positions by path.

## Save: confirmation and batch
- Ctrl+S anywhere (file list, track list, settings dialogs) is `request_process_all`: snapshots the open file,
  says "No staged changes to process." when empty, shows an error naming every `Invalid` file, otherwise opens
  `Dialog::ConfirmProcessAll` listing each file's changes (`staged_edit_summary`); Enter on Start runs it.
- `confirm_process_all` builds one `EditRequest` per still-`Valid` file (deleted tracks removed from the order,
  destination always `ReplaceOriginal`) and routes it by `plan_requires_transcode`: any real video or audio
  encode goes to the transcode pool, the rest to the remux pool. Workers: `transcode_workers` 1 /
  `remux_workers` 5 locally, 1/1 on a network mount (config, clamped 1..16; docs/app.md).
- `Dialog::BatchProcessing` shows one box for one file, a table for several (label + gauge per file). Cancel
  asks first (`ConfirmCancel`); confirming flips one `AtomicBool` shared by every request, running or queued.
- Outcomes (`apply_batch_event`): `Completed` unstages the file and clears its live edits; `SourceChanged`
  unstages too (the edit was against stale data); `Failed` keeps the staged edit; `Cancelled` keeps it.
  A desktop notification goes out per completed file when the terminal is unfocused.
- When all items finish (`finish_batch_if_done`): dialog closes, notice ("Media edits saved." / "Media edits
  saved to X." / the failure reason for one file, a count summary for many), directory rescan, selection
  follows the output path, and a subtitle edit page that was open is reopened (`pending_reopen`).
- A panic inside a worker is caught and becomes `Failed("The media edit failed unexpectedly: …")`, so the pool
  never dies with the batch stuck on "processing".

## How one save runs (`apply_edits`)
1. `InspectSource`: stat (fingerprint, permissions) and re-probe the source.
2. `ValidateChanges`: `validate_edit`, `validate_subtitle_sources`, `validate_subtitle_languages`. Messages
   meaning the staged edit is stale ("tracks changed", "sidecar changed", …; `classify_edit_error`) become
   `SourceChanged`, others `Failed`. Then container conflicts against the effective container (target, or the
   source's detected one: extension cross-checked with ffprobe `format_name`); full codec conflicts only when
   converting.
3. `CreateWorkspace`: `.reel-tui-<nanos>-subtitle-work/` next to the source (on a network mount under
   `$TMPDIR/reel-tui-scratch/`). Subtitle preparation phases (extract, copy, convert, OCR, rewrite cues,
   validate) run here: docs/subtitles.md.
4. Nothing in the media changes (only sidecar outputs): `RecheckSources`, then publish the sidecars; the media
   file is not rewritten.
5. Otherwise `WriteMedia(<label>)` ("Remuxing to MKV", "Encoding video and audio", "Updating container
   metadata", …) runs ffmpeg into `.reel-tui-<nanos>-<stem>.<ext>` in the same work directory.
6. `ValidateOutput`: re-probe the temp file, container check (extension and `format_name` family), track count,
   then `validate_result`.
7. `RecheckSources`: sidecars and source fingerprint unchanged since step 1, else `SourceChanged`.
8. `PreservePermissions` (source mode onto the temp file), `PreparePublication`, `ResolveNames` (numbered
   names for clashing exported sidecars), then the publish transaction.
9. `Cleanup` (temp file and workspace removed by drop guards on every exit), `Finished` at 1.0.

## The ffmpeg command (`run_ffmpeg`)
`ffmpeg -v error -nostdin -y -progress pipe:1 -nostats [-display_rotation:v:N deg] -i source [-i replacement…]
[-i import…] -map … -map_metadata 0 -map_chapters 0 -c copy [per-stream overrides] [-movflags +faststart]
-f <muxer> temp`.
- `-map` follows `output_track_plan`: staged order, converted subtitles mapped from their replacement input,
  imports at their left-column positions; the chapter track is never mapped.
- Overrides per output index: `-c:v:N`/`-crf`/`-preset`/`-filter:v:N` (scale+pad+`setsar=1`) for encoded video;
  `-c:a:N`/`-ac`/`-ar`/`-b:a` for encoded audio; `-metadata:s:N language=/title=` and `-disposition:N` for
  tracks with settings, all tracks on a container change, subtitles and imports.
- `-display_rotation` is an input option, counted over the source's video tracks, only for tracks with settings.
  On a copy it is stored as a display matrix; an encode bakes it into the pixels (dimensions swap for 90/270).
- `+faststart` for MP4 and MOV. `-f` is always the real muxer, never inferred from the filename.
- Progress: `out_time_us` / source duration, capped at 0.97; indeterminate when the duration is unknown.
- A non-zero exit becomes "ffmpeg could not apply the track edits: <stderr, max 360 chars>".

## Output validation (`validate_result`)
Checks the re-probed temp file position by position: track count (chapter track excluded on both sides),
order, default flags, codec of every encoded/converted/imported track, audio channel layout and sample rate,
video resolution, rotation (copy path only), and language/title/role metadata for audio, video and subtitles.
Any mismatch fails the save with a message naming the position ("The encoded audio track at position 2 has the
wrong sample rate."); the original is untouched.

## Publish, rollback, cancellation
- `publish_transaction_with_progress`: refuses duplicate destinations or a destination that exists and is not
  being replaced ("… already exists; no files were changed."). Moves each replaced file to
  `transaction-backup-N` in the work directory (`BackupFile`), moves each staged file to its destination
  (`PublishFile`), then deletes the backups (`RemoveBackups`).
- Moves try `rename`, then fall back to a 1 MiB-chunk copy with measured progress, `sync_all`, permissions and
  delete (cross-device, network mounts).
- A container conversion publishes `stem.<newext>` and backs up/removes the original; if `stem.<newext>`
  already exists as another file the save fails.
- Any failure in backup or publish runs `Rollback`: deletes what was published, renames backups back.
- Cancellation is checked between phases and inside copies; a running ffmpeg/tool is killed (`StopTools`) and
  `Cleanup` follows. A cancel during publish rolls back.

## edit_errors.log
- `~/.cache/reel-tui/edit_errors.log` (`log_edit_failure`): one line per `Failed` or `SourceChanged` save
  (not cancels): `[<unix seconds>] <kind>: <path> (destination, container, stream_order, deleted_streams,
  default_streams, audio_settings: <count>, video_settings: <count>, subtitle_changes: [<source>(embedded_target,
  export_target, import, metadata)]) — <message>`. Best effort; never an error itself.
- First place to look for edit regressions. Filter out `/tmp/` paths (test noise:
  `grep -v /tmp/ ~/.cache/reel-tui/edit_errors.log | tail`). Real failures cluster in codec × container
  combinations on realistic multi-track files, and in disk space/paths during backup on network mounts.
- A fix for one quotes the log line in its regression test's doc comment (docs/testing.md).

## Decisions
- Staged, not immediate: nothing touches disk until Ctrl+S; every file goes through the same batch flow, even one.
- Two worker pools: encodes are CPU-bound and contend for cores, remuxes are I/O-bound and parallelize.
- Verify by re-probing, never trust ffmpeg's exit code: muxers silently drop titles, flags and tracks
  (FFmpeg below 8.1 erases MP4/MOV titles while exiting 0).
- Stale-edit validation errors become `SourceChanged` so the staged edit is dropped instead of retried forever.
- MP4/MOV chapter tracks (`probe::is_chapter_track`, keyed on the container's `text` tag, not the codec, since
  GoPro `gpmd` telemetry is also `bin_data`) are never mapped: `-map_chapters 0` writes them itself, mapping
  duplicates them and Matroska refuses the stream. The muxer's own chapter track is filtered from every output
  count (`validate_result`, `muxer_forced_default_positions`, `apply_edits`), or correct output fails as
  misordered.
- MP4/MOV store "default" as the track-enabled flag and the muxer enables the first track of a kind when none is
  default; validation allows exactly that (`muxer_forced_default_positions`).
- `reconcile_files` remaps staged subtitle changes by path and fingerprint, including `left_subtitle_order`
  positions. Do not go back to clearing them: writing a sidecar would discard every other staged change on the file.
- Only a structural change to a touched track group is a conflict; mtime bumps, untouched groups and edits that
  merely became invalid resolve quietly (the last shows as `Invalid`). The conflict notice has no keep/defer:
  neither yields a processable edit. Its 5 s countdown stops a keystroke already in flight from dismissing it.
- `unstage_consumed_file` clears the open file's live edits on success, or the post-save rescan re-snapshots
  them against the old fingerprint and raises a false conflict.
- Rotation only in right angles: ffprobe reads other angles back truncated, so they cannot be verified.
- Custom size floor 16 px: `libx265` refuses smaller only after the whole pipeline ran.
- Bitrate and sample rate are automatic, not options.
- Unrecognised channel counts get no `-b:a` (encoder default) rather than panicking a worker.
- A save keeps every preview frame: the frame cache keys on the video stream, not the file (docs/preview.md).
