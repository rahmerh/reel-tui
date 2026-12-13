# Subtitle edit page

The page opened with `c` on a subtitle track: edits the track itself (cue words, timing, adding and removing
cues) against the picture and sound, unlike the subtitle settings popup, which edits metadata only.
Code: `src/subtitle_edit.rs` (page state), `src/cue.rs` (parsing, groups, lanes, timeline window),
`src/sync.rs` (auto sync), `src/app.rs` (opening, staging, leaving), `src/input.rs` (routing),
`src/ui.rs` (`render_subtitle_edit` and the `render_edit_*` / `render_cue_*` functions),
`src/subtitle.rs` (`CueChanges`, `rewrite_srt_cues`). Keys: `docs/keybindings.md`. Frames, frame cache and
scrub playback (`p`): `docs/preview.md`.

## Opening
- From the track list (Streams layer) on a subtitle track. Refused with a notice for: the container row, a
  non-subtitle track, a track marked for deletion, an unknown codec.
- What opens (`ToolCapabilities::preview_blocked`): SubRip and ASS (cues parsed from a `-c:s copy`
  extraction); WebVTT and MOV Text (transcoded to SubRip on extraction, only if the FFmpeg build can decode
  them); TTML, PGS, VobSub refused ("not implemented yet").
- **Changes are SubRip only.** Text edits, insertions, deletion marks, `t`, `T`, `A` and the length dialog
  on any other format answer "Only SubRip cues can be edited here; this track is another format."
  Other formats are view-and-preview only.
- Each opening gets a scratch dir (`PreviewWorkspace`, under the system temp dir) removed when the page
  closes, and a `page_generation`; worker results from an older generation are dropped.
- Load states (`LoadStatus`): loading, failed (message over the page), ready. A track with no cues is
  ready: the cue panel says it is empty and the timeline still works, so `i` can add the first cue.
- `PreviewSupport` is decided once at opening: no image protocol, or no libass (`subtitles` + `scale`
  filters), leaves the page fully editable with the reason written in the preview pane.
- A new track made with `a` on the track list is a zero-byte sidecar (`<name>.<lang>.srt`, real language
  required) written at once, then the page opens on it.

## Layout
- Preview pane left (frame at the selected cue, or at the timeline cursor), cue panel right (min 30 columns,
  fixed-format timings), timeline across the bottom (lanes + 3 rows: borders and axis), status row when
  there is something to say.
- Status row (`edit_status_line`), one line, first match wins: a refusal (`App::notice`, yellow), why the
  selected cue's frame failed, why the cursor's frame failed, "Preparing playback…", network-mount note for
  the background pass. Movement clears a refusal. A running background pass shows its count on the cue
  panel border instead.
- Preview pane title: playback settings that differ from `config.toml` (speed, loop, sound, non-first
  audio track).
- At the smallest size the axis is dropped before a row of the cue list.

## Cue panel
- Drawn per **overlap group** (`cue::group_overlaps`): a run of cues where each starts before the run's
  furthest end so far (`<`, so touching cues are separate). A lone cue is a group of one; a group is one
  row with a fork above it, members dropped one row by start order.
- At most `GROUP_COLUMNS` = 2 members side by side; the group is cut into pages of 2 from its first member
  (last page backs up to show two). `j`/`k` move by group; `h`/`l` move inside a group and stop at its ends;
  the page turns only when the cursor leaves it.
- Each group remembers the cue and page it was left on (`group_memory`); `k` back in returns there. `gg`
  is the first cue, `G` the last group's first member.
- Block: timing on the top border, text inside. Border counts staged rewrites and deletion marks
  (`App::staged_cue_edits` / `staged_cue_deletions`, positions in the page's list); rewritten rows are
  yellow, rows marked to go red.

## Timeline pane
- Window (`cue::TimelineWindow::fitted`): anchored on the selected cue, clamped to the media, one of
  60/30/15/8 s (`WINDOW_STEPS`), shortened until the cues in it fit at 6 columns each across all lanes, but
  never shorter than 1.5× the selected cue. Empty track: `TimelineWindow::around` the cursor.
- Lanes (`cue::pack_lanes`): greedy first-fit, at most `MAX_LANES` = 4; extra cues are crowded onto the
  last lane and marked as overflow (marking hidden while the whole track is being retimed). A track with
  no overlaps uses one lane.
- Axis: tick interval from 30/15/10/5/2/1 s, aiming at ~6 readings; dashed gridlines under each tick, from
  the same `axis_columns`.
- Marks: selected cue cyan (painted last, stays on top), playhead yellow, timeline cursor green on top of
  everything. In timing mode the selection turns yellow and the playhead cyan. The ends `h`/`l` will move
  are drawn as solid (reversed) handles.
- Title: the selected cue's exact times, plus its shift and changed length once staged; with track scale on,
  the labelled track shift instead; with the cursor in the timeline, the cursor's moment only.

## Focus between panes
- `EditFocus`: cue panel (default) or timeline. The focused pane owns the movement keys.
- Entering the timeline seeds its cursor on the instant the still was grabbed at (`preview::seek_for` of
  the selected cue), so nothing moves on arrival; refused while loading, failed or with nothing to draw.
- While the timeline has focus, no cue is marked anywhere (no filled block, no bracket); `d` and `j`/`k`
  are inert. The window scroll is remembered during the visit, so the cursor moves through it before it
  scrolls; leaving forgets it.
- Cursor steps: 500 ms (`TIMELINE_STEP`), 5 s leap, 50 ms fine (`TIMELINE_FINE_STEP` = `TIMING_STEP`, so a
  cue can be nudged onto any frame the cursor can reach). Stops at `seek_ceiling` (or the last cue's end
  when the duration is unknown). Every move stops a playback. The cursor's frame is never cached and is
  always debounced.

## Editing cue text and adding cues
- `i` with the cue panel focused: multi-line editor (`CueEditor`, characters not bytes) on the selected
  cue, caret at the end. Closing it **stages** the text (no discard on `Esc`); unchanged text stages
  nothing. Refused on a cue marked to go.
- `i` with the timeline focused: editor for a new cue at the cursor. Closing with non-blank text inserts it
  (`INSERT_DURATION` = 2 s, end held inside the media); blank stages nothing.
- An inserted cue goes into the list at its place in time and is selected; groups are rebuilt and lanes
  repacked; frames of cues sharing its screen are dropped; a playback stops.

## Removing cues
- `d` toggles a deletion mark on the selected file cue. The row stays (marked, still burned into the
  preview) until a save; marking advances the cursor, unmarking does not. A staged rewrite of that cue is
  kept. A cue added this session is removed outright instead. The last remaining cue cannot be marked
  ("A subtitle track needs at least one cue; delete the track itself instead."). Allowed during playback.

## Timing mode, one cue (`t`)
- A mode, not a dialog, so it works while a span plays; sticky across `j`/`k`.
- Grip (`CueGrip`): start, whole (default each time `t` turns on), end; moved with `Ctrl+H`/`Ctrl+L`, no
  wrap. `h`/`l` move the gripped part by `TIMING_STEP` = 50 ms, `H`/`L` by 10 steps.
- Whole cue keeps its length; at 0:00 the whole shift shortens rather than clipping the start. An edge
  stops at `MIN_CUE_LENGTH` = 50 ms from the other edge; the start stops at 0:00; the end is not capped to
  the media.
- `D` opens the length dialog: `mm:ss.mmm`, keeps the start. Bad value keeps it open with the reason;
  under 0.05 s or longer than the media is refused; the current length closes without staging.
- `r` puts the cue back to the file's timing (words kept); nothing for an inserted cue.
- Every retime drops frames of all cues overlapping the old or new span, repacks lanes, stops a playback.
  Refused on a cue marked to go.

## Global retiming (`T`)
- The same mode at track scale (`TimingScope::Track`); `t` and `T` replace each other. `h`/`l`/`H`/`L` move
  every cue by the same amount (`shift_all`); a backward shift is clamped by the earliest cue so no cue is
  bunched at 0:00. Cues marked to go move too.
- All frames are dropped; groups kept (a uniform shift cannot change overlaps), lanes repacked.
- `track_shift` (signed ms) is kept separately, untouched by per-cue nudges, and shown labelled in the
  title. `r` at track scale restores every file cue's timing (words kept, inserted cues stay): no undo.

## Auto sync (`A`)
- Finds one constant offset between the cues and the audio and applies it like a `T` shift (same staging,
  correctable with the same keys). No speed/stretch correction.
- Worker (`preview::sync_track`): decodes the audio stream chosen in the `:` popup to mono `f32le` at
  16 kHz. No audio stream fails with a message.
- `sync::detect_speech_regions`: 20 ms energy frames, speech = above 3× the 20th-percentile energy, gaps
  under 300 ms bridged, regions under 100 ms dropped. Not a voice detector: music counts as speech.
- `sync::find_offset`: both sets binned at 50 ms, searched ±180 s, scored as the fraction of cue-on bins
  that land on speech. Below 0.2, or best offset on the search edge: "Couldn't confidently align this track
  to the audio." Zero offset: "Already in sync." Otherwise "Synced: shifted by +1.35s".
- Uses the page's cues as they stand (staged edits included). Shows a blocking `AutoSyncing` dialog with no
  dismiss key until the answer arrives; refused during a playback; a second press while running is ignored.

## Cue search
- `/` opens a filter bar on the cue panel: case-insensitive substring on the cue's shown text (staged words,
  no ASS tags), never timings. A group is shown whole if any member matches; matches are highlighted;
  entering a group lands on its first match.
- The filter is a projection (`visible`): cue list, timeline, frames and staged keys still see every cue.
- The cursor stays put while its group still matches; no match at all leaves it where it was.
- `Enter` keeps the filter and returns keys to the list; `Esc` in the bar drops it and returns to the cue the
  search started on (by `CueOrigin`); a later `Esc` clears a kept filter. The filter dies with the page.

## Preview settings popup (`:`)
- Rows: Video track, Audio track, Subtitle track, then Speed, Loop, Sound, Padding, Frame rate. `K` explains
  a row, `r` resets it. Refused while a span plays.
- Playback rows take effect at once, for the session only (`PreviewSettings`; `config.toml` is the default,
  never written). Speed has no config key.
- Track rows are pending until the popup closes. Audio applies to the next `p` (and `A`). Video re-opens the
  page on the same track, cursor kept. Subtitle re-opens on the other track, cursor reset; with unsaved cue
  edits it asks the leave question first. Choices live on `App` and are absolute stream indexes.

## Staged cue edits
- Live in the track's `SubtitleChange.cues` (`subtitle::CueChanges`), beside any other staged change to
  that track:
  - `edits`: file position → `CueEdit` (new text, start, end, plus `original` `CueSnapshot` of the file's
    words and timing);
  - `inserts`: insertion id → `CueInsert`;
  - `deletes`: file position → `CueSnapshot`.
- `SubtitleEditState::origins` maps each page row to `CueOrigin::File(position)` or `Inserted(id)`.
- An edit that matches the file again is removed; an empty `CueChanges` drops the whole change, so the
  track stops looking modified.

## Saving
- `Ctrl+S` on the page runs the normal save (`request_process_all` → confirm → batch; `docs/editing.md`).
  The page notes itself (`pending_reopen`), is closed by the rescan, then re-opens on the same track after
  the re-probe with the cursor restored; if the track can no longer open, the track list shows why.
- Writing (`edit::rewrite_cue_file` → `subtitle::rewrite_srt_cues`): re-parse the file on disk, check every
  deletion's snapshot, apply rewrites (each checked against its snapshot), drop deletions, append
  insertions, sort by time and renumber. A snapshot mismatch fails the save ("file no longer matches").
  The result is staged in the workspace and published with backup and rollback; an embedded track goes in
  through a remux, a sidecar is replaced (or imported if also staged).

## Leaving
- `Esc` (and `q`) peel one layer: a playback, then a kept filter, then timing mode, then leave; timeline
  focus is not a layer. With unsaved cue edits (deletion marks
  included) it asks first; discard drops only the cue edits of this track, keeping its other staged changes.
- `close_subtitle_edit` is the one close: frees the workspace, kills an extraction in flight, stops
  playback. A track made with `a` that is still empty is deleted on leave (`PageExit::Leaving`) but kept
  when the page re-opens on it (`PageExit::Reopening`). A refusal notice is not carried to the track list.

## Decisions
- Staged edits keyed by file position + snapshot of words *and* timing, never renumbered; page rows
  translate through `origins`: a cue has no id, and renumbering would silently move edits already staged.
- `rewrite_srt_cues` order is fixed (check deletions, rewrite, drop, append, sort, renumber): positions
  address the file as read, and any other order lands edits on the wrong line.
- One staged entry per cue storing the result, not the operation; inserts are the only second map: every
  gate asks one `is_empty()`.
- Overlap groups are not recomputed after a retime (lanes are): recomputing reflows the list under a held
  key. Recomputed on insert/remove only.
- Whole-track moves stage in one pass (`stage_whole_track_shift`, shared by `T` and `A`): per-cue
  `stage_cue_change` clones the whole map per cue, quadratic on a held key.
- A retime drops frames of every cue overlapping the old or new span: a frame burns everything on screen.
- Every timeline cue is drawn the same way; crowding is fixed by a shorter window, not by demoting cues.
  `axis_columns` is the only source of tick columns.
- Notices reach this page through `edit_status_line`: the page never draws `render_footer`.
- Preview stream choice lives on `App`, by absolute index: switching destroys the page.
- `PageExit::Reopening` must keep a new empty sidecar the re-opened page is about to read.
- New tracks are real zero-byte sidecars with a real language: staging needs an existing source, and a save
  refuses `und`.
- The search filters the panel only, never renumbers or filters the timeline.
- `Alt+H`/`Alt+L` stay unbound: grip + plain `h`/`l` replaced grow/shrink pairs.
- SubRip only for changes: ASS text carries styles, and its timing anchors `\move`/`\fad`/karaoke tags.
- Timing is a mode, not a dialog: it must work during playback, and no dialog may cover a playback.
- `A` blocks with a dialog: a hand nudge during the decode would stack with the computed offset unseen.
- Track-wide shifts clamp on the earliest cue: clamping per cue would stretch the track.
- Leaving with unsaved cue edits asks: they are visible nowhere else, and a later `Ctrl+S` would write them.
- Named "the subtitle edit page" everywhere (prose, comments, commits; code `subtitle_edit`,
  `Layer::SubtitleEdit`, `SubtitleEditState`), never a "timing" or "sync" page: it edits the track itself, and
  timing is one thing it does. New features on it are editing features, not preview polish.
