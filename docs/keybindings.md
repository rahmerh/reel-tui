# Keybindings

Every key per page and popup, how keys are routed, and how the `?` keybindings popup works.
Code: `src/input.rs` (`handle_key`, the routing), `src/keybindings.rs` (the rows `?` shows, pure data),
`src/app.rs` (`App::key_context`, `show_keybindings`, `visible_keybindings`), `src/ui.rs`
(`render_keybindings_dialog`, `keybinding_line`), `src/main.rs` (paste events).

## Routing
- `handle_key` matches the open `Dialog` first (each dialog owns all keys), then `handle_layer_key` for the
  page: File list, Track list, Track information, subtitle edit page. An open search bar (file list, cue list)
  takes every key before the page does.
- Back keys everywhere: `Esc` and bare `q`. On the file list with nothing above it they quit; with a file
  filter in force they clear it first.
- `gg` and `z` chords: the second key must follow within 750 ms (`InputState`). Any other key cancels it.
- Shifted letters (`G`, `R`, `K`, `H`, `L`, `T`, `A`, `D`, `:`, `?`) accept modifiers `NONE` or `SHIFT`, since
  terminals differ on reporting Shift.
- Arrow keys duplicate `h`/`j`/`k`/`l` wherever those move a cursor or choice.
- Paste arrives as one `Event::Paste` (bracketed paste) and goes to the active text field (`App::paste_text`).
- Text fields share `handle_text_input_key`: Left/Right, Home/End (also `Ctrl-a`/`Ctrl-e`), Backspace/Delete,
  `Ctrl-w` word back, `Ctrl-u` to start; characters filtered by the field's own char class.
- Search bars (file list, cue list, language lists, the popup): typing filters; `Enter` keeps the filter and
  hands keys back; `Esc` drops it; Down/Up or `Ctrl-n`/`Ctrl-p` walk matches (`j`/`k` are letters there).

## The `?` popup
- `?` opens it only from a page with no dialog open and no playback running or decoding
  (`App::show_keybindings`); over a dialog it does nothing.
- The context (`KeyContext`) is captured when `?` is pressed, before the dialog is set, otherwise it would
  resolve to the popup itself. Title: `Keybindings · <context title>` (e.g. `Subtitle edit · timing a cue`).
- `KeyContext` = page or popup plus the sub-state that changes what keys mean: search bar active, which pane
  of the subtitle edit page holds the cursor, timing scope (off / cue / track), settings mode
  (editing, language search, language list, browsing, custom resolution).
- `App::key_context()` must mirror `handle_key`'s routing order exactly (dialogs in the same order, then the
  two search bars, then the layer); a list built from a context keys don't route to lies.
- Inside the popup: `j`/`k` scroll (or move the cursor when one exists), `Ctrl-d`/`Ctrl-u` ten rows,
  `gg`/`G` ends, `/` search (matches keys and description, case-insensitive, keeps section headings),
  `?` switches between this context and every key (`global_sections`: General, Track editing, Subtitle
  editing, Text), `K` opens a side panel with the highlighted row's longer explanation, `Esc`/`q` clear a
  search query first, then close.
- A cursor exists only while searching, filtered, or with the `K` panel open; otherwise the list is read-only.
- Cursor row uses `choice_style` (cyan fill), never `Modifier::REVERSED`: the e2e harness treats reversed
  cells as search hits and timing handles only.
- The grey footer `? all keys / ? this page    K explain` is the only control hint in the application
  (CLAUDE.md "No inline control help text").
- Each row is `key(keys, description, explanation)`: a one-line description and a paragraph for `K`; a test
  requires both non-empty. `KeyContext::ALL` must list every variant; `sections` matches exhaustively.

## File list
| Key | Does |
|---|---|
| `j`/`k`, `Ctrl-d`/`Ctrl-u`, `gg`/`G` | Move a row, ten rows, to the ends |
| `l` / `Enter` | Open the file's track list |
| `/` | Filter files |
| `za`(`zz`) / `zo` / `zc`, `zM` / `zR` | Toggle/open/close this sidecar fold; close/open every fold (file list only) |
| `r` / `R` | Unstage this file / every file (asks first) |
| `Ctrl-s` | Review and save staged edits (save dialog) |
| `q` / `Esc` | Quit |

## Track list
| Key | Does |
|---|---|
| `j`/`k`, `Ctrl-d`/`Ctrl-u`, `gg`/`G` | Move |
| `Enter` | Settings dialog for this track (container, video, audio or subtitle) |
| `i` | Track information page (`i` again or `Esc` closes it) |
| `h` / `l` | Step between subtitle columns when shown side by side; `h` at the left goes back to files |
| `Ctrl-j` / `Ctrl-k` | Move the track down/up within its type |
| `Ctrl-h` / `Ctrl-l` | Mark a subtitle for import or export |
| `d` | Mark/unmark the track for deletion |
| `a` | New subtitle track popup |
| `c` | Open the subtitle edit page for this subtitle track |
| `r` / `R` | Reset this field / unstage the whole file (asks; `R` also works on Track information) |
| `Ctrl-s` | Save dialog |
| `Esc` / `q` | Back to the file list |

## Subtitle edit page
Behaviour of each action: docs/subtitle-edit.md. Keys by pane and mode:

Cue list, timing off: `j`/`k`, `Ctrl-d`/`Ctrl-u`, `gg`/`G` move rows; `h`/`l` step between cues sharing one
row (overlap group); `i` edit the cue's text (SubRip only); `d` mark/unmark the cue for deletion; `t` time this
cue; `T` retime the whole track; `A` measure the offset automatically (modal, takes no keys until done).

Timing a cue (`t`; starts with the whole cue selected):
| Key | Does |
|---|---|
| `h` / `l` | Move the selected part 50 ms |
| `H` / `L` | Move it 500 ms (ten steps) |
| `Ctrl-h` / `Ctrl-l` | Select start / whole cue / end (stops at the ends, no wrap) |
| `D` | Type how long the cue is on screen (Cue length dialog) |
| `r` | Put this cue's timing back to the file's (words untouched) |
| `t` / `Esc` | Leave the timing mode |

Retiming the track (`T`): `h`/`l` every cue 50 ms, `H`/`L` 500 ms, `r` put the whole track back, `T`/`Esc` leave.
`t` and `T` replace each other (one `TimingScope` value), and the mode survives playback.

Timeline (`Ctrl-j` moves the cursor there, `Ctrl-k` back to the cue list):
| Key | Does |
|---|---|
| `h` / `l` | Cursor 0.5 s |
| `H` / `L` | Cursor 5 s |
| `Ctrl-h` / `Ctrl-l` | Cursor 50 ms (the cue nudge step, so the cursor can stand on any nudgeable timing) |
| `i` | Add a cue at the cursor |
| `p` | Play around the cursor |
`j`/`k`/`g`/`G`/Up/Down and `Ctrl-d`/`Ctrl-u` are swallowed in the timeline (it has no vertical axis).

Anywhere on the page: `p` play the cue (again stops it), `/` filter the cue list, `:` preview settings,
`Ctrl-s` save dialog, `?` this popup.

`Esc`/`q` peel one layer per press: stop a playback, clear a cue filter, leave the timing mode, then leave the
page (asking via "Leaving the page" when cue edits are unsaved). The timeline focus is not a layer.

## Dialogs on the subtitle edit page
- Cue editor (`i`): multi-line buffer; `Enter` new line, arrows/Home/End/`Ctrl-a`/`Ctrl-e` move,
  `Esc` closes keeping the typing (staged), `Ctrl-s` stages and opens the save dialog. `j`/`k` are text.
- Cue length (`D`): one field; `Enter` applies, `Esc` discards.
- Leaving the page: `h`/`l` choose Stay or Discard, `Enter` confirms, `Esc`/`q` stay.
- New subtitle track (`a` on the track list): `j`/`k` rows, `h`/`l` change a two-state row, `Enter` opens a
  list or presses a button, `/` searches the language list, `c`/`b` Create/Back from anywhere (not while
  searching), `gg`/`G`, `Esc`/`q` back out one level.

## Settings dialogs
- Container, audio, video, subtitle (`Enter` on the track list): `j`/`k` rows, `Enter` open a row's dropdown /
  take a value, `i` edit a text field (title, metadata; video: custom width/height), `r` reset this field to
  the file's value, `gg`/`G`, `K` explain the field, `Ctrl-s` save from the dialog, `Esc`/`q` back out one
  level. Editing a field: `Esc`/`Enter` finish. Language list: `/` search, `Enter` choose.
- Preview settings (`:`): `j`/`k` rows, `h`/`l` Yes/No on the two switches only, `Enter` opens a list and
  chooses, `r` reset one, `R` reset all (no confirmation: nothing staged), `gg`/`G`, `K` explain,
  `Esc`/`q` close and apply.

## Save, processing and prompts
- Save (`Ctrl-s`): `h`/`l` Start or Back, `j`/`k`/`Ctrl-d`/`Ctrl-u`/`gg`/`G` scroll the staged list, `Enter`
  confirm, `Esc`/`q` back out.
- Processing: `j`/`k`, `Ctrl-d`/`Ctrl-u` move through files; `Esc`/`q` asks to cancel (no immediate stop).
- Cancel processing: `h`/`l` Keep going or Cancel, `gg`/`G`, `Enter`, `Esc`/`q` keep processing.
- Reset: `h`/`l` Cancel or Reset, `Enter`, `Esc`/`q` keep the staged work.
- Changed on disk: `j`/`k`, `Enter`/`Space` acknowledge. No back key: deferring would leave edits pointing at
  tracks the file no longer has.
- Error: `Enter`/`Esc`/`q` dismiss. Automatic sync: no keys at all.

## Adding or changing a key
1. Arm in `handle_key`/`handle_layer_key` (`src/input.rs`); layer arms are order-sensitive (timeline swallow
   and subtitle-edit `h`/`l` sit ahead of the generic ones).
2. Row in `sections()` for every context where it is live, and in `global_sections()`.
3. New state that changes key meaning: new `KeyContext` field/variant, add to `ALL` and `title()`, and to
   `App::key_context()` in the same order as the routing.
4. No hint text anywhere else (dialogs, footers, status lines).

## Decisions
- Vim conventions: `j`/`k` rows, `h`/`l` left/right or change a horizontal choice, `gg`/`G` ends,
  `Ctrl-d`/`Ctrl-u` ten rows, `/` search, `i` insert/edit text, `d` mark for deletion, `r` reset one,
  `R` reset all, `K` explain (like vim's keyword lookup), `Esc`/`q` close, `:` preview settings (vim's
  `:set`). Popups use the same grammar.
- A new action on a page that already has a directional pair gets a modifier on that pair before a new
  letter: `Ctrl-j`/`Ctrl-k` (pane focus), `Ctrl-h`/`Ctrl-l` (fine step / grip). Symbol-row keys (`[ ] { }` for
  resizing cues) and position-chosen letters (`Ctrl-B`/`Ctrl-N`) were rejected.
- Choosing between things laid out left to right steps with the directional pair, not one cycling key: `t`,
  then `Ctrl-h`/`Ctrl-l` select start/whole/end, then `h`/`l` and `H`/`L` move it. This replaced a
  grow/shrink pair: "leave earlier" with the end selected is `h`, what earlier means everywhere on the page.
- Capitals are the bigger version of the lowercase: `H`/`L` ten steps, `T` track scale of `t`.
- `Alt-h`/`Alt-l` are deliberately unbound; do not give them a resize meaning back.
- `p` plays, not Space: a guard test asserts the help contains no Space binding.
- `c` opens the subtitle edit page, so cue text editing is `i`, not `c`.
- The popup lists only keys live in the current context: one flat list made every description a run-on
  sentence naming each mode.
- No dialog over a running playback (images bypass the cell buffer), so `?`, `i`, `D`, `:` are refused then;
  timing modes are modes, not dialogs, so they work during playback.
