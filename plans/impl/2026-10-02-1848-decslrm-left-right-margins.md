# Left/right margins: DECLRMM (mode 69) and DECSLRM

## Problem

The engine has top/bottom margins (DECSTBM) but no left/right margins. As a
result, nvim cannot scroll a window narrower than the terminal. For example,
an editor window beside a 30-column file tree is repainted cell by cell on
every scroll step.

With truecolor highlighting, a repaint of a wide window is larger than nvim's
64 KB output buffer. nvim flushes a full buffer in the middle of a redraw and
wraps each flush in its own synchronized-output pair (mode 2026). DanTerm
correctly presents the first, half-drawn frame. The user sees text vanish and
`{`/`}` pile up during fast touchpad scrolling. The screen settles when the
inertia stops.

Evidence and premises, read from the sources:

- A replay of the user's tape through `TerminalCore` shows a garbled screen
  only after frames cut at the 64 KB buffer limit. The engine applies every
  frame faithfully.
- The redraws that overflow come from the missing margins. The captured tape
  holds 7.9 MB of nvim output. It contains no DECSTBM and no IL, DL, SU or
  SD. Of 39,674 cursor positionings, all but 148 land at column 32 or
  further right, which is the editor window beside the tree. All 88
  synchronized frames cut at the buffer limit (65,4xx bytes each) are
  row-by-row repaints of that window.
- nvim scrolls a window with IL/DL inside a margin rectangle only if two
  things hold: the terminal reports mode 69 as recognized (DECRQM reply 1 or
  2), and it can set left/right margins (smglr). See nvim v0.12.4 `tui.c`
  lines 231-268 and 1468.
- DanTerm sets `TERM=xterm-256color`
  (`lib/TerminalPTY/Sources/TerminalPaneSession/TerminalPaneLaunch.swift:114`).
  For that terminal, nvim supplies smglr itself (`tui.c:2146`). The xterm
  terminfo entry also declares it. So a DECRQM answer for mode 69 is the only
  missing switch.
- xterm, ghostty, wezterm, vte, iTerm2 and libvterm implement left/right
  margins. kitty, alacritty and foot do not.

## Decision

Implement DECLRMM and DECSLRM fully, with xterm as the authority for
behavior. Where xterm and ghostty disagree, take xterm, except for the one
case named in I6.

The engine stores one scrolling rectangle, with top, bottom, left and right
edges. It replaces today's row-only scroll region. Every operation that the
margins limit reads that rectangle. A full-width region is the rectangle's
default value, not a separate code path that an operation can forget to
clip. This is the structure in which a missing horizontal clip cannot happen.

Behavioral scope:

- `CSI ? 69 h/l` sets and resets DECLRMM.
- `CSI Pl ; Pr s` is DECSLRM while mode 69 is set. While mode 69 is reset,
  a bare `CSI s` saves the cursor (SCOSC) and `CSI s` with parameters does
  nothing.
- These honor the rectangle: LF, IND, NEL, RI, SU, SD, IL, DL, printing
  with autowrap on every print path (the per-cluster path and each bulk run
  path), CR, CNL and CPL (which end with a CR, as in xterm), BS/CUB, HT,
  CUF, and origin mode (CUP, HPA, VPA, CPR and DECRC
  under DECOM).
- ICH and DCH honor only the left and right margins, on the cursor's row,
  as in xterm and ghostty. The top and bottom margins do not limit them.
  This changes today's behavior: today ICH and DCH do nothing on a row
  outside the scroll region.
- These ignore the rectangle, as in xterm and ghostty: ECH, EL and ED.
- DECRQM answers for mode 69, and DECRQSS answers for `s`. The same commit
  updates the two live contracts that deny this today:
  `docs/terminal-capabilities.md` (the DECRQSS settings list and its
  DECSLRM exclusion) and decision I5 in
  `docs/design/2026-08-06-swift-terminal-engine.md`.
- The terminal-state synchronization encoder reproduces mode 69 and the
  margins.

Rendering decision: a scroll that is narrower than the screen records damage
for every row it touches. Only full-width scrolls keep the existing row-shift
damage. Retained planner rows are whole rows, so a row shift cannot express
a rectangle move. The cost per scroll is at most one region of row
replanning, which is less than what nvim's full repaint costs today.

## Invariants

- **I1 One rectangle.** While mode 69 is reset, the left and right margins
  are the screen edges. Reset of mode 69, DECSTR, RIS, DECALN and a resize
  all restore full-width margins. DECSTR and RIS also reset mode 69. DECALN
  leaves it set. Mode 69 off does not move the cursor, and
  turning it on again does not bring back earlier margins. DECSC does not
  save the margins. Alternate-screen switches do not change them.
- **I2 DECSLRM parse.** A left of 0 means 1. A right of 0, a right that is
  omitted, or a right past the screen edge means the screen edge. If left is
  not less than right, the sequence does nothing: the margins and the cursor
  stay. A valid DECSLRM homes the cursor, relative to the origin when DECOM
  is set.
- **I3 Cells outside the edited area never change.** A scroll, IL or DL
  changes only cells inside the rectangle. ICH and DCH change only cells on
  the cursor's row between the left and right margins. One exception: when
  an operation cuts a wide character at the edge of its area, the half
  outside the area becomes blank with the half inside (I5), as xterm's
  `CopyCells` does. No other outside cell changes.
- **I4 Cursor outside the margins.** IL, DL, ICH and DCH do nothing when the
  cursor column is outside the left/right margins. IL and DL also do
  nothing when the cursor row is outside the top/bottom margins; ICH and
  DCH act on any row. When IL and DL act, they
  move the cursor to the left margin. That matches xterm and ghostty.
  Without margins it means column 1, which changes today's behavior: today
  IL and DL leave the column alone. LF/IND at the bottom
  margin and RI at the top margin scroll only when the cursor column is
  inside the margins. SU and SD scroll the rectangle wherever the cursor is.
- **I5 Cell content survives a move.** A rectangle move keeps every cell's
  scalars, multi-scalar grapheme clusters included, and its style and
  hyperlink. A wide character cut by a margin edge becomes blank cells. It
  never becomes half of a pair.
- **I6 Logical lines.** An autowrap marks its row soft-wrapped only when the
  rectangle spans the full width. Any other wrap moves the cursor to the left
  margin of the next row and marks nothing. A scroll narrower than the
  screen keeps the rows' wrap marks. Reason: the mark tells reflow, copy and
  history that the row's text continues at column 1 of the next row. That is
  true only when the wrap goes from the screen edge to column 1. Ghostty
  also marks a wrap at the screen edge when the left margin is past column
  1. In that case columns 1 to L-1 of the next row would join text that
  isn't part of the line, so we do not copy it.
- **I7 Scrollback.** A row goes to scrollback only from a scroll whose
  rectangle starts at the top row and spans the full width, as today. A
  scroll narrower than the screen never adds to history.
- **I8 Presentation.** After any rectangle operation, the presented frame
  equals a frame planned from scratch. Selection, search and links over the
  changed rows stay consistent with the grid.
- **I9 Reports.** DECRQM for mode 69 answers set (1) or reset (2). DECRQSS
  for `s` answers `DCS 1 $ r Pl;Pr s ST`, as xterm does whatever the state
  of mode 69. A reset mode 69 reports full width.
- **I10 Synchronization.** Replaying the encoder's output into a new
  terminal gives the same grid, the same mode 69 state, the same margins,
  the same live cursor, and the same saved cursor. The margins come into
  effect after the grid paint, so no painted row wraps at a margin. No
  replayed cursor state is clamped or clipped by the margins: this covers a
  saved cursor that lies outside the current rectangle because it was saved
  before the margins narrowed, the pending wrap, and the cursor row.
- **I11 All or nothing.** Mode 69 is recognized only in the commit where
  every operation in scope honors the rectangle. Before that commit, setting
  mode 69 does nothing and DECRQM answers 0. Reason: programs that trust the
  xterm-256color `smglr` capability do not ask DECRQM, so a half-honored
  rectangle would corrupt their screens.

## Proof obligations

- **PO1 (I1, I2, I4, I9).** Port the libvterm margin cases that the manifest
  now marks `out-of-scope` where libvterm agrees with xterm: scroll,
  IL/DL/ICH/DCH with margins and outside them, DECRQSS on DECSLRM, and
  invalid DECSLRM. Mark each case where libvterm departs from xterm as a
  divergence, with its reason. Those departures are: DECSLRM stored while
  mode 69 is off, an invalid DECSLRM that resets and homes, LF/RI that
  ignore the cursor column, and print, CR, BS and HT that ignore the
  margins. Adapt the wezterm margin tests the same way.
- **PO2 (I1-I4, I6).** Cover the cursor, print and reset claims that the
  libvterm corpus does not. Use the ghostty `Terminal.zig` margin tests as
  the case source, adjusted to xterm where they disagree. ICH and DCH on a
  row outside the top/bottom margins edit that row up to the right margin,
  while IL and DL there do nothing; any existing test that pins the old row
  guard on ICH/DCH changes to this. CR, CNL and CPL land on the left margin
  when the cursor starts at or right of it, or when DECOM is set. With
  DECOM reset, a start left of the left margin lands on column 1, as in
  xterm's `CarriageReturn`. The autowrap proof
  must reach every print path, including a long ASCII run that crosses the
  right margin.
- **PO3 (I3, I5).** A rectangle scroll and an ICH/DCH over a row that holds
  a multi-scalar cluster, and a wide character across each margin edge,
  keep the clusters and leave no half pair. Both halves of each cut wide
  character become blank, and every other cell outside the area is
  unchanged.
- **PO4 (I7).** A scroll at the top row that is narrower than the screen
  adds nothing to history. A full-width scroll still adds to history, as the
  existing retention tests show.
- **PO5 (I8).** Run a rectangle scroll with and without a selection
  active. In both cases the retained frame equals a frame planned from
  scratch.
- **PO6 (I10).** Extend the synchronization round-trip tests with mode 69
  set, margins narrower than the screen, origin mode on, a pending wrap, and
  a saved cursor. One case saves the cursor with full-width margins, narrows
  the margins so the saved column is outside them, round-trips, then resets
  the margins and restores the cursor on both terminals: the cursors match.
- **PO7 (acceptance, manual).** In a launched slot, run nvim with a
  30-column left split and scroll the right window quickly. The pane tape
  shows `CSI ? 69 h`, DECSLRM, and IL/DL. In one session, run a baseline
  build and the candidate build with the same file, geometry, nvim config
  and a matched scroll input. Report the scroll-event count of each run
  next to its bytes per scroll step and its count of synchronized frames
  cut at the buffer limit. Both measures drop sharply in the candidate at
  matched scroll counts. The captured tape stays as incident evidence, not
  as the baseline. A very
  fast scroll can still send a redraw over 64 KB (see Non-goals), so the
  claim this plan proves is that cut frames drop, not that they never
  happen.
- **PO8 (no throughput regression without margins).** Programs that never
  set margins must not get slower. After the rectangle refactor, and again
  after the margins feature, `just benchmark-confirm` against the revision
  before the refactor reports no workload as `slower`. Record the verdicts
  in each commit message. An `inconclusive` verdict is reported as such,
  not as a pass. A `slower` verdict blocks the commit until it is fixed or
  the user accepts it.

## Non-goals

- **DECIC and DECDC** (`CSI ' }`, `CSI ' ~`). They are separate VT420
  editing functions. No known program DanTerm hosts uses them, and ghostty
  does not implement them either.
- **Full-width redraws over 64 KB.** A full-screen nvim window, a jump, or a
  resize can still split a synchronized frame. Only nvim can fix that: it
  should not end a synchronized update on a buffer-full flush. That is a
  separate nvim issue or PR, and this plan does not replace it.
- Rectangle editing (DECCRA, DECFRA, DECERA, DECSERA).

## Accepted risks

- **AR1** A rectangle scroll replans every row it touches. Rejected
  alternative: a rectangle-shaped shift in the damage set. Retained planner
  rows are whole rows, so a column-limited shift would need segment
  translation in the planner. Revisit only if a measurement shows rectangle
  scrolls in a profile.

## Rejected ideas

- **libvterm's margin model.** In libvterm, margins are stored while mode 69
  is off and come back when it is turned on. Every other reference resets
  them, and nvim resets them explicitly.
- **A separate code path for left/right margins next to the row-only
  region.** Each operation would then need to remember the horizontal clip.
  The single rectangle (Decision) removes that failure mode.

## Implementation discretion

- How the rectangle move copies cells between rows. The full-width scroll
  keeps the existing row rotation and row move.

## Commit progress

- [x] 1. fix(terminal): IL/DL move the cursor to column 1 and ICH/DCH ignore the scroll region's rows, as in xterm
- [x] 2. refactor(terminal): replace the row-only scroll region with a full-width scrolling rectangle
- [x] 3. feat(terminal): left/right margins (DECLRMM mode 69, DECSLRM) with reports, row damage, and state sync
- [x] 4. fix(terminal): state sync latches a saved pending wrap under the margins it was saved with
- [x] 5. fix(terminal): a narrow scroll that reaches the last column keeps the moved cell on a wide-wrapped row
- [x] 6. fix(terminal): an inactive screen never holds a pending wrap, so state sync cannot trip its precondition
- [x] 7. fix(terminal): a row is marked soft-wrapped only when the wrap happens at the last screen column
- [x] 8. fix(terminal): state sync replays a saved pending wrap without needing the cell that reached the margin
- [x] 9. fix(terminal): CBT under origin mode stops at the left margin, as in xterm
- [x] 10. fix(terminal): DECRC under origin mode no longer clamps to the top and left margins, as in xterm
- [x] 11. fix(terminal): a resize that moves the cursor to another row clears its pending wrap
- [x] 12. fix(terminal): state sync sends every hyperlink change through the writer, so the pen cannot leak into the alternate paint
- [x] 13. fix(terminal): a primary height shrink that pushes the cursor's row into scrollback clears its pending wrap
- [x] 14. fix(terminal): the pending wrap belongs to the terminal and survives a screen switch, as in xterm
- [x] 15. fix(terminal): a resize that parks the cursor on row 0 because its row left clears its pending wrap
- [x] 16. fix(terminal): state sync keeps the wrap claim of a soft-wrapped row that stops short of the margin
- [x] 17. fix(terminal): state sync keeps a spacer head that ends a soft-wrapped row before a wide character
- [x] 18. test(terminal): pin that state sync keeps the cell geometry after a wide glyph prints over a wide-wrap spacer
- [x] 19. fix(terminal): a resize never stores a wide tail or spacer head without its wide head
- [x] 20. docs(terminal): document the private OSC 133;S state-sync keys
- [x] 21. test(terminal): run PO7, the nvim left-split acceptance check, in a launch slot
- [x] 22. fix(terminal): state sync wraps into the next row with a neutral pen, so a scroll fills no background
- [x] 23. fix(terminal): state sync erases the row a deferred wide head opens in the default pen
- [x] 24. fix(terminal): both history pull-backs leave the open tail's pending margin as admission does
- [x] 25. test(terminal): rerun PO7's cut-frame half with an isolated copy of the user's nvim config
- [x] 26. fix(terminal): a display erase that ends history's open line measures its last row as admission measures a hard-ended row
- [ ] 27. perf(terminal): run the deferred PO8 benchmark for entries 2-11 against e381391b and record the verdicts. Measure 8a538a4a, 93894c07, and the final HEAD after entry 11, each against e381391b.

## Implementation notes

- Commit 1: the libvterm `edit-lines.json` fixture pinned the old keep-column
  IL/DL cursor. libvterm keeps the column (its own TODO notes ECMA-48 line
  home), so its two IL expectations now read column 1 and the manifest's `IL`
  row moves from `adopted` to `adapted`. xterm's `references/xterm/util.c#InsertLine`
  and `#DeleteLine` set the cursor to the left margin, as I4 says.
- The user deferred PO8's benchmark for entries 2 and 3 to entry 4, because the
  machine was not idle. Entry 4 is the only entry that may run it, and only
  after the user confirms the machine is idle.
- Commit 2: the rectangle lives in `TerminalScrollingRectangle.swift`. Beyond
  the vertical reads, the reads that are plain substitutions at full width
  already go through its columns: the ICH/DCH right edge and column guard, the
  IL/DL column guard and left-margin cursor, and the full-width test for
  history. The column-limited row move, print, and cursor clipping stay in
  entry 3, where margins narrower than the screen can test them.
- Commit 3: a review of commit 2 asked for the rectangle to be valid by
  construction. Its edges are now read-only outside the type, and
  `setRows`, `setColumns`, and `resetColumns` check every change against the
  screen size, so a stored rectangle is never empty and never past the edge.
- Commit 3: HT and CHT cap at the right margin even for a cursor already past
  it, which moves that cursor left. That is xterm's `TabToNextStop`; ghostty
  leaves the cursor in place. The plan takes xterm.
- Commit 3: a wide character that does not fit before a wrap edge narrower
  than the screen leaves the cell it could not fill alone, as xterm's
  `dotext` does. At full width the derived wrap spacer stays as before.
- Commit 3: ICH, DCH, insert-mode printing, and rectangle moves first blank
  both halves of a wide pair that straddles either edge of the area
  (`Terminal.swift#cutWidePairs`). The old after-move repair alone could pair
  a moved head with a tail outside the area that it does not own.
- Commit 3: the state-sync encoder replays a saved cursor that lies outside
  the column margins before it sets them, and one inside them after, so DECOM
  addressing never clamps the first and a pending wrap at the right margin
  latches for the second.
- Commit 3: OSC 133 prompt-head reclaim deletes whole rows, so it now runs only
  while the rectangle spans the full width.
- Commit 3: the libvterm and wezterm margin cases are ported as Swift tests in
  `TerminalLeftRightMarginTests`, checked against a cell model on libvterm's
  80x25 screen, not as JSON fixtures. The manifest marks them `adapted`.
- Commit 4: the encoder replays each saved slot under a rectangle of its own,
  before it sets the source's margins. The rectangle starts at the top-left
  corner, so DECOM addressing is absolute and clamps nothing, and it ends at
  the slot's column when the slot holds a pending wrap. This replaces the
  commit 3 rule (replay a slot outside the margins before them, one inside
  after). The same structure fixed a finding the review listed as out of
  scope: a retained alternate screen's saved cursor under DECOM with a top
  margin came back one row too high, because the encoder addressed it
  relative to the source's top margin before the replica had one.
- Commit 4: the live cursor had the same bug. Resetting mode 69 keeps a
  pending wrap latched at the old right margin, and the replica could not
  latch it under full width. The encoder now latches it under its own
  margins and resets them with mode 69, which moves nothing. Only a
  full-width rectangle can need this, because narrowing the margins homes
  the cursor.
- Commit 5: a rectangle move that reaches the screen's last column is that
  cell's last writer. A moved cell sets the row's margin provenance to
  `.content`, as a print does, and a vacated blank sets `.erase`, as EL does.
  So a wide-wrap row no longer re-derives a moved cell as a spacer, and a row
  whose last cell the move blanked no longer joins the next row in history.
- Commit 6: the new seeded test in `TerminalStateSynchronizationTests` found
  three more state-sync crashes and one divergence besides entry 6. They are
  FU3 (upgraded: it crashes), FU5 and FU6. The test leaves out the inputs
  that reach them: it never resets mode 69, and it sends no DECSC, line feed,
  or wide glyph. It enters the alternate screen only from the primary. Its
  prints are mostly single characters, so pending wraps are common. Without
  the entry 6 fix it fails on that precondition; with the fix it passes.
- After commit 6, FU3 and FU5 became checklist entries 7 and 8, because both
  crash the app on reconnect. Their probes now live in `### Review findings`.
- Commit 7: the wrap mark now also needs the cursor at the last screen column.
  The column records where the pending wrap was latched, while the margins at
  wrap time may have reset since. The seeded test now resets mode 69 too. It
  fails on the soft-wrap precondition without this fix and passes with it.
- Commit 8: the encoder replays each screen's saved slot before it paints that
  screen's rows. A placeholder space latches the slot's pending wrap. DECSC
  takes the slot, and ECH erases the placeholder. The paint then lays the
  real cells over it. So a saved slot needs no backing cell, and the
  precondition now guards only the live cursor. There it is a real invariant:
  every operation that changes the cell under a live pending wrap also clears
  the wrap (probed: EL, ED, ECH, ICH, DCH, SU, SD, IND, RI). A round-trip test
  then showed one more gap. The row state did not carry erase provenance on a
  hard-wrapped row. A restored saved wrap over that erased cell marks a claim
  the erase already withdrew, so the replica must know the provenance too.
  The row state now has a `hard-erased` value. The seeded test now also sends
  DECSC, DECRC, line feeds and ED. It fails on the old precondition without
  this fix and passes with it.
- After commit 8, FU2 and FU4 became checklist entries 9 and 10, so the
  benchmark moved to entry 11 and measures the HEAD after entry 10. Their
  text now lives in `### Review findings`.
- Commit 9: xterm's `TabToPrevStop` clamps each CBT step to `ScrnLeftMargin`
  only when DECOM is set. `ScrnLeftMargin` is column 0 while mode 69 is
  reset. So DanTerm's CBT floor is the DECOM origin column, which already
  falls back to 0. Without DECOM, CBT still passes the left margin. Like
  HT, the floor also applies to a cursor outside the margin, so such a
  cursor moves right onto it.
- Commit 10: xterm's rule is not a plain screen clamp. `CursorRestoreFlags`
  subtracts the margin origin, and `CursorSet` under DECOM adds it back, then
  clamps the absolute position to 0 below and to the bottom and right margins
  above. So under DECOM a slot above or left of the margins keeps its place,
  and one below or right of them still clamps to the margin. Entry 10's
  subject now says so; it read "clamps to the screen, not the margins". The
  row clamp follows the same rule, so this commit fixes it too. State sync
  never sends DECRC: it rebuilds each slot with CUP and DECSC under its own
  margins, so the round trip does not depend on this clamp.
- After commit 9, a review of commits 6-8 added entry 11 (a resize crash),
  FU7, and one out-of-scope finding. The benchmark moved to entry 12 and
  measures the HEAD after entry 11.
- Commit 11: `Terminal.swift#clampScreenCursorState` keeps a pending wrap
  only when the clamp leaves the position on the same row and on the last
  column. It serves both screens and both the live cursor and the saved
  slot. The primary screen's reflow places the cursor with its content
  first, so the clamp moves a row only when the cell under the wrap is gone.
  The fix works within the current per-screen pending-wrap model. It does
  not depend on the open ownership question in `## Out of scope findings`.
- After commit 11, FU7 became entry 12. The benchmark moved to entry 13
  and still measures the HEAD after entry 11.
- Commit 12: the ideal fix routes every OSC 8 through the writer's tracked
  setter, so its record of the current link is the replica's pen by
  construction. The encoder's raw `hyperlinkSequence` is gone. Resetting
  the record before the alternate paint was rejected: it would leave the
  record wrong between that reset and the raw write. The pen is shared by
  both screens, and only RIS resets it; the stream sends RIS first, while
  the record is nil. One golden stream in `TerminalViewportRotationTests`
  lost a redundant `OSC 8 ;;` that the old raw write sent. Style is not
  changed: its raw writes stay, and `appendRows` forgets the style record
  before each paint, so they cannot leak.
- After commit 12, the user decided that the pending wrap belongs to the
  terminal, as in xterm. That out-of-scope finding became entry 14 (first
  added as 13). A review of 04de7cc6 then added entries 13 and 15. The
  benchmark is now entry 16. It still measures the HEAD after entry 11.
- Commit 13: the review's preferred fix, handing the clamp the row from
  before `resizePrimaryScreen`, would be wrong. `resizeHeight` moves the
  cursor's row index for valid reasons: displacement moves it up with its
  row, and a pull from history moves it down. A pre-resize row compare
  would drop wraps whose cell is still under them. The only move off the
  content row is the off-screen branch of `displaced(_:)`. So the fix uses
  the review's alternative: `resizeHeight` clears the wrap of the live
  cursor and of the saved slot whose row leaves for history. Entry 14 only
  renames the live flag there. `TerminalResizeTests.heightShrinkClampsDisplacedCursor`
  pinned the old behavior (a wrap kept on another row's cell); it now
  expects the wrap cleared.
- Commit 14: xterm keeps the wrap across every switch except where
  `references/xterm/util.c#ClearScreen` runs (it calls `ResetWrap`): on 1049
  entry and on 1047 exit (`charproc.c`, the `srm_OPT_ALTBUF*` cases). 1049
  exit restores the slot's flag. So `Terminal.swift#clearLiveScreen` clears
  the wrap, and the switch itself keeps it. A 1047 reset on the primary does
  nothing in xterm, so it now keeps the wrap too; one alternate-screen test
  pinned the old clear and now expects the wrap.
- Commit 14: `withPrimaryScreenInstalled` holds the live wrap aside while it
  installs an inactive primary, so the primary's resize clears cannot reach
  the live alternate's wrap. `clampScreenCursorState` and
  `resizeAlternateState` say whether the cursor kept its place, and the
  caller clears the live flag only for the live screen.
- Commit 14: the entry 14 design missed one consequence. The encoder latched
  the live wrap by reprinting the cell under it, and its precondition said
  that cell reached the margin. A wrap that crossed a switch sits over any
  cell, often a blank, so the precondition fired, and a reprint of a blank
  would turn padding into a space. The encoder now states the wrap with a
  private key, `OSC 133;S;pending-wrap=1`, like the row-state keys. The
  replica takes it only at a print right edge, so a program that sends it
  cannot latch a wrap mid-row. `appendPendingWrap` and its precondition are
  gone.
- Commit 14: a wrap from a blank cell gives a soft-wrapped row whose painted
  cells stop short of the margin. The writer used to reach the next row only
  through the replica's autowrap, so it rejected that row with the
  precondition "a projected soft-wrapped row must reach its margin". The row
  state already carries the wrap claim, so such a row now reaches the next
  row by CR LF. The exit test that pinned the precondition is now a
  round-trip test. With the precondition gone, both entry 16 repros no
  longer crash, and the first round-trips (probed). Entry 16 still has to
  decide whether that source state is right and pin it with tests.
- Commit 15: `Terminal.swift#parked` is the one off-screen policy for both
  resize legs, the live cursor and the slot: a position whose row stayed
  follows it with its wrap, and one whose row left parks on row 0 with its
  column and no wrap. Entry 14's live-screen rule holds because the live
  flag is held aside while an inactive primary is installed. The test uses
  `abcd` in place of the review's `abあc`: with the wide character the
  round trip also diverges in a history row, which is FU8 and also fails at
  HEAD before this commit.
- Commit 16: the source state of both entry 16 repros is right, so the
  terminal does not change. The refold keeps a parked cursor's distance from
  its line head as folded blanks (the audit's REFLOW-1, pinned by
  `TerminalResizeTests.trailingPaddingAnchorKeepsItsDistance`). So the first
  repro ends the distance at the new margin, a pending wrap on row 0, and the
  second opens a row for the cursor under a soft-wrapped row of padding. That
  claim is right: the cursor row continues the line, and widening absorbs
  it. xterm does not reflow, and ghostty clamps such a cursor into the last
  column (`references/ghostty/src/terminal/PageList.zig#reflowRow`), which
  loses the distance. Both repros already round-tripped after commit 14.
- Commit 16: the fault was in the state-sync writer, as the review of
  dcb43e34 found (cases 32, 612, and 662 below). Commit 14 reached the row
  after a short soft-wrapped row with CR LF, but an LF at the bottom margin
  severs the claim of the row it leaves. A row that opens with padding after
  an autowrap printed nothing, so its row state landed on the row before and
  the row was lost. And a row whose wide head the row before had deferred
  never counted as latched. The writer now reaches every next row of a
  soft-wrapped row by a print: a row that stops short of the margin latches
  the wrap with CHA and the `pending-wrap` key, and a row that opens without
  a print gets a blank placeholder that ECH hands back. So all three review
  cases and both entry 16 repros round-trip. Entry 16's subject now names
  this writer fix in place of the soft-wrap invariant.
- Commit 16: the review's "cursor row loses a spacer" probe (3x4, `ああ`,
  `CSI H`) shows FU8's symptom: a spacer head on the cursor's row arrives as
  padding. It is merged into FU8.
- After commit 16, the coordinator promoted FU8, FU6, FU9, FU10, and FU1 to
  entries 17-21, in that order. The benchmark moved to entry 22 and keeps
  its text.
- Commit 17: both FU8 probes share one cause. A row that wraps before a
  wide character stores padding at its margin with `.wideWrap` provenance,
  and the projection derives the spacer head from that provenance. The
  row-state key said only `soft`, which the replica reads as `.content`.
  The paint left the right provenance, because the deferred wide head
  reprints after the row state, but the encoder sends the cursor row's
  state last, and that cleared it. So the spacer showed only when the
  cursor sat on that row. The `wrap=` value now covers every pair of claim
  and provenance: `wide` and `hard-wide` join the four old values. A hard
  row keeps `.wideWrap` only until something reclaims its wrap, but the
  key is total, so no pair can be lost.
- Commit 18 is test-only, so it is retitled from `fix` to `test`. FU6 had
  FU8's cause: its probe leaves the cursor on the row whose margin holds the
  wide-wrap spacer, and the cursor row's state, sent last, dropped the
  `.wideWrap` provenance. Commit 17's `wrap=wide` fixed it. The new test
  fails when that value is mapped back to `soft` and passes at HEAD
  (probed).
- Commit 19: the bad state came from `LogicalLineStore.swift#truncateTail`,
  which moves history rows into the live grid. (Correction from the review
  of 3c3b3125: this note and that commit's body called it the one such
  path. The width change's `pullBackOpenTailRemainder` is the other.) It
  handed rows
  back as history paints them. Only the last row got the live form, a blank
  margin under `.wideWrap`. Every earlier row that wrapped before a wide
  head kept the derived `.spacerHead` as a stored cell with `.content`
  provenance. A later shrink admitted that cell ahead of its wide head. In
  FU9, the 3x6 growth pulls row 3 back that way, and the shrink to one row
  admits it. `truncateTail` now hands back every row in the live form, so
  admission's existing `.wideWrap` rule drops the blank. The assertion is
  unchanged. `TerminalLogicalLineStoreTests.truncatingTheTailHandsBackTheDerivedSpacers`
  pinned the painted form. It now expects the live form and still checks
  that the fold runs before the cut.
- Commit 20: the keys live in `docs/terminal-capabilities.md`, under OSC
  133, because that doc is the contract for what the parser accepts, and
  any program can send them. The section lists every `S` key, not only
  `wrap`, `mark`, and `pending-wrap`, so the list is complete.
- Commit 21, PO7 verdict: **the bytes claim passes, and the cut-frame claim
  is inconclusive in this setup.**
  - Method. The baseline is 4aa78095, the parent of e381391b, built in its
    own worktree. The candidate is 688b52bd. Each build ran in its own launch
    slot, at the same time, with the same input. Each pane was pinned with
    `pane resize`. Both ran nvim v0.12.4 as
    `nvim --clean -n -S init.lua charproc.c`. The file is a copy of
    `references/xterm/charproc.c`. `init.lua` sets `termguicolors`,
    `mouse=a` and `number`, starts treesitter, opens a 30-column
    `topleft vnew` with a 200-line listing, and focuses the right window.
    Each run started from `1000Gzt` and sent 60 SGR wheel-down events
    (`CSI < 65;100;20 M`) through `pane input`. A followed raw `pane tape`
    from `--from-now` recorded each run. The counts below cover the feed
    bytes after the first wheel event. A frame is the bytes from
    `CSI ? 2026 h` to `CSI ? 2026 l`. A frame of 63 KiB or more counts as
    cut at the buffer limit. Both builds ended on line 1180 in every run.
  - Pacing. "Paced" sends one event per `pane input` call. "Burst" sends 5
    events per call, 12 calls. "Batch" sends all 60 events in one call, so
    nvim reads them all before it redraws.

    | Grid | Pacing | Events | Bytes/step, base -> cand | Cut frames, base -> cand | Largest frame, base -> cand |
    |---|---|---|---|---|---|
    | 160x48 | paced | 60 | 13,012 -> 1,024 | 0 -> 0 | 16,517 -> 2,210 |
    | 160x48 | burst | 60 | 3,324 -> 1,005 | 0 -> 0 | 18,420 -> 5,902 |
    | 240x70 | burst | 60 | 4,534 -> 1,002 | 0 -> 0 | 24,726 -> 6,058 |
    | 160x48 | batch | 60 | 1,106 -> 1,001 | 1 -> 0 | 65,425 -> 60,064 |
    | 240x70 | batch | 60 | 1,233 -> 998 | 1 -> 0 | 65,429 -> 59,869 |

  - The tape. The candidate's tape shows `CSI ? 69 h`, `CSI 32;240 s`, one
    `CSI 3 M` per wheel-down step, `CSI 1;240 s`, and `CSI ? 69 l`. A
    wheel-up step shows `CSI 3 L`. The baseline's tape has no mode 69, no
    DECSLRM, and no IL or DL.
  - Bytes. When nvim redraws after each event or each small burst, bytes
    per step drop by 3.3x to 12.7x. The candidate stays near 1 KB per step
    at both grids. The baseline grows with the window's area.
  - Cut frames. Only the batch runs reached the 64 KB limit in the
    baseline: one cut frame each. The candidate cut none, but its single
    frame came within about 5 KB of the limit. nvim scrolls once per event
    even when the 180 scrolled lines exceed the window's height, so bytes
    per step barely drop in the batch runs. A batch of about 65 events or
    more would cut a candidate frame too. In paced and burst runs, the
    baseline's redraws stayed between 13 and 25 KB, well below the limit.
    So this setup does not reproduce the incident's 88 cut frames, whose
    row-by-row repaints each filled the 64 KB buffer. The incident's nvim
    config and window size were not available. A guess, not checked: its
    highlighting emits more bytes per cell. FU11 reruns the cut-frame half
    under that config.
- After commit 21, a review of 223e3fee and 3fbae017 added entry 22. The
  benchmark moved to entry 23 and keeps its text.
- Commit 22: every wrap into the next row of a soft-wrapped line is now the
  blank placeholder in the default pen (` \b CSI X`), not only a row that
  opens without a print. A row that reaches the margin by its own last print
  latches there and leaves the wrap to that placeholder. The deferred wide
  head is the one print that still wraps in its own pen, because only a wide
  character that does not fit makes the replica's wide wrap. A test with a
  colored wide head after `ab` on 3x1 round-trips, so it is pinned, not
  changed. Correction (from the review of 5e3dce4e): that case passed only
  because the source scrolled blue too. The deferred head's wrap can fill
  the row it opens in the head's pen, and entry 23 fixes that. Commit
  5e3dce4e's body says the case round-trips, which is true only of that
  input.
- Commit 22: the `wrap=wide` gate was small, so it is folded in, not logged
  as a follow-up. `wide` and `hard-wide` apply only when the cursor row's
  margin cell is padding, which is what a wide wrap leaves. The replica's
  own paint always leaves padding there, so state sync is unaffected.
- Commit 22 corrects commit 3fbae017's body. It said the cursor row's final
  row state also restores the mark and claim after the saved-cursor replay.
  The reviewer removed that final state and fuzzed it: mark divergences
  went from 0 to 3538, and wrap divergences did not change. The saved-cursor
  replay runs before the paint, so it has nothing to undo. The final state
  is needed only to undo the mark that the `appendSemanticState` replay
  (`133;P` and its kin) stamps. The encoder comment and the capability doc
  now say so.
- After commit 22, two reviews added entries 23-25 and promoted FU11 to
  entry 25. The benchmark is now entry 26 and keeps its text.
- Commit 23: right after the deferred wide head, the writer erases the rest
  of the row the head opens (`CSI <columns-2> X`) in the default pen, with
  no condition. So the paint never trusts what a scroll during the paint
  leaves there, background or foreground. The row's own state comes after
  its paint, so the erase's provenance does not survive. The two cases from
  the entry 19 review's O1 already pass at HEAD; they are pinned in the
  same test, so O1 is closed either way. The reviewer's fuzz harness was
  not rerun: it lives in the scratchpad, outside the tree.
- Commit 24: both pull-backs now end with one step,
  `LogicalLineStore.swift#leaveAdmissionFormAfterPullBack`. It clears the
  pending margin, then sets it to the wide head's style when the row the
  cut leaves at the open tail's end deferred that head. That is the form
  admission leaves. The pending margin stays stored, not derived from the
  fold. Admission keeps the blank's own style, which the fold cannot know,
  so deriving it would lose a colored blank. Each caller passes the
  deferral its own fold already found. A first version walked the record
  again, and the tail-pull work tests in `TerminalLogicalLineStoreTests`
  caught the extra walk. So `truncateTail` now locates the row above the
  cut and advances from it, which costs the same fold, and `lastRowRange`
  reports whether the row above the last one deferred a head.
  `truncateTail` lost its branch that completed a short last row from the
  live follower. It only patched a short row with no pending margin, the
  form that cannot exist now. The store test that expects a blank margin is
  renamed `truncatingTheTailKeepsTheWideWrapMargin` (m2). The reviewer's
  fuzz, rerun at its default seed: 0 sync and 0 resize-text differences,
  and 32 post-sync differences (6 without SGR), matching the reviewer's
  patched run. The entry 23 review's c17 case 3291 still diverges; it is
  logged under `## Out of scope findings`.
- Commit 25, PO7 cut-frame rerun verdict: **bytes per step drop about 21x.
  Cut frames do not drop sharply. Without coalescing, neither build cut a
  frame. When nvim coalesces the 60 events, the count goes from 2 to 1.**
  - Method. Same as commit 21, with these changes. The baseline is
    e381391b, built in its own scratchpad worktree. The candidate is
    883e8e99. The config is a read-only copy of `~/.config/nvim`, with its
    plugins, tokyonight, lualine, indent-blankline, gitsigns, and
    treesitter. Every XDG base and `TMPDIR` pointed under the scratchpad.
    The plugin pack was a symlink to the same Nix store path. Nothing was
    installed, and nothing was written outside the scratchpad. The left
    split is the config's own neo-tree (`:Neotree show`, width 30). The
    file is a copy of `references/ghostty/src/terminal/page.zig`. It is
    Zig because the config starts no language server for Zig, so no
    server writes an index outside the scratchpad. The file is also under
    the config's 200 KB treesitter cutoff. Each run started from
    `1000Gzt` and sent 60 wheel-down events. Both builds ended on line
    1180 in every run.
  - Geometry. The plan does not record the incident's window size, so
    calibration chose it. Ten paced events on the baseline gave
    45,233 bytes per step (largest frame 47,732) at 240x70, and 51,239
    (largest 54,738) at 280x80. 280x80 is the main grid. A paced run at
    320x90 was a check. Its baseline redraws grew little, to a largest
    frame of 61,991, so a single-step redraw stays under 64 KB at these
    sizes.
  - Results.

    | Grid | Pacing | Bytes/step, base -> cand | Frames, base -> cand | Cut frames, base -> cand | Largest frame, base -> cand |
    |---|---|---|---|---|---|
    | 280x80 | paced | 43,612 -> 2,087 | 104 -> 102 | 0 -> 0 | 58,690 -> 5,205 |
    | 280x80 | burst | 2,669 -> 1,970 | 5 -> 3 | 2 -> 1 | 65,443 -> 65,427 |
    | 280x80 | batch | 2,669 -> 1,970 | 4 -> 3 | 2 -> 1 | 65,426 -> 65,424 |
    | 320x90 | paced | 45,549 -> 2,054 | 96 -> 87 | 0 -> 0 | 61,991 -> 8,164 |

  - At this size nvim's redraw takes longer than the gap between the
    burst runs' `pane input` calls. So burst and batch both coalesced all
    60 events into about one redraw, and they read the same.
  - Paced. A step's redraw drops from a whole-window repaint near 64 KB
    to about 2 KB: a DECSLRM pair, one `CSI 3 M`, and the three exposed
    rows. The baseline came within 2-6 KB of the limit without crossing
    it. The candidate kept 8-12 times that much room.
  - Coalesced. Both builds cut frames. The baseline sent about 160 KB in
    4-5 frames. The candidate sent about 118 KB in 3 frames, because it
    replays every event: 60 scrolls plus the rows each one exposes. That
    is more than the 64 KB buffer holds, so the candidate cut one frame,
    though no single step comes close to the limit. nvim does not merge
    scrolls that together pass the window's height. This is the case the
    plan's Non-goals leave to nvim. It also means a margin scroll cannot
    remove cuts on its own when nvim reads a large backlog of wheel
    events at once.
  - So PO7's cut-frame claim holds only weakly. With per-event redraws,
    the candidate removes the risk at the source: its largest frame is
    5-8 KB, against 59-62 KB. With fully coalesced input, the count drops
    only from 2 to 1. This run did not reproduce the incident's 88 cut
    frames under either pacing.
- After commit 25, the coordinator promoted FU12 to entry 26, named for its
  root cause. The benchmark is now entry 27 and keeps its text.
- Commit 26: the source was wrong, not the replica. Admission measures a
  soft-wrapped row to full width, so the never-written blanks in the open
  line's last row are cells. `CSI 2J` on live row 0 withdraws history's
  wrap claim, and `closeOpenRecord` closed the line with those cells kept.
  Admission never stores that for a hard-ended row, so a narrower width
  folded the blanks into an extra row. The replica got the row hard-ended
  and had none. ghostty agrees with the replica: its reflow trims an
  unwrapped row's trailing empty cells
  (`references/ghostty/src/terminal/PageList.zig#countTrailingEmptyCells`).
  xterm does not reflow. The fix is a store operation,
  `LogicalLineStore.swift#withdrawOpenTailWrapClaim`. It re-measures the
  last row by admission's hard-row rule (`GridRow.visibleExtent`) before it
  closes the line. Admission's own close keeps `closeOpenRecord` alone,
  because it already measured the row hard, and the feed path should not
  pay for a second walk. The review of 883e8e99 sent two more repros of
  the same family. Repro 2 had this cause and is pinned as a second test.
  Repro 1 has another cause and is logged under `## Out of scope findings`.
  The reviewer's fuzz at its default seed went from 32 post-sync
  differences to 23, still with 0 sync and 0 resize-text differences.

### Review findings

A review of commit 93894c07 found two major bugs. Entries 4 and 5 fix them.

- **Entry 4 (breaks I10).** State sync replays a saved pending wrap under
  the wrong margins. The replica can latch a saved pending wrap only by
  printing at the right margin that was in force when the cursor was saved.
  The encoder replays it under whatever margins the replica holds at that
  moment. This hits the primary screen's saved cursor and the retained
  alternate screen's saved cursor; both go through the encoder's pending-wrap
  replay. xterm restores the wrap flag from the saved slot
  (`references/xterm/cursor.c#CursorRestoreFlags`).
  - Probe E (primary screen), 8x3: `CSI ?69h`, `CSI 1;5 s`, `CSI 1;5 H`,
    `x`, `ESC 7`, `CSI ?69l`, `CSI 3;1 H`, then sync, then feed `ESC 8 Q` to
    both. Source: cursor (0,5), row `"    Q   "`. Replica: cursor (0,6),
    row `"    xQ  "`.
  - Probe A (retained alternate screen), 8x3: `CSI ?47h`, `CSI ?69h`,
    `CSI 3;6 s`, `CSI 1;3 H`, `abcd`, `ESC 7`, `CSI ?47l`, then sync, then
    feed `CSI ?47h`, `ESC 8`, `X` to both. Source: X wraps to (1,2).
    Replica: `"  abcdX "`, cursor (0,7).
- **Entry 5 (breaks I5).** A narrow scroll that reaches the last column
  hides the moved cell on a wide-wrapped row. `Terminal.swift`
  `moveAndFillColumnStrip` keeps each row's `marginProvenance`. A
  `.wideWrap` row re-derives its last cell as a spacer from the next row
  (`DisplayRowProjector.swift#derivesOwnSpacer`), so the moved cell
  vanishes.
  - Probe C, 6x3: `abcde界XYZW`, `CSI ?69h`, `CSI 3;6 s`, `CSI 1;2 r`,
    `CSI 1;3 H`, `CSI M`. screenText row 0 is `"abXYZ "`; it should be
    `"abXYZW"`. fullHistoryText is `"abXYZ界"`.
  - Suggested fix: when the moved columns reach the screen's last column,
    set each destination row's provenance to `.content` (vacated rows to
    `.erase`), or drop the row's wide-wrap claim. PO3 lacks this case; add
    it.
- **Entry 6 (crash, a regression from commit 4).** The precondition in
  `TerminalStateSynchronizationEncoder.swift#appendLivePendingWrap` fails
  for the primary screen while the alternate screen is live. The encoder
  replays the primary screen's control state even then. "Narrowing the
  margins homes the cursor" holds only for the live screen:
  `Terminal.swift#swapActiveScreen` clears `isPendingWrap` on the screen
  coming in, but the screen going out keeps it. Every pane encodes its state
  on reconnect, so this kills the app.
  - Probe, 8x3: `CSI ?69h`, `CSI 1;5 s`, `abcde` (pending wrap at column 4),
    `CSI ?47h` (`CSI ?1049h` too), `CSI 1;3 s`, then encode the state.
  - Fix, correct by construction: `swapActiveScreen` also clears
    `isPendingWrap` on the screen going out. The swap back already clears
    it on the incoming screen, so no visible behavior changes, and the
    precondition becomes a true invariant. Rejected: skipping the replay for
    an inactive screen in the encoder, because it leaves dead state for the
    next reader to trip on.
  - Tests: the probe as a regression test for both 47 and 1049. Extend the
    `SynchronizationRandom` fuzz test in `TerminalStateSynchronizationTests`
    with alternate-screen switches combined with DECSLRM, since it missed
    this case.
- **Entry 7 (was FU3, a crash from commit 3).** Wrap mark from a column short of the screen edge (I6).
  `Terminal.swift` `softWrap` marks the row whenever the rectangle is full
  width at wrap time, but a pending wrap latched at a narrower right margin
  survives `CSI ?69l`. Probe, 8x3: `CSI ?69h`, `CSI 1;4 s`, `abcd`,
  `CSI ?69l`, `X` → fullHistoryText `"abcd    X"`. Fix: mark only when
  cursor.column == columnCount - 1. This also crashes state sync, so it
  crashes the app on reconnect: the same probe, then encode the state, fails
  the encoder's precondition "a projected soft-wrapped row must reach its
  margin". Commit 3 introduced it.
- **Entry 8 (was FU5, a crash older than this plan).** State sync crashes when a saved slot holds a pending wrap over a
  cell that something later blanked. The encoder's precondition "pending wrap
  must be backed by the cell that reached the margin" fails, so the app
  crashes on reconnect. This predates the plan: every probe below crashes at
  e381391b. Probes, 6x3, each followed by an encode: `abcdef`, `ESC 7`,
  `CSI 2J`; `CSI 3;1 H`, `abcdef`, `ESC 7`, `CR LF` (a scroll);
  `CSI ?47h`, `abcdef`, `ESC 7`, `CSI ?47l`, `CSI ?1049h`, `CSI ?1049l`
  (1049 entry clears the alternate grid under its slot). xterm keeps the
  slot's wrap flag whatever happens to the cell
  (`references/xterm/cursor.c#CursorRestoreFlags`), so the ideal fix is
  for the encoder to stop needing a backing cell, not for the terminal to
  drop the flag.
- **Entry 9 (was FU2).** CBT under DECOM does not stop at the left margin. xterm clamps it
  there (`references/xterm/tabs.c#TabToPrevStop`). The plan's origin-mode list
  does not name CBT, so entry 3 left it alone.
- **Entry 10 (was FU4).** DECRC under DECOM clamps to the left margin. xterm's
  `references/xterm/cursor.c#CursorSet` clamps the column to 0. Example:
  `ESC 7` at column 0 with DECOM set, then `CSI ?69h`, `CSI 3;6 s`, `ESC 8`:
  xterm restores column 0, DanTerm column 2. The row clamp has the same
  divergence, and it predates this work.
- **Entry 11 (crash, older than this plan).** Shrinking the rows of a live
  alternate screen trips the live-cursor precondition in
  `TerminalStateSynchronizationEncoder.swift#appendPendingWrap` ("pending wrap
  must be backed by the cell that reached the margin"), so the app crashes
  on reconnect. Cause: `Terminal.swift#resizeAlternateState` and
  `#clampScreenCursorState`. The resized rectangle keeps the top rows, and
  the clamp moves the cursor row up to the new last row but keeps
  `isPendingWrap` when the column is unchanged. The wrap then sits over a
  blank padding cell. Probe, 6x5: `CSI ?1049h`, `CSI 5;1 H`, `abcdef`, then
  resize to 6 columns and 3 rows, then encode. `CSI ?47h` crashes too. It
  predates this plan. Ideal fix: clear the pending wrap whenever the clamp
  moves the cursor to a different row, on both screens and for the saved
  slots too, so a pending wrap always sits on the row it was latched on.
  Also correct the invariant comment that commit 9172ae1d added to
  `appendPendingWrap`.
- **Entry 12 (was FU7).** The hyperlink pen leaks into the alternate-screen
  paint during state sync. Probe: `CSI ?1049h`, `abc`, `OSC 8 ;; http://x BEL`,
  then sync. The replica's cells "abc" carry the link http://x, but the
  source's carry none. Cause:
  `TerminalStateSynchronizationEncoder.swift#appendControlState` for the
  primary screen sends the hyperlink straight to the writer, so the writer's
  record of the current link stays nil, and the alternate paint never resets
  it. This predates the plan.
- **Entry 14 (the user's decision: the pending wrap belongs to the
  terminal).** A screen switch drops the pending wrap, but xterm keeps it.
  Probe, 6x3: `abcdef`, `CSI ?47h`, `CSI ?47l`, `X`. DanTerm puts X at
  (0,5); xterm wraps it onto row 1. Cause: `Terminal.swift#swapActiveScreen`
  clears the wrap on both screens (commit 0949d14f).
  - Survey. xterm: `references/xterm/ptyx.h` keeps `do_wrap` on `TScreen`,
    which both screens share; `charproc.c#ToAlternate`, `#FromAlternate`
    and `screen.c#SwitchBufs` never reset it; `cursor.c#CursorSave2` and
    `#CursorRestore` save and restore `wrap_flag`. ghostty:
    `Terminal.zig#switchScreenMode` copies the cursor, `pending_wrap`
    included, through `Screen.zig#cursorCopy`. alacritty:
    `term/mod.rs#swap_alt` clones the cursor. libvterm: `at_phantom` is per
    terminal. All four keep the flag across a `?47` switch. kitty and foot
    lose it only as a side effect of moving the cursor on entry. None of
    them clears it on purpose.
  - Design. Move `isPendingWrap` off `ScreenState` onto the terminal, next
    to the live cursor that `swapActiveScreen` already carries. Then an
    inactive screen can never hold a pending wrap, by construction. Delete
    commit 0949d14f's two clears in `swapActiveScreen` and their comment.
    Saved DECSC slots keep their own flag. The resize clamp from entry 11
    runs once on the live cursor and once per slot, so the clearing for the
    inactive screen in `resizeAlternateState` and the per-screen half of
    `clampScreenCursorState` go away. The encoder reads the live flag from
    the terminal. `appendRetainedAlternateScreen` needs no live-flag path.
    The precondition comment on `appendPendingWrap` drops the "a screen
    switch clears it on both screens" clause.
  - The visible change: on 6 columns, `abcdef`, `CSI ?47h`, `CSI ?47l`, `X`
    now wraps X onto the next line, as xterm, ghostty, and alacritty do.
    Pin that with a test. Also run a state-sync round trip with a pending
    wrap that crosses a switch.

Review of 04de7cc6 (entry 11):

- **Entry 13 (major, crash).** `Terminal.swift#resizeHeight` stops trimming
  blank rows when a content row lies below the cursor. It then pushes rows
  into scrollback through `displaced(_:)`, which moves a cursor on a dropped
  row to row 0. That happens before `clampScreenCursorState` records
  `cursorRow`, so the clamp sees no row change and keeps the wrap.
  - Repro, an exit test that fails the precondition "pending wrap must be
    backed by the cell that reached the margin": 6x5, `CSI 3;1 H`, `abcde`,
    `あ`, `CSI 5;1 H`, `x`, `CSI 1;1 H`, `abcdef`, resize to 6x3, then read
    `stateSynchronization`.
  - Without the wide character it does not crash, but the wrap sits over a
    blank cell: with `ghijk` in place of `abcde` `あ`, the cursor reports
    (0,5) with a pending wrap.
  - The saved slot of the primary screen has the same gap: 6x5, `abcdef`,
    `ESC 7`, `CSI 5;1 H`, `x`, resize to 6x3, `ESC 8`, `X`. X wraps to (1,0)
    from a row the slot never latched on.
  - Ideal fix: give the clamp the row from before `resizePrimaryScreen`, so
    every row move goes through one rule. The alternative is to clear the
    wrap in `displaced(_:)` when a row leaves the screen. Do it for both the
    live cursor and the saved slot.
  - Update the precondition comment on `appendPendingWrap` so it names
    every path that clears the wrap.
  - Add tests for a primary height shrink, for the live cursor and for the
    saved slot. The entry 11 tests cover only the alternate screen.
- **Entry 16 (was 15; major, crash, older than this plan).** Repro: 6x3,
  `CSI 1;3 H`, resize to 2x3, then read `stateSynchronization`. It fails the
  encoder's precondition "a projected soft-wrapped row must reach its
  margin". Second repro: 8x2, `CSI ?47h`, `ああ`, `CSI ?47l`, resize to 3x7.
  Suspected cause: the row holding only the cursor that the refold opens in
  `resizeWidth`.

Review of 21c6a691 (entry 13):

- The reviewer confirmed the reasoning of commit 13: comparing rows from
  before the resize would be wrong, because displacement and a pull from
  history move the cursor's row index with its content. The test change in
  `TerminalResizeTests.heightShrinkClampsDisplacedCursor` is justified.
- Entry 14 must clear the live flag on resize only for the live screen:
  while the alternate is live, `resize` still runs `resizeHeight` and
  `clampScreenCursorState` on the inactive primary. Saved slots keep their
  own flags, each cleared by its own position. (Done in commit 14.)
- **Entry 15 (new).** A position parked because its row left keeps no
  pending wrap. Today only `Terminal.swift#resizeHeight` clears it, in its
  displacement. The last step of `#resizeWidth`,
  `max(0, destination.row - viewportStart)`, parks the position but keeps
  `destination.isPendingWrap`, for both the live cursor and the slot.
  - Ideal fix: one shared park helper that always clears the wrap, used by
    both functions for both the live cursor and the slot.
  - Repro, live (a crash on the precondition "pending wrap must be backed by
    the cell that reached the margin" before commit 14 removed it): 8x3,
    `CSI 2;1 H`, `abあc`, `CSI 3;1 H`, `z`, `CSI 1;1 H`, `abcdef`, resize to
    3x3, then read `stateSynchronization`. The reviewer had to disable the
    soft-wrap precondition to reach it.
  - Repro, slot: 8x3, `CSI 2;1 H`, `abcdefgh`, `CSI 3;1 H`, `z`, `CSI 1;1 H`,
    `abcdef`, `ESC 7`, `CSI 3;2 H`, resize to 3x3, `ESC 8`, `X`. X wraps onto
    row 1, from a row the slot never latched on.
  - The old comment on `appendPendingWrap` said "a width change refolds it
    with that cell on the primary", which is false in the parked case.
    Commit 14 deleted that function and its comment.

Review of dcb43e34 and 64869980 (entries 14-15):

- The `pending-wrap` key and its gate are sound, including under DECSLRM,
  at the edge, and for a parked cursor.
- The xterm switch rules are confirmed.
- `withPrimaryScreenInstalled` does not leak the flag.
- Entry 15 closes the 21c6a691 findings.
- The CR LF fallback from entry 14 turned three earlier crashes ("must reach
  its margin") into silent state-sync divergences. Entry 16 fixes them.
  - Live row, 6x6: `CSI ?69l`, resize to 2x6, `CSI 6;1 H` `z` `ああ`, then
    sync. The source row `Ww~` arrived as `Ww|`.
  - Refolded history rows (case 32), 5x6: `CSI 1;3 H`, `CSI 6;1 H` `z`,
    resize to 7x7, `CSI 3;1 H` `abcdeあ`, resize to 4x2, `CSI K`, then sync.
    A blank soft-wrapped history row arrived hard-wrapped.
  - Case 612 differed in retained row count.

Review of 223e3fee and 3fbae017 (entries 16-17):

- Fuzz, 40k cases: 697 divergences at 64869980, 331 at 223e3fee, and 63 at
  3fbae017.
- **Entry 22 (major).** The latch path lets the wrapping print's background
  fill a new row. 223e3fee reached the row after a short soft-wrapped row by
  printing that cell in its own pen, where it used to send CR LF in the
  default pen. When that print scrolls at the bottom, the background-color
  erase fills the new row, and the paint skips the row's default padding
  with `CSI n C`, so the fill stays.
  - Repro 1 (new in 223e3fee): 6x1, `CSI ?47h` `abcdef` `CSI ?47l` `X`
    `CSI 1;1 H` `CSI 44m` `x` `CSI 0m`, then sync. The replica row gains a
    fill with background 4; the source has none.
  - Repro 2 (rows that reach the margin; fails on all commits): 4x1,
    `abcde` `CSI 1;1 H` `CSI 44m` `x` `CSI 0m`.
  - Ideal fix: the wrapping print always uses a neutral pen.
- `wrap=wide` is not gated on a blank margin. Repro: 4x3, `abcde`,
  `CSI 1;1 H`, `OSC 133;S;wrap=wide BEL`, `CSI 3;1 H`, then scroll the row
  into history. History reads `abc e`, while a widen keeps the "d": a state
  no print can reach. Folded into entry 22.
- 3fbae017's body gave a wrong reason for the cursor row's final row state.
  Corrected in entry 22's notes.

Review of 5e3dce4e (entry 22):

- Fuzz at 64869980 / 223e3fee / 3fbae017 / 6819876e / 5e3dce4e: 697 / 331
  / 63 / 62 / 26 (c8 harness, seed 0xC0FFEE). The newer c17 harness gives
  77, then 43. No new cases.
- The `wrap=wide` gate and the docs are correct.
- **Entry 23 (major).** The deferred wide head prints in its own pen and
  does not fit, so the replica wraps. If that wrap scrolls during the
  paint, the erase fills the new row in the head's pen.
  `Terminal.swift#backgroundEraseStyle` carries the foreground too. The
  paint then skips that row's default padding, so the fill stays.
  - Repros: 3x1, `ab` `CSI 44m` `あ` `CSI 0m` `CSI K`, then sync (the
    replica's row 1 has background 4); 3x2, `xx` CR LF and the same; fuzz
    case 20663: 4x2, `CSI 44m`, resize to 3x6, `CSI 2;1 H` `abcあ`, resize
    to 4x1.
  - Ideal fix: the paint never trusts what a paint-time scroll leaves.
    Erase the opened row in the default pen, with no condition, which also
    covers a foreground.

Review of 3c3b3125 (entry 19):

- The fix is correct: 60k fuzz cases with no assertion.
- **Entry 24 (major, M1).** Both pull-backs leave the history above the
  cut in a form admission never makes. When a cut lands inside a record
  just before a wide head, the remaining open record ends one cell short
  with `pendingMarginStyleId` nil. Admission sets it for every wide wrap
  (`LogicalLineStore.swift`, in admission's wide-wrap branch), and the
  projector needs it at the seam.
  - Paths: `LogicalLineStore.swift#truncateTail` (its cut loop) and
    `#setWidth` through `#pullBackOpenTailRemainder` (its `cutTail`).
  - Repro A: compare 8x1, `abcdefgあxy\r\nq`, then resize to 8x2, with
    8x2 fed the same bytes. The history row structure differs: padding
    against spacerHead. Sync replays `"abcdefg あxy\nq"`. After
    `CSI 1;1 H Z` and a resize to 8x1, the text differs by one column.
  - Repro B: 3x5, `CSI 99;1 H abcdefgあxy`, resize to 8x1, `CSI 2;1 H Z`,
    which gives `"abcdefgZ xy"`. A resize to 6x6 then gives
    `"abcdefg Z xy"`.
  - The reviewer's scratch patch, which set the pending margin after both
    cuts, took the differences from 51 to 0. Probes: session scratchpad,
    `r19/`.
  - Ideal: one shared "cut the open tail" step that leaves admission's
    form, used by both pull-backs. The pending margin might even be derived
    from the fold.
  - Fold in m1: 3c3b3125 and its plan note call `truncateTail` "the one
    path that moves history rows into the live grid", which is wrong;
    `setWidth`'s pull-back is the other. Fold in m2: rename
    `TerminalLogicalLineStoreTests.truncatingTheTailHandsBackTheDerivedSpacers`,
    which now expects a blank margin.
- O1 (likely entry 23's bug): 8x1, `abcdef`, `aあb`, `CSI 31 m`,
  `CSI 3;1 H`, `abcdeあ`, sync, where the replica's cursor-row blanks had
  foreground 31; and 5x3, `abcdef`, `CSI 31 m`, resize to 4x1,
  `CSI 1;1 H Z`. Both pass at entry 23's HEAD and are pinned there.
- O2 is FU12.

## Follow Up

- [ ] FU1. (Promoted to entry 21.) Run PO7, the manual acceptance check: in a launched slot, compare a
  baseline and a candidate build under nvim with a 30-column left split and a
  matched scroll input, and report bytes per scroll step and frames cut at the
  64 KB buffer limit. Entry 3 did not run it.
- [ ] FU6. (Promoted to entry 18.) State sync diverges after a wide glyph prints over a row that
  holds a wide-wrap spacer. Probe, 6x3: `CSI ?1049h`, `ESC 7`, `ab`, `ESC 7`,
  `ab`, `CSI 4 G`, `ab界`, `ESC 8`, `界`, then sync. Screen text matches
  (`"ab界b \n界    \n      "`), but the replica's cell geometry differs.
  This predates the plan: it diverges at e381391b too.
- [ ] FU8. (Promoted to entry 17.) State sync turns a wide-wrap spacer head in a refolded history
  row into padding. Probe, 8x3: `CSI 2;1 H`, `abあc`, `CSI 3;1 H`, `z`,
  `CSI 1;1 H`, `abcdef`, resize to 3x3, then sync. The source's history row
  "ab" ends in a spacer head before あ, but the replica's ends in padding,
  so geometry, row structure, and that cell differ. Seen at dcb43e34,
  before commit 15. The review of dcb43e34 found the same symptom on a live
  row: 3x4, `ああ`, `CSI H`, then sync. The replica turns row 0's spacer
  cell into padding. That predates the plan. Both probes leave the cursor on
  the row that ends in the spacer head.
- [ ] FU9. (Promoted to entry 19.) A resize trips a debug assertion: 8x4, `CSI 3;1 H` `abcdeあ`
  twice, `あ`, resize to 3x1, resize to 3x6, `CSI 5;1 H`, resize to 7x1. It
  fails in `LogicalLineStore.swift` with "a stored wide tail or spacer head
  requires an earlier wide head". The parent of dcb43e34 is not checked.
- [ ] FU10. (Promoted to entry 20.) Document the private `OSC 133;S` row-state keys (`wrap=`,
  `mark=`, and `pending-wrap=`) in `docs/terminal-capabilities.md` or the
  engine design doc. None of them are documented today.
- [ ] FU11. (Promoted to entry 25.) Rerun the cut-frame half of PO7 with the user's own nvim config,
  colorscheme, and window size from the incident. Under `nvim --clean`, the
  baseline's redraw for one scroll step stayed between 13 and 25 KB, so
  frames were cut only when nvim read all 60 events at once (commit 21's
  verdict in `Implementation notes`). The claim that cut frames drop sharply
  needs a setup whose baseline redraw for one step nears 64 KB, as the
  incident's did.
- [ ] FU12. (Promoted to entry 26.) State sync diverges after a resize: 6x1, `CSI 2;6 H`, `ああ`,
  `CSI 2 J`, `ああ`, sync, then resize both the source and the replica to
  3x2. The source keeps one more blank soft-wrapped history row than the
  replica. Root cause unknown (the entry 19 review's O2).

## Out of scope findings

- xterm's `references/xterm/screen.c#ScreenResize` never touches `do_wrap`,
  so xterm keeps the wrap after any row clamp or column change. DanTerm
  clears it when the cursor's row changes or the cursor is not on the last
  column. That is defensible: otherwise xterm wraps from a cell that never
  reached the margin. This is a known difference. Revisit it only if a
  program depends on it.
- xterm's 1049 exit restores the slot's wrap unconditionally
  (`references/xterm/cursor.c#CursorRestoreFlags`, `do_wrap = sc->wrap_flag`).
  DanTerm still gates it at the print right edge. That is a known
  difference.
- Any program can send the `133;S` keys and rewrite row state. That is not
  new. It is noted here in case the threat model changes.
- From the review of 223e3fee and 3fbae017; each also fails at 64869980.
  The reviewer's probes are in the session scratchpad, `C16Cases.swift`
  and `c17/.../C17Probes.swift`.
  - `OSC 133;A`'s fresh line under DECOM and DECLRMM puts the cursor at
    column 0, left of the margin, while the replica clamps it to column 1.
    Repro, 4x3: `CSI ?6h`, `CSI ?69h CSI 2;4 s`, `CSI 2;4 r`, `CSI 1;3 H`,
    `OSC 133;A` (fuzz cases 3023 and 3065).
  - Fuzz case 30173: history text `abcdああ` against `abcd ああ`.
  - Fuzz cases 29023 and 32646: fill-style differences.
- From the entry 23 review, c17 fuzz case 3291. It still diverges after
  entry 24 and has no pull-back after its resize, so it is likely a
  different cause. Repro, 7x6: `CSI 44m CSI K`, `CSI ?69l`, resize to 2x4,
  `CSI 2J`, `CSI 1;6H`, `CSI 2;1H`, `abcあ`, `xy`, `CSI 3;1H`, `abcdeあ`,
  `CSI ?6h CSI 2;2H` twice, `CSI ?1049h`, then sync. The replica's history
  row 2 (the `c` row, the open history tail's last row) has a blue fill;
  the source's has none. Without the final `CSI ?1049h` it round-trips.
  It still diverges after entry 26. Likely root cause, from the review of
  883e8e99: on the source, `?1049h` severs the seam. The severed branch of
  `DisplayRowProjector.project` (its `margin(stored:…)` path) then returns
  the stored row without its pending margin. The encoder still writes the
  pending blank as `c ESC[1X` in blue, and the replica stores it as a real
  blue cell. The fix belongs in the severed projection, which should still
  show the pending blank. This is not a pull-back problem.
- From the review of 883e8e99, repro 1 of the FU12 family: state sync drops
  a history record's trailing fill when the fill paints no column at the
  current width. Repro, 5x2: `abcdef`, `CSI 1;3 H`, `CSI 44m CSI K`,
  resize to 2x1, sync, then resize both to 6x1. At 2x1 the source's record
  is `ab` plus a blue fill, and `ab` fills the row, so the fill shows
  nowhere and the replica's record gets none. At 6x1 the source's history
  row has a blue fill and the replica's has none. Entry 26 does not fix
  it: the record's cells are already in admission's form.
- O1 from the review of 883e8e99: state sync turns a pending margin into a
  fixed blank. Repro, 2x1: `aい`, `CSI 1;1 H x`, sync, then feed
  `CSI 1;1 H い` to both. The source's history margin becomes a spacer
  head; the replica's stays padding. The source kept the blank pending,
  but the replica stored it as a cell when the follower was narrow.
