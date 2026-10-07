# Alternate screen: the active stream holds no primary history

## Problem

On the alternate screen, pointer gestures read text from primary history
instead of the cells under the pointer. In lazygit, a shift-drag over
`plan/261005-2315/FU44` highlights the right cells, but Cmd-C copies
`ile +__structuredAttr`, which is old shell output in primary history.

Evidence and premises, read from the code:

- The engine uses two meanings of "stream row" while the alternate screen is
  active.
  - Grid index: the alt branch of `Terminal.deriveScrollProjection` reports
    `topRow` 0. Pointer mapping
    (`TerminalInteractionPolicy.swift#streamPosition`), the highlight, the
    cursor, and the viewport readers follow it.
  - History then grid: the text stream that selection text, word lookup,
    links, and Select All read puts every retained primary row before the
    alt grid. The anchor retire path (`Terminal.swift#invalidateInspectionState`)
    and the selection clamp also count history rows on the alt screen.
- So a selection on alt row `r` copies primary history row `r`. The highlight
  uses the same wrong origin, so it looks correct.
- The same mismatch breaks double-click and triple-click selection, link
  hover and activation, and the retire of a hovered link when the program
  overwrites its row.
- The nearest-unit fallback for a click on a blank row searches the whole
  stream backward. With history in the alt stream, it can return history
  text.
- `TerminalSelectionUnitTests.swift#alternateScreenClickCoordinateMismatchCharacterization`
  pins the wrong result on purpose and says the fix is a separate,
  deliberate change. This is that change.
- Facts that keep the fix small:
  - Every alt-screen switch clears selection, link, and search state.
  - Local scrolling, search, and the scrollbar are already off on the alt
    screen.
  - No `danterm` CLI command takes selection coordinates. `pane rows`,
    `pane read`, and `fullHistoryText` build their own history-plus-grid
    stream, and `paneRowsOrigin` already translates viewport rows into it.
- Primary history can still change while the alt screen is active. `CSI 3 J`
  on the alt screen clears it (`TerminalAlternateScreenTests.swift#alternateScrollbackIsolation`),
  and a resize can drop old rows. Both run `Terminal.swift#handleEviction`,
  which advances the one stream origin and retires every anchor before it.
  Today alt anchors sit past the history rows, so they survive. With the
  history rows gone from the alt stream, alt anchors would sit at that
  origin and be retired, though their cells did not change.
- Ghostty gives the alt screen no scrollback. Its selection and Select All
  cover only the alt screen.

## Decision

- D1. The active stream is the active history followed by the live grid. On
  the alternate screen, the active history is empty. The one place that
  chooses the active stream by screen is the only active-stream reader of
  the screen flag. Every active-stream reader and writer counts history rows
  through it, so the alt-screen branches in the viewport, cursor, and scroll
  projection code are deleted rather than kept in step.
- D3. Select All on the alt screen selects only the alt screen. The user
  approved this behavior change.
- D4. The history-plus-grid stream on the alt screen survives only for
  every inspection dump (`pane rows`, `pane read`, `fullHistoryText`,
  `rowStructure`). No gesture can reach it.

There is no separate bound on what a gesture may read: on the alt screen,
primary history is not in the stream.

## Invariants

- I1. A viewport row maps to the same stream row in pointer mapping, the
  selection highlight, the cursor, link hover, and selection text, on both
  screens.
- I2. On the alternate screen, the active stream contains no primary history
  row.
- I3. On the primary screen, selection, word and line lookup, Select All,
  links, and the scroll projection behave as they do today.
- I4. `pane rows`, `pane read`, and `pane cells` keep their documented
  meaning. `integrations/danterm/SKILL.md` does not change.
- I6. Every anchor the engine stores, clamps, or retires on the active stream
  uses the active history count and the active stream's origin. On the alt
  screen that origin does not move when primary history changes, so a
  primary eviction or `CSI 3 J` neither retires nor shifts an alt anchor.

## Proof obligations

- PO1. Shift-drag and double-click over alt text, with primary history
  present, select and copy the alt text. Both characterization tests flip:
  `TerminalSelectionUnitTests.swift#alternateScreenClickCoordinateMismatchCharacterization`
  to this result, and
  `TerminalSelectionUnitTests.swift#alternateScreenSelectionRangesCharacterization`
  to character, token, and logical-line ranges at alt rows 0 and 1. The
  history-seam truncation it also pinned is a dump fact and stays covered by
  `TerminalAlternateScreenTests.swift#activeAndPrimaryHistoryProjections`
  (PO7). (I1, I2)
- PO2. A double-click on a blank alt row, with primary history present,
  never returns primary text. (I2)
- PO3. Select All on the alt screen yields only the alt grid text. After
  leaving the alt screen, Select All yields the whole primary stream. (I2,
  I3, D3)
- PO4. A link on an alt row, with primary history behind it, resolves on
  hover and activation to the alt link. When the program overwrites that
  row, the hover state is gone. (I1, I6)
- PO5. The alt-screen scroll projection is unchanged: the viewport covers
  the whole stream, starts at row 0, and follows. The existing alt projection
  assertion in `TerminalViewportTests.swift` pins it. (D1)
- PO6. After primary history has dropped old rows, entering the alt screen,
  resizing, and then clicking selects alt text. (I2, AR2)
- PO9. Extend `alternateScrollbackIsolation`: with primary history present,
  select alt text and hover an alt link, then send `CSI 3 J`. The selection
  still copies the same alt text, and the hovered link keeps its range. After
  leaving the alt screen, Select All returns no cleared history. (I6)
- PO7. `pane rows`, `pane read`, and `pane cells` output on the alt screen is
  unchanged. (I4, D4)
- PO8. The existing primary-screen selection, word lookup, Select All, and
  scroll suites pass unchanged. (I3)

## Non-goals, accepted risks, rejected ideas

- OOS1. Search and local scrolling on the alt screen stay off.
- OOS3. `absoluteViewportTopRow` jumps when the alt screen is entered or
  left, so the delivery sampler counts a burst of lines on exit. That is a
  separate sampler bug, fixed on its own terms (reset on a screen switch).
  See FU1.
- AR2. On the alt screen, anchor rows can share absolute row numbers with
  primary stream rows. This is safe because no selection or link anchor
  survives a screen switch, and a primary history change does not move the
  alt origin (I6). PO6, PO9, and the existing switch-clearing test pin it.
- RI1. History plus grid on both screens, with the alt viewport pinned to
  the bottom and a range limit on gesture readers. It rewrites the viewport
  side, adds a limit that every future reader must remember, and keeps
  history in the alt stream. It would have fixed the sampler jump for free,
  but that bug is separate (OOS3).
- RI2. A spot fix: one viewport-origin property used by pointer mapping and
  the highlight. Both row meanings survive, and the blank-row fallback still
  leaks history.

## Implementation discretion

- Whether the dump-only history-plus-grid projection gets a distinct name,
  as long as no gesture-side reader can reach it (D4).
- How the alt origin is chosen (a constant, or the primary origin frozen at
  entry), as long as I6 holds.

## Implementation notes

- The alt origin is the constant zero. `Terminal.swift#activeStream` is the one active-stream
  reader of the screen flag; it returns the active history count and origin, and
  `activeDisplayRows` builds a bare-grid projector when that history is empty.
- The dump-only projection is named `inspectionDisplayRows`. Besides `fullHistoryText` and
  `rowStructure`, it also serves `scrollbackRow(at:)`, which reads history rows on either
  screen and must keep the severed seam on the alt screen
  (`TerminalRetainedRowReadPathTests`, `TerminalStateSynchronizationTests` pin it).
- C1 left `absoluteViewportTopRow` and the damage snapshot's `absoluteTopRow` adding
  `evictedRowCount`, and wrongly claimed that kept their values unchanged on both screens.
  On the alt screen, a primary eviction or `CSI 3 J` still moved them, which the C2 review
  caught. C4 bases both on `activeStream.origin`, so the alt-screen value is fixed at the
  constant origin plus a top row of zero.
- Search keeps `evictedRowCount`: it is off on the alt screen, so its origin is always the
  primary one. The width-change anchor restatement keeps it too, because it runs only with the
  primary screen installed, and an alt-screen resize clears inspection state first.
- C2 makes the sampler jump impossible rather than resetting a baseline on a switch.
  `TerminalViewportPosition` (`TerminalGeometry.swift`) pairs `absoluteViewportTopRow` with a
  row-numbering identity. `Terminal.swift#swapActiveScreen` and `Terminal.swift#hardReset`
  start a new numbering. `rowsAdvanced(since:)` returns nil across numberings, so no consumer
  can subtract rows from two numberings. The sampler counts that publish as zero lines. The
  hard-reset clamp it used to rely on is gone; it still clamps a backward move from browsing.
  A sampler-side baseline reset keyed to `isAlternateScreenActive` was rejected. It would
  miss a hard reset and an exit followed by a re-entry between two publishes, and every new
  consumer of the absolute row would have to repeat it.
- C5 starts a new numbering in `Terminal.swift#resize` when the column count changes, on
  either screen. A width change refolds primary history, so every row number changes. A
  height change keeps each row's absolute stream position, so it keeps the numbering. The
  bump sits in `resize` rather than in `resizeWidth`, because on the alternate screen the
  alternate grid's rectangle resize is also a width change, and `resize` is the one place
  that sees both screens.
- C6 makes the raw reads internal: `Terminal.absoluteViewportTopRow` (kept, because
  `viewportPosition` and the TerminalCore tests read it) and `TerminalViewportPosition`'s
  `numbering`, `absoluteTopRow` and memberwise init. `rowsAdvanced(since:)` is the only
  public read. The UI-test double uses the new `TerminalViewportPosition.initial`, a new
  terminal's position, rather than a public raw initializer that would let any consumer
  build positions from raw rows. FU4's doc-phrase part had already landed with C4.
  `scripts/research/33/t9-damage-at-budget-probe.sh` uses `@testable import` and still
  compiles. The t5 probe is frozen and does not build at HEAD.
- `scripts/terminal-backend-boundary-lint.sh` now allows `TerminalDeliveryShapeSampler.swift`
  to import `TerminalCore`, so the sampler holds the engine's position value and its rule
  directly. The other option kept the boundary but moved the sampler's baseline into
  `SwiftTerminalSessionView`, and left the sampler's own test unable to cover the rule.

## Follow Up

- [x] FU1. Reset the delivery sampler's top-row baseline on a screen switch
  so entering or leaving the alt screen does not count lines (OOS3).
- [x] FU2. Amend docs/design/2026-08-06-swift-terminal-engine.md (E1/E3 or a new G-row) to
  state that on the alternate screen, selection, word/line lookup, links and Select All
  address the alternate grid alone, while full-history inspection keeps primary history
  before it. Cite this plan. Guards against someone "fixing" selectAll to match
  fullHistoryText again.
- [x] FU3. A width-changing resize reflows primary history and renumbers every row, but
  keeps the same viewport numbering, so `rowsAdvanced` reports e.g. 150 lines for one
  narrowing resize (probe: 20-col pane, 50 long lines, resize to 5 cols) and the sampler
  inflates h91plus. Start a new numbering in `Terminal.swift#resize` when the column count
  changes; height-only resizes may keep it. Add a test. Predates C2; same bug class.
- [x] FU4. Make "no consumer can subtract across numberings" true by construction: make
  `Terminal.absoluteViewportTopRow` and `TerminalViewportPosition.absoluteTopRow` internal
  (TerminalCore tests use `@testable import`), keep `rowsAdvanced(since:)` as the only
  public read, give the UI-test double a public way to build a position, and fix the stale
  `absoluteViewportTopRow` doc ("read scrolled lines as a plain delta", "A hard reset
  restarts it"). Optionally extend `scripts/tests/terminal-backend-boundary-lint_test.sh`
  to cover the sampler and `TerminalLinkURL` allowlist entries.

## Out of scope findings

- Terminal.swift#viewportCells still branches on isAlternateScreenActive for
  paneRowsOrigin; it could derive it as historyRowCount - activeStream.historyRowCount +
  scrollProjection.topRow, leaving activeStream as the only reader of the screen flag for
  stream shape.

## Commit progress

- [x] C1. fix(terminal): keep primary history out of the alternate screen's active stream
- [x] C2. fix(terminal): reset the delivery sampler's top-row baseline on a screen switch (FU1, OOS3)
- [x] C3. docs(terminal): record that alternate-screen selection addresses the alternate grid alone (FU2)
- [x] C4. fix(terminal): anchor the alternate screen's viewport position to its stream origin — `Terminal.swift#absoluteViewportTopRow` and the damage snapshot's `absoluteTopRow` add `evictedRowCount`, so a primary eviction or `CSI 3 J` while the alt screen is active moves the position within one numbering (probe: 50 history lines, `ESC[?1049h`, `ESC[3J` → `rowsAdvanced` = 49; sampler counts 49 lines; snapshot forces a spurious full repaint). Compute both as `activeStream.origin + scrollProjection.topRow` (static `stream.origin` in the snapshot) and add an alt-screen `CSI 3 J` case to the viewport-position test. Also revisit the C1 implementation note that says these values stay unchanged on both screens.
- [x] C5. fix(terminal): start a new viewport numbering when a resize changes the column count (FU3)
- [x] C6. refactor(terminal): make the raw viewport row internal so only rowsAdvanced(since:) is public (FU4)
