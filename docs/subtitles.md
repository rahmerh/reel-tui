# Subtitles

Subtitle tracks outside the subtitle edit page: embedded vs sidecar tracks, import and export, format
conversion, OCR, new empty tracks, language rules and which container takes which format.
Code: `src/subtitle.rs` (formats, sidecar matching and naming, languages, tool detection, format choices),
`src/edit.rs` (`prepare_subtitle_changes`, `convert_subtitle`, `resolve_export_duplicates`, subtitle
validation, `ContainerFormat::supports_codec`), `src/app.rs` (`transfer_subtitle`, subtitle settings
dialog, `create_subtitle_track`, `automatic_ocr_language`), `src/requirements.rs` (tool floors).

## Formats

| Format | Label / row tag | Kind | Sidecar ext | ffmpeg codec | seconv name |
|---|---|---|---|---|---|
| SubRip | SubRip / SRT, `SRT` | text | `.srt` | `subrip` | `subrip` |
| ASS | ASS, `ASS` | text | `.ass` (`.ssa` read) | `ass` | `assa` |
| WebVTT | WebVTT, `VTT` | text | `.vtt` | `webvtt` | `webvtt` |
| TTML | TTML, `TTML` | text | `.ttml` | `ttml` | `ttml` |
| MOV Text | MOV Text, `MOVTXT` | text | none (container only) | `mov_text` | — |
| PGS | PGS / SUP, `PGS` | image | `.sup` | `hdmv_pgs_subtitle` | `bluraysup` |
| VobSub | VobSub, `VobSub` | image | `.sub` + `.idx` | `dvd_subtitle` | `vobsub` |

Any other codec (e.g. `eia_608`, `dvb_subtitle`) is unrecognised: no conversion, no export, no edit page
("This subtitle format is not supported yet.").

## Which container takes what

| Container | Embeddable subtitle formats | Flags kept |
|---|---|---|
| MKV / MKS | SubRip, ASS, WebVTT, PGS, VobSub | all but CC |
| MP4 / M4V / 3GP | MOV Text only | all but Original |
| MOV | MOV Text only | none (and no language tag) |
| WebM | WebVTT only | Forced, CC |
| AVI, TS, M2TS, MTS | none | — |

- TTML embeds nowhere; it exists only as a sidecar. MOV Text exists only inside MP4/MOV.
- Flags a container cannot store are dropped silently on save and hidden in the settings dialog.
- Two gates, same table: `subtitle::container_supports` (by extension) greys out choices in the
  dialog; `edit::ContainerFormat::supports_codec` refuses the save. A changed container target
  (docs/editing.md) raises a conflict per track it cannot hold, naming the formats to convert to
  ("Convert it to MOV Text."); an import into such a container says "MP4 can't import SubRip subtitle x.srt".

## Embedded vs sidecar tracks

- The track list shows two groups, `Embedded subtitles (N)` and `External subtitles (N)`, stacked or
  side by side (docs/app.md). A track moves between them by staging, not immediately; keys in
  docs/keybindings.md.
- **Sidecar** = a subtitle file in the same directory named `<media stem>.<lang>[.forced][.sdh|.cc|.hi][.<n>].<ext>`.
  Matching (`partition_sidecars`) is case-insensitive on the stem; `<lang>` is 2–8 alphanumerics or `-`
  and is canonicalised; any other token makes the file not a sidecar (it stays a plain file row).
  A `.sub` without its `.idx` is not a sidecar; with it, both files are hidden from the file list and
  travel together.
- Hosts that can own sidecars (`is_sidecar_host`): `mkv mks mp4 mov m4v webm avi ts m2ts mts`. One rule for
  the matcher and for `a`, so a new sidecar is never an orphan.
- Sidecars are fingerprinted at scan time; a sidecar changed on disk before saving fails the save with
  "A subtitle sidecar changed; reload it before converting." Reconcile after a rescan remaps staged
  changes by path and fingerprint (docs/app.md).

## Subtitle settings dialog

Fields: Codec, Language, Title, Default, Forced, CC, Hearing impaired, Original, Commentary.
- Codec lists all seven formats; each is enabled or disabled with its reason (below). Picking one stages
  a conversion (`embedded_target`): an embedded track is replaced in the remux; a sidecar is rewritten.
- An external (not imported) sidecar shows only Codec, Language, Forced, Hearing impaired: the rest have
  nowhere to live in a filename. CC and hearing impaired both write the `sdh` token.
- Language is picked from a searchable list (`common_language_choices`: languages with an ISO 639-1 code,
  stored as ISO 639-3, label `Name (code)`). Bibliographic codes map to terminology (`ger`→`deu`,
  `dut`→`nld`, `fre`→`fra`…); a `-suffix` region is kept.

## Format choice rules (`ToolCapabilities::disabled_reason`)

Checked in this order; the first that hits is the shown reason.
1. MOV Text as a sidecar target: "MOV Text is only available inside MP4/MOV".
2. VobSub → VobSub export of an embedded track needs seconv (ffmpeg cannot write `.sub`/`.idx`).
3. Image → other image (PGS ↔ VobSub): refused, "cross-image conversion is not safely supported".
4. Image → text (OCR): needs seconv and at least one Tesseract language.
5. Text → image: needs seconv.
6. Text → text: needs ffmpeg and its encoder for the target.
7. When the output is embedded: the container must take the target (table above), else "MP4 cannot embed SubRip / SRT".
The track's current format is always enabled unless it is being exported.

## Conversion paths (`edit::convert_subtitle`)

| From → to | How |
|---|---|
| same format, embedded | `ffmpeg -map 0:<i> -c:s copy` (VobSub instead: copy to `.mks`, then seconv) |
| same format, sidecar | file copy (plus `.idx` for VobSub) |
| text → text | `ffmpeg -c:s <encoder>` |
| anything involving an image format | embedded track first copied out to `<name>.source.mks`, then `seconv <in> <target> --output-folder: --output-filename: --overwrite` |
| image → text | seconv with `--ocr-engine:tesseract --ocr-language:<lang>` |
| text → image | seconv with `--resolution:<W>x<H>` of the primary video (1920×1080 if none) |
| image → MOV Text | OCR to `.ocr.srt`, then ffmpeg to `mov_text` |

Every output is re-probed: it must hold exactly one subtitle stream of the target codec, else
"Converted subtitle did not validate as <format>." A VobSub output without its `.idx` fails. All work happens
in the save's workspace; files reach the media directory only in the publish transaction with backup and
rollback (docs/editing.md). Each step emits a progress phase: extract, copy, convert, OCR (shows target and
language), update, validate, rewrite cues.

## OCR

- Runs whenever an image track (PGS, VobSub) gets a text target, embedded or exported.
- The language is chosen automatically, not by the user (`automatic_ocr_language`): the track's language
  tag if Tesseract has it exactly, else its base, else a two-letter→three-letter map (en, nl, de, fr, es,
  it, pt, ja, ko), else `eng`, else the first installed language. Re-chosen every time the change is stored.
- Tesseract languages come from `tesseract --list-langs` (minus `osd`), only when `tesseract --version` is
  4.0 or newer; older reads as "no languages", which disables OCR choices instead of producing garbage.

## Import (sidecar into the media)

- Staged per sidecar (`import_into_media`). Target format = the chosen Codec, or the sidecar's own.
- Save: the sidecar is copied or converted into the workspace, muxed in as a new stream with its language,
  flags, title and Default, and the sidecar files (incl. `.idx`) are deleted.
- A zero-byte sidecar with no staged cue insertions refuses import: "<name> has no cues yet, so it cannot go
  into the file. Add a cue, or move the track back out."
- Moving it back out clears Title, Original, Commentary and Default, and drops a Codec choice that is not
  valid as a sidecar (e.g. MOV Text).

## Export (embedded track out to a sidecar)

- Staging an export takes the track **out of the media** (`removes_from_media`) and clears its Default.
  There is no copy-out that keeps the embedded track.
- Target = the Codec already chosen if it can be a sidecar, else the first enabled choice; if none,
  "Cannot export <format>: <reason>."
- Name: `<stem>.<lang>[.forced][.sdh].<ext>` from the track's effective metadata (`und` if none).
- Duplicates (`resolve_export_duplicates`): if the name is free and only one export targets it, it is
  used as is. If several exports share a free name they become `.1`, `.2`, … If the name already exists,
  the existing file is renamed to `<name>.1.<ext>` and the exports take `.2`, `.3`, …; this fails if
  `.1` already exists. Names reserved by other publications in the same save are skipped.

## Sidecar rewrite (stays a sidecar)

- A sidecar whose Codec, language or flags change is rewritten under the name its new metadata gives
  (keeping its number unless converted) and the old file is removed. If that name is taken by another
  file or by another publication in the same save, it takes `.2`, `.3`, …
- Cue edits alone (from the subtitle edit page) keep the file's name and place; see docs/subtitle-edit.md.

## New subtitle tracks (`a` on the track list)

- Popup rows: Kind (Subtitles only), Format (SubRip only), Placement (`Embedded` default / `External`),
  Language (starts empty; the guess only positions the list). Creating without a language is refused:
  "Choose a language before creating the track."
- Refused before anything is written on a file that cannot host sidecars: "Reel can only add a subtitle
  track beside a video file."
- Writes a zero-byte `<stem>.<lang>.srt` immediately (first free of no number, `.1`…`.99`; else "There are
  already too many subtitle files for this one."), rescans synchronously, selects the row and opens the
  subtitle edit page on it. `Embedded` placement stages an import exactly as moving the row would.
- Leaving the page with nothing typed deletes the file again (`discard_empty_new_track`) unless a save is
  running or a cue is staged against it.

## Languages at save

Every subtitle track that survives the save (embedded and not deleted, and every sidecar) must have a real
language after staged changes: "Choose a language for subtitle track #3; Undetermined is not allowed." /
"Choose a language for x.srt; …". Empty and `und` count as undetermined.

## Tool detection

- Probed once per process (`ToolCapabilities::detect_cached`): `ffmpeg -encoders/-muxers/-filters/-decoders`,
  `seconv --help`, `tesseract --version` and `--list-langs`. Installing a tool needs a restart of `reel`.
- FFmpeg 8.1 is a hard startup floor (`requirements::check_ffmpeg_suite`); seconv and Tesseract are
  optional and only disable the choices that need them, with "requires seconv 5.1.0+ in PATH" /
  "requires Tesseract 4.0+ language data in PATH".
- seconv counts as present only if `--help` lists `--no-vobsub-isolate-colors`.
- Which formats the subtitle edit page can open (`preview_blocked`): SubRip and ASS always; WebVTT and
  MOV Text when ffmpeg can decode them; TTML, PGS, VobSub never. See docs/subtitle-edit.md.

## Decisions

- seconv is detected by a help flag, not `--version`: 5.1.0 reports 5.0.0, and 5.0.0 cannot read `.idx`
  ("Unable to determine subtitle format"). A newer build without the flag fails closed.
- Tesseract below 4.0 reports no languages: an unavailable choice is recoverable, a garbage OCR file is not.
- ASS is never transcoded on the way to the preview (`preview::extracted_format` keeps SubRip and ASS,
  turns the rest into SubRip): it would lose styles and positioning. User-chosen ASS → other conversions
  still go through ffmpeg.
- libass picks its reader by file extension, so staged files keep the format's extension (`CueSlot`) and the
  staged filename and the extraction `-c:s` come from one function (`extracted_format`).
- Cue editing is SubRip only, so new tracks are SubRip only: ASS timing anchors `\move`/`\fad`/karaoke tags.
  A new track can be converted afterwards in the settings dialog.
- `cue::collapse` folds only adjacent events with identical start, end and text; karaoke syllables differ per
  timing on purpose.
- A new track is a real zero-byte file from the start: staging keys on existing tracks
  (`SubtitleSource::{Embedded, Sidecar}`, fingerprints, track rows); a phantom track would need a third kind
  of source everywhere. Mistakes are undone by `discard_empty_new_track` instead.
- New tracks never default to `und`: the sidecar name needs a language and saves refuse `und`.
- An empty (zero-byte) sidecar cannot be imported: muxers refuse an empty subtitle stream. Only exactly zero
  bytes is refused; anything else is ffmpeg's call.
- Export always removes the embedded track; the same name collision renames the existing file to `.1`
  rather than leaving one unnumbered file among numbered ones.
- Cross-image conversion (PGS ↔ VobSub) is refused as not safely supported by the tools.
- Edited cues are applied before any conversion or import, so the converted or imported track carries the
  new words.
