// Primary-screen resize proofs for reflow, cursor attachment, and viewport transfer.
import Testing

@testable import TerminalCore

struct TerminalResizeTests {
    @Test("same-size and invalid resize requests are bit-identical no-ops")
    func invalidAndSameSizeResizeAreNoOps() throws {
        // Adapted from kitty_tests/datatypes.py#test_rewrap_simple
        //   (kitty v0.48.2 2cb1d95, body sha256:4f347ba22878).
        //   Divergence: covers only that test's same-width identity leg, and asserts whole-
        //   terminal equality rather than kitty's per-line `lb2.line(i) == lb.line(i)`.
        //   Pre-existing coverage; annotated rather than duplicated.
        var terminal = try #require(Terminal(columns: 4, rows: 2))
        terminal.feed(Array("abcdefghijkl".utf8))
        #expect(terminal.scrollbackRowCount == 1)
        #expect(terminal.geometry.cursor?.isPendingWrap == true)
        let original = terminal

        terminal.resize(columns: 4, rows: 2)
        terminal.resize(columns: 1, rows: 2)
        terminal.resize(columns: 4, rows: 0)

        #expect(terminal == original)
    }

    @Test("no-op resize preserves partial stream and open-cluster state")
    func noOpResizePreservesPendingState() throws {
        var utf8 = try #require(Terminal(columns: 4, rows: 2))
        var uninterruptedUTF8 = utf8
        utf8.feed([0xE7, 0x95])
        uninterruptedUTF8.feed([0xE7, 0x95])
        utf8.resize(columns: 4, rows: 2)
        utf8.resize(columns: 1, rows: 2)
        utf8.feed([0x8C])
        uninterruptedUTF8.feed([0x8C])
        #expect(utf8 == uninterruptedUTF8)

        var csi = try #require(Terminal(columns: 4, rows: 2))
        var uninterruptedCSI = csi
        csi.feed(Array("\u{001B}[2;".utf8))
        uninterruptedCSI.feed(Array("\u{001B}[2;".utf8))
        csi.resize(columns: 4, rows: 2)
        csi.resize(columns: 4, rows: 0)
        csi.feed(Array("4Hq".utf8))
        uninterruptedCSI.feed(Array("4Hq".utf8))
        #expect(csi == uninterruptedCSI)

        var cluster = try #require(Terminal(columns: 4, rows: 2))
        var uninterruptedCluster = cluster
        cluster.feed(Array("a".utf8))
        uninterruptedCluster.feed(Array("a".utf8))
        cluster.resize(columns: 4, rows: 2)
        cluster.resize(columns: 1, rows: 2)
        cluster.feed(Array("\u{0301}".utf8))
        uninterruptedCluster.feed(Array("\u{0301}".utf8))
        #expect(cluster == uninterruptedCluster)
    }

    @Test("width reflow preserves logical text across narrow, wide, emoji, and spaces")
    func widthWalkConservesFullHistory() throws {
        var terminal = try #require(Terminal(columns: 12, rows: 4))
        terminal.feed(Array("espan\u{0303}ol \u{754C} \u{1F469}\u{200D}\u{1F4BB}  fin\r\nlinea dos".utf8))
        let expected = terminal.fullHistoryText

        for width in Array(stride(from: 11, through: 2, by: -1)) + Array(3...12) {
            terminal.resize(columns: width, rows: 4)
            #expect(terminal.fullHistoryText == expected)
            expectValidGrid(terminal)
        }
    }

    @Test("height walks and combined resize sequences conserve full-history text")
    func heightAndCombinedWalksConserveFullHistory() throws {
        var terminal = try #require(Terminal(columns: 9, rows: 4))
        terminal.feed(Array("uno \u{754C}\r\ndos  \r\n\u{1F642} tres\r\ncuatro\r\ncinco".utf8))
        let expected = terminal.fullHistoryText

        for height in [3, 2, 1, 2, 5, 3, 6, 4] {
            terminal.resize(columns: terminal.geometry.columns, rows: height)
            #expect(terminal.fullHistoryText == expected)
            expectValidGrid(terminal)
        }
        for dimensions in [(7, 3), (3, 6), (2, 2), (11, 5), (9, 4)] {
            terminal.resize(columns: dimensions.0, rows: dimensions.1)
            #expect(terminal.fullHistoryText == expected)
            expectValidGrid(terminal)
        }
    }

    @Test("height walks conserve a live prompt block and its semantic invariants")
    func promptedHeightWalkConservesFullHistory() throws {
        var terminal = try #require(Terminal(columns: 9, rows: 4))
        terminal.feed(Array("\u{1B}]133;A;redraw=1\u{7}one\r\ntwo\r\nthree\r\nfour\u{1B}]133;B\u{7}".utf8))
        let expected = terminal.fullHistoryText

        for height in [3, 2, 1, 2, 5, 3, 6, 4] {
            terminal.resize(columns: 9, rows: height)
            #expect(terminal.fullHistoryText == expected, "height \(height)")
            expectSemanticPromptInvariants(terminal, context: "prompted height \(height)")
            expectValidGrid(terminal)
        }
    }

    @Test("a prompt crossing the history seam remains singular through later reflow")
    func promptedSeamRoundTripDoesNotDuplicatePrompt() throws {
        var terminal = try #require(Terminal(columns: 8, rows: 3))
        terminal.feed(Array("\u{1B}]133;A;redraw=1\u{7}PROMPT-A\r\nPROMPT-B\r\nPROMPT-C\u{1B}]133;B\u{7}".utf8))

        terminal.resize(columns: 8, rows: 1)
        terminal.resize(columns: 8, rows: 3)
        #expect(terminal.fullHistoryText.components(separatedBy: "PROMPT-A").count - 1 == 1)
        #expect(terminal.semanticPromptRowsForTesting.filter { $0.stamp == .prompt }.count == 1)

        terminal.resize(columns: 9, rows: 3)
        terminal.feed(Array("\u{1B}]133;A;redraw=1\u{7}PROMPT-NEW\u{1B}]133;B\u{7}".utf8))

        #expect(terminal.fullHistoryText.components(separatedBy: "PROMPT-").count - 1 == 1)
        expectSemanticPromptInvariants(terminal, context: "prompt seam round trip")
        expectValidGrid(terminal)
    }

    @Test("combined resize is exactly height then width")
    func combinedResizeUsesCanonicalOrder() throws {
        var combined = try #require(Terminal(columns: 6, rows: 3))
        combined.feed(Array("abcdefghi\r\nsecond".utf8))
        var sequential = combined

        combined.resize(columns: 4, rows: 2)
        sequential.resize(columns: 6, rows: 2)
        sequential.resize(columns: 4, rows: 2)

        #expect(combined == sequential)
    }

    @Test("height shrink trims filler then retains displaced top rows")
    func heightShrinkTransfersRows() throws {
        // Adapted from kitty_tests/datatypes.py#test_rewrap_simple
        //   (kitty v0.48.2 2cb1d95, body sha256:4f347ba22878).
        //   Divergence: covers that test's row-shrink leg. kitty's LineBuf has no history,
        //   so it asserts the top rows are gone; DanTerm retains them in scrollback, which
        //   is what `scrollbackRowCount` pins here. Pre-existing coverage; annotated
        //   rather than duplicated.
        var filler = try #require(Terminal(columns: 4, rows: 3))
        filler.feed(Array("ab".utf8))
        filler.moveCursor(row: 0, column: 2)
        filler.resize(columns: 4, rows: 1)
        #expect(filler.scrollbackRowCount == 0)
        #expect(filler.screenText == "ab  ")

        var content = try #require(Terminal(columns: 4, rows: 3))
        content.feed(Array("a\r\nb\r\nc".utf8))
        content.resize(columns: 4, rows: 2)
        #expect(content.scrollbackRowCount == 1)
        #expect(content.screenText == "b   \nc   ")
        #expect(content.geometry.cursor == TerminalCursor(row: 1, column: 1, isPendingWrap: false))
    }

    @Test("height growth pulls history only for a bottom-row cursor")
    func heightGrowthEligibility() throws {
        // Adapted from kitty_tests/datatypes.py#test_rewrap_simple
        //   (kitty v0.48.2 2cb1d95, body sha256:4f347ba22878).
        //   Divergence: covers that test's row-growth leg -- content preserved, the added
        //   rows blank. kitty grows into empty lines unconditionally; DanTerm only pulls
        //   history back for a bottom-row cursor, which is the extra case here.
        //   Pre-existing coverage; annotated rather than duplicated.
        var bottom = try #require(Terminal(columns: 4, rows: 2))
        bottom.feed(Array("a\r\nb\r\nc\r\nd".utf8))
        #expect(bottom.scrollbackRowCount == 2)
        bottom.resize(columns: 4, rows: 4)
        #expect(bottom.scrollbackRowCount == 0)
        #expect(bottom.screenText == "a   \nb   \nc   \nd   ")
        #expect(bottom.geometry.cursor?.row == 3)

        var aboveBottom = try #require(Terminal(columns: 4, rows: 2))
        aboveBottom.feed(Array("a\r\nb\r\nc\r\nd".utf8))
        aboveBottom.moveCursor(row: 0, column: 1)
        aboveBottom.resize(columns: 4, rows: 4)
        #expect(aboveBottom.scrollbackRowCount == 2)
        #expect(aboveBottom.screenText == "c   \nd   \n    \n    ")
        #expect(aboveBottom.geometry.cursor?.row == 0)
    }

    @Test("a compact history row becomes full width when pulled into the live grid")
    func heightGrowthMaterializesCompactHistory() throws {
        // Intent: a retained row returning to the viewport accepts mutation at the last column.
        // Why it exists: live-grid algorithms index full-width rows directly, so transferring the
        //   compact allocation without materializing it would trap on the first edge write.
        // Scenario: height growth pulls a short history line back, then output targets its edge.
        var terminal = try #require(Terminal(columns: 8, rows: 1))
        terminal.feed(Array("abc\r\n".utf8))
        terminal.resize(columns: 8, rows: 2)
        terminal.moveCursor(row: 0, column: 7)
        terminal.feed(Array("Z".utf8))

        #expect(terminal.cell(row: 0, column: 7)?.scalars == ["Z"])
        expectValidGrid(terminal)
    }

    @Test("height transfer preserves wrap flags and does not accrete filler blanks")
    func heightTransferPreservesFlagsAndFillerIdentity() throws {
        var wrapped = try #require(Terminal(columns: 4, rows: 2))
        wrapped.feed(Array("abcdefghi".utf8))
        #expect(wrapped.scrollbackRow(at: 0)?.isSoftWrapped == true)
        wrapped.resize(columns: 4, rows: 3)
        #expect(wrapped.scrollbackRowCount == 0)
        #expect(wrapped.geometry.rows.map(\.isSoftWrapped) == [true, true, false])

        var filler = try #require(Terminal(columns: 4, rows: 1))
        filler.feed(Array("x".utf8))
        let history = filler.fullHistoryText
        filler.resize(columns: 4, rows: 4)
        filler.resize(columns: 4, rows: 1)
        #expect(filler.scrollbackRowCount == 0)
        #expect(filler.fullHistoryText == history)

        var blankHistory = try #require(Terminal(columns: 4, rows: 3))
        blankHistory.moveCursor(row: 2, column: 0)
        blankHistory.resize(columns: 4, rows: 1)
        #expect(blankHistory.scrollbackRowCount == 2)
        #expect(blankHistory.scrollbackRow(at: 0)?.isSoftWrapped == false)
        #expect(blankHistory.scrollbackRow(at: 1)?.isSoftWrapped == false)
    }

    @Test("height shrink clamps a displaced cursor to its column and drops a wrap its row took away")
    func heightShrinkClampsDisplacedCursor() throws {
        // The wrap was latched after "Z", which left with row 0; on "ijkl" it would wrap from
        // a cell that never reached the margin (plan/2026-10-02-1848, entry 13).
        var terminal = try #require(Terminal(columns: 4, rows: 3))
        terminal.feed(Array("abcd\r\nefgh\r\nijkl".utf8))
        terminal.moveCursor(row: 0, column: 3)
        terminal.feed(Array("Z".utf8))
        #expect(terminal.geometry.cursor?.isPendingWrap == true)

        terminal.resize(columns: 4, rows: 1)

        #expect(terminal.geometry.cursor == TerminalCursor(row: 0, column: 3, isPendingWrap: false))
        #expect(terminal.scrollbackRowCount == 2)
    }

    @Test("cell anchors follow narrow, wide-tail, spacer, and interior padding cells")
    func cellAnchorsFollowReflowedCells() throws {
        var narrow = try #require(Terminal(columns: 6, rows: 3))
        narrow.feed(Array("abcdef".utf8))
        narrow.moveCursor(row: 0, column: 4)
        narrow.resize(columns: 4, rows: 3)
        #expect(narrow.geometry.cursor == TerminalCursor(row: 0, column: 0, isPendingWrap: false))

        var tail = try #require(Terminal(columns: 6, rows: 3))
        tail.feed(Array("ab\u{754C}c".utf8))
        tail.moveCursor(row: 0, column: 3)
        tail.resize(columns: 3, rows: 3)
        #expect(tail.geometry.cursor == TerminalCursor(row: 0, column: 0, isPendingWrap: false))

        var head = try #require(Terminal(columns: 6, rows: 3))
        head.feed(Array("ab\u{754C}c".utf8))
        head.moveCursor(row: 0, column: 2)
        head.resize(columns: 3, rows: 3)
        #expect(head.geometry.cursor == TerminalCursor(row: 0, column: 0, isPendingWrap: false))

        var spacer = try #require(Terminal(columns: 3, rows: 3))
        spacer.feed(Array("ab\u{754C}".utf8))
        spacer.moveCursor(row: 0, column: 2)
        spacer.resize(columns: 4, rows: 3)
        #expect(spacer.geometry.cursor == TerminalCursor(row: 0, column: 2, isPendingWrap: false))

        var padding = try #require(Terminal(columns: 5, rows: 3))
        padding.feed(Array("a".utf8))
        padding.moveCursor(row: 0, column: 3)
        padding.feed(Array("b".utf8))
        padding.moveCursor(row: 0, column: 1)
        padding.resize(columns: 3, rows: 3)
        #expect(padding.geometry.cursor == TerminalCursor(row: 0, column: 1, isPendingWrap: false))

        var softPadding = try #require(Terminal(columns: 4, rows: 3))
        softPadding.moveCursor(row: 0, column: 2)
        softPadding.feed(Array("abc".utf8))
        softPadding.moveCursor(row: 0, column: 0)
        softPadding.resize(columns: 3, rows: 3)
        #expect(softPadding.geometry.cursor == TerminalCursor(row: 0, column: 0, isPendingWrap: false))

        var writtenSpace = try #require(Terminal(columns: 4, rows: 2))
        writtenSpace.feed(Array("a b".utf8))
        writtenSpace.moveCursor(row: 0, column: 1)
        writtenSpace.resize(columns: 2, rows: 2)
        #expect(writtenSpace.geometry.cursor == TerminalCursor(row: 0, column: 1, isPendingWrap: false))
        #expect(writtenSpace.cell(row: 0, column: 1)?.kind == .narrow)
    }

    @Test("a cursor on a spacer follows its wide pair across the new margin")
    func spacerCursorFollowsPairPushedPastTheNewMargin() throws {
        // Intent: a cursor parked on the blank column a wide character was pushed off follows
        //   that character, including when the new width pushes the pair off a margin again --
        //   so the cursor lands on the pair's new row, not on the blank left behind.
        // Why it exists: the spacer, the head and the tail are three old columns that all
        //   resolve through the one unit the fold carries, and the pair straddling the new
        //   margin is the only case where that unit's row is not the row the walk was on.
        //   Nothing pinned the two together.
        // Scenario: spec-first.
        var terminal = try #require(Terminal(columns: 6, rows: 4))
        terminal.feed(Array("abcde\u{754C}".utf8))
        #expect(terminal.geometry.rows[0].cells[5].kind == .spacerHead)
        terminal.moveCursor(row: 0, column: 5)

        terminal.resize(columns: 3, rows: 4)

        // The refold needs one row more than it had, so its first row scrolls off and the pair
        // sits on the second visible row, one past the spacer the new margin left.
        #expect(terminal.scrollbackRowCount == 1)
        #expect(terminal.geometry.rows[0].cells[2].kind == .spacerHead)
        #expect(terminal.geometry.rows[1].cells[0].kind == .wideHead)
        #expect(terminal.geometry.cursor == TerminalCursor(row: 1, column: 0, isPendingWrap: false))
    }

    @Test("a saved cursor on a spacer follows its wide pair across the new margin")
    func savedSpacerCursorFollowsPairPushedPastTheNewMargin() throws {
        // Intent: the DECSC slot resolves the spacer case exactly as the live cursor does; it
        //   is a passenger of the same refold, not a second resolution path.
        // Why it exists: the saved slot is mapped through a layout the live cursor decided, so
        //   the two can only be shown to agree by parking them on different columns.
        // Scenario: spec-first.
        var terminal = try #require(Terminal(columns: 6, rows: 4))
        terminal.feed(Array("abcde\u{754C}".utf8))
        terminal.moveCursor(row: 0, column: 5)
        terminal.feed(Array("\u{1B}7".utf8))
        terminal.moveCursor(row: 0, column: 0)

        terminal.resize(columns: 3, rows: 4)
        terminal.feed(Array("\u{1B}8".utf8))

        // Two rows lower than the live-cursor case above, because the live cursor is what
        // decides the layout: parked at the line's head it holds the refold's first row in the
        // viewport, so nothing scrolls off and the pair keeps its absolute row.
        #expect(terminal.scrollbackRowCount == 0)
        #expect(terminal.geometry.cursor == TerminalCursor(row: 2, column: 0, isPendingWrap: false))
    }

    @Test("a cursor parked past a short line keeps its distance from the text, folded at the new width")
    func trailingPaddingAnchorKeepsItsDistance() throws {
        // Intent: the blanks between a line's text and a parked cursor are folded like cells,
        //   so the cursor stays the same number of cells past the text at every width -- on a
        //   new row when the old row cannot hold them (the audit's REFLOW-1 accepted change).
        // Why it exists: the old anchor carried the distance as a scalar and clamped it into
        //   the last column, which is the clamp that parked cursors on committed text.
        var terminal = try #require(Terminal(columns: 6, rows: 2))
        terminal.feed(Array("ab".utf8))
        terminal.moveCursor(row: 0, column: 4)

        terminal.resize(columns: 5, rows: 2)
        #expect(terminal.geometry.cursor == TerminalCursor(row: 0, column: 4, isPendingWrap: false))
        terminal.resize(columns: 3, rows: 2)
        #expect(terminal.geometry.cursor == TerminalCursor(row: 1, column: 1, isPendingWrap: false))
        #expect(terminal.geometry.rows[0].isSoftWrapped == true)
        #expect(terminal.scrollbackRowCount == 0)
        #expect(terminal.fullHistoryText == "ab")

        var empty = try #require(Terminal(columns: 6, rows: 2))
        empty.moveCursor(row: 0, column: 5)
        empty.resize(columns: 3, rows: 2)
        #expect(empty.geometry.cursor == TerminalCursor(row: 1, column: 2, isPendingWrap: false))
        #expect(empty.fullHistoryText == "")
    }

    @Test("pending-wrap boundary anchors become interior or remain pending at a row end")
    func boundaryAnchorFollowsReflowBoundary() throws {
        var wider = try #require(Terminal(columns: 6, rows: 3))
        wider.feed(Array("abcdef".utf8))
        wider.resize(columns: 8, rows: 3)
        #expect(wider.geometry.cursor == TerminalCursor(row: 0, column: 6, isPendingWrap: false))

        var narrower = try #require(Terminal(columns: 6, rows: 3))
        narrower.feed(Array("abcdef".utf8))
        narrower.resize(columns: 3, rows: 3)
        #expect(narrower.geometry.cursor == TerminalCursor(row: 0, column: 2, isPendingWrap: true))
    }

    @Test("a squeezed-out trailing-blank cursor defers its wrap instead of eating a cell")
    func trailingBlankAnchorDefersWrapWhenContentFillsRow() throws {
        // Intent: when the cursor rests on the blank just past the end of a line and a
        //   narrow removes that blank, the cursor keeps meaning "after the text" -- as a
        //   deferred wrap on the last column -- rather than sliding back onto the last
        //   character.
        // Why it exists: the trailing-padding anchor clamps its column to the right margin,
        //   and when the reflowed content fills the row exactly that clamp lands on
        //   committed output. Nothing downstream can tell that apart from the cursor
        //   legitimately sitting there, so the next printed scalar silently destroys a
        //   character. Sibling anchor tests miss it: they either start from a pending-wrap
        //   cursor or clamp onto a blank, where the same bug is harmless.
        // Scenario: found while replaying WezTerm issue 2162 (see
        //   TerminalWezTermAdaptedTests). Typing at a shell prompt after narrowing the
        //   window overwrote the final character of the prompt line.
        var terminal = try #require(Terminal(columns: 20, rows: 4))
        terminal.feed(Array("some long long text".utf8))
        #expect(terminal.geometry.cursor == TerminalCursor(row: 0, column: 19, isPendingWrap: false))

        terminal.resize(columns: 19, rows: 4)

        #expect(terminal.geometry.cursor == TerminalCursor(row: 0, column: 18, isPendingWrap: true))

        // The behavioral consequence, and the reason this is a bug rather than a
        // representation quibble: printing must not overwrite committed output.
        terminal.feed(Array("X".utf8))
        #expect(terminal.geometry.rows[0].isSoftWrapped == true)
        #expect(terminal.fullHistoryText == "some long long textX")

        // A cursor parked further past the text keeps that distance as folded cells, with no
        // deferred wrap: it lands on a blank, and `trailingPaddingAnchorKeepsItsDistance`
        // pins that neighboring case.
        var padded = try #require(Terminal(columns: 6, rows: 2))
        padded.feed(Array("ab".utf8))
        padded.moveCursor(row: 0, column: 5)
        padded.resize(columns: 4, rows: 2)
        #expect(padded.geometry.cursor == TerminalCursor(row: 1, column: 1, isPendingWrap: false))
    }

    @Test("width shrink preserves trailing blanks by displacing content")
    func widthShrinkPreservesTrailingBlanksAndRoundTrips() throws {
        // Intent: narrowing preserves never-written rows and widening restores the exact layout.
        // Why it exists: consuming trailing blanks makes width reflow lossy and requires later
        //   resize calls to remember the destroyed layout.
        // Scenario: one full row above two blank rows wraps once at the narrow width.
        var terminal = try #require(Terminal(columns: 6, rows: 3))
        terminal.feed(Array("abcdef".utf8))
        let screen = terminal.screenText
        let cursor = terminal.geometry.cursor
        let scrollbackRows = terminal.scrollbackRowCount

        terminal.resize(columns: 4, rows: 3)

        #expect(terminal.scrollbackRowCount == 1)
        #expect(terminal.screenText == "ef  \n    \n    ")

        terminal.resize(columns: 6, rows: 3)

        #expect(terminal.screenText == screen)
        #expect(terminal.geometry.cursor == cursor)
        #expect(terminal.scrollbackRowCount == scrollbackRows)
        expectValidGrid(terminal)
    }

    @Test("a width round trip preserves a Codex composer viewport above the bottom")
    func widthRoundTripPreservesCodexComposerViewport() throws {
        // Intent: consecutive width changes preserve the primary viewport, cursor attachment,
        //   and history/live seam when the cursor starts above the bottom row.
        // Why it exists: the Codex composer incident showed that narrowing consumed unwritten
        //   trailing rows, then widening pulled retained history into their place and left a
        //   stale shifted composer after Codex redrew at its original coordinates.
        // Scenario: a 10x6 viewport has retained transcript, two full live rows, a composer,
        //   and three never-written rows before a 10 -> 5 -> 10 resize round trip.
        var terminal = try #require(Terminal(columns: 10, rows: 6))
        terminal.feed(Array("history-0\r\nhistory-1\r\nhistory-2\r\nhistory-3\r\nhistory-4\r\nhistory-5\r\n".utf8))
        terminal.feed(Array("\u{001B}[2J".utf8))
        terminal.moveCursor(row: 0, column: 0)
        terminal.feed(Array("ABCDEFGHIJ".utf8))
        terminal.moveCursor(row: 1, column: 0)
        terminal.feed(Array("KLMNOPQRST".utf8))
        terminal.moveCursor(row: 2, column: 0)
        terminal.feed(Array("compose".utf8))

        let viewport = terminal.screenText
        let cursor = terminal.geometry.cursor
        let scrollbackRows = terminal.scrollbackRowCount
        let structure = terminal.rowStructure
        let fullHistory = terminal.fullHistoryText
        #expect(scrollbackRows > 0)

        terminal.resize(columns: 5, rows: 6)
        terminal.resize(columns: 10, rows: 6)

        #expect(terminal.screenText == viewport)
        #expect(terminal.geometry.cursor == cursor)
        #expect(terminal.scrollbackRowCount == scrollbackRows)
        #expect(terminal.rowStructure == structure)
        #expect(terminal.fullHistoryText == fullHistory)
        expectValidGrid(terminal)
    }

    @Test("a multi-step width walk restores the layout, the history and a padding cursor")
    func multiStepWidthWalkRestoresLayoutAndHistory() throws {
        var terminal = try makeComposerFixture()
        terminal.moveCursor(row: 2, column: 9)
        let viewport = terminal.screenText
        let scrollbackRows = terminal.scrollbackRowCount
        let fullHistory = terminal.fullHistoryText

        for width in [7, 5, 8, 10] {
            terminal.resize(columns: width, rows: 6)
            #expect(terminal.fullHistoryText == fullHistory, "width \(width)")
            #expect(terminal.viewportText.contains("compose"), "width \(width)")
            #expect(terminal.geometry.cursor != nil, "width \(width)")
            expectValidGrid(terminal)
        }

        #expect(terminal.screenText == viewport)
        #expect(terminal.geometry.cursor == TerminalCursor(row: 2, column: 9, isPendingWrap: false))
        #expect(terminal.scrollbackRowCount == scrollbackRows)
    }

    @Test("viewport navigation survives widening while the live layout round trips")
    func viewportNavigationPreservesBrowsingAnchorAcrossWiden() throws {
        var terminal = try makeComposerFixture()
        let liveScreen = terminal.screenText
        let liveStructure = terminal.rowStructure
        let liveHistoryRows = terminal.scrollbackRowCount
        let fullHistory = terminal.fullHistoryText
        terminal.resize(columns: 5, rows: 6)
        terminal.scroll(toTopRow: 0)
        #expect(terminal.scrollProjection.isFollowing == false)

        terminal.resize(columns: 10, rows: 6)

        #expect(terminal.scrollProjection.isFollowing == false)
        #expect(terminal.viewportText.contains("history-0"))
        #expect(terminal.rowStructure == liveStructure)
        #expect(terminal.scrollbackRowCount == liveHistoryRows)
        #expect(terminal.fullHistoryText == fullHistory)
        var following = terminal
        following.scrollToBottom()
        #expect(following.screenText == liveScreen)
        expectValidGrid(terminal)
    }

    @Test("cursor visibility removes only trailing blanks and widening fills their rows from history")
    func cursorVisibilityClampDefinesResidualBlankLoss() throws {
        // Intent: a cursor above wrapping content removes only the trailing blanks that would
        //   hide it, and a later widen fills exactly those lost rows from retained history.
        // Why it exists: structural blank preservation has one deliberate lossy edge. Without
        //   this boundary test, the cursor clamp could discard content or preserve hidden blanks.
        // Scenario: two live full rows and three trailing blanks sit below retained short lines;
        //   the cursor returns to the first row before a 6 -> 3 -> 6 width round trip.
        var terminal = try #require(Terminal(columns: 6, rows: 5))
        terminal.feed(Array("h0\r\nh1\r\nh2\r\nh3\r\nh4\r\nh5\r\n".utf8))
        terminal.feed(Array("\u{001B}[2J".utf8))
        terminal.moveCursor(row: 0, column: 0)
        terminal.feed(Array("abcdef".utf8))
        terminal.moveCursor(row: 1, column: 0)
        terminal.feed(Array("ghijkl".utf8))
        terminal.moveCursor(row: 0, column: 0)
        let historyRows = terminal.scrollbackRowCount
        let fullHistory = terminal.fullHistoryText

        terminal.resize(columns: 3, rows: 5)

        #expect(terminal.scrollbackRowCount == historyRows)
        #expect(terminal.screenText == "abc\ndef\nghi\njkl\n   ")
        #expect(terminal.geometry.cursor == TerminalCursor(row: 0, column: 0, isPendingWrap: false))

        terminal.resize(columns: 6, rows: 5)

        #expect(terminal.scrollbackRowCount == historyRows - 2)
        #expect(terminal.screenText == "h0    \nh1    \nabcdef\nghijkl\n      ")
        #expect(terminal.fullHistoryText == fullHistory)
        #expect(terminal.geometry.cursor == TerminalCursor(row: 2, column: 0, isPendingWrap: false))
        expectValidGrid(terminal)
    }

    @Test("a primary width round trip restores behind alternate-screen output")
    func primaryWidthRoundTripBehindAlternateScreen() throws {
        var terminal = try makeComposerFixture()
        let viewport = terminal.screenText
        let cursor = terminal.geometry.cursor
        let scrollbackRows = terminal.scrollbackRowCount
        let fullHistory = terminal.fullHistoryText

        terminal.feed(Array("\u{001B}[?1047h".utf8))
        terminal.resize(columns: 5, rows: 6)
        terminal.feed(Array("alternate output".utf8))
        terminal.resize(columns: 10, rows: 6)
        terminal.moveCursor(row: 2, column: 7)
        terminal.feed(Array("\u{001B}[?1047l".utf8))

        #expect(terminal.screenText == viewport)
        #expect(terminal.geometry.cursor == cursor)
        #expect(terminal.scrollbackRowCount == scrollbackRows)
        #expect(terminal.fullHistoryText == fullHistory)
        expectValidGrid(terminal)
    }

    @Test("widen after full eviction pads blanks without resurrecting history")
    func widthWidenAfterEvictionPreservesRetainedContent() throws {
        var terminal = try makeComposerFixture()
        terminal.resize(columns: 3, rows: 6)
        terminal.evictScrollbackRowsForTesting(Int.max)
        let retainedHistory = terminal.fullHistoryText

        terminal.resize(columns: 10, rows: 6)

        #expect(terminal.fullHistoryText == retainedHistory)
        #expect(terminal.viewportText.contains("compose"))
        #expect(terminal.viewportText.contains("history-0") == false)
        #expect(terminal.geometry.rows.count == 6)
        expectValidGrid(terminal)
    }

    @Test("continuation growth above the cursor preserves its trailing blank")
    func widthShrinkDisplacesAllGrowthAndRoundTrips() throws {
        // Intent: every continuation added above the cursor displaces content while the one
        //   never-written row below it remains layout data.
        // Why it exists: deriving padding from cursor distance consumes blanks during shrink
        //   and loses the layout that a later widen must reconstruct.
        // Scenario: two full hard lines above a cursor each gain a continuation
        //   row when the viewport narrows from six columns to three, then fold back exactly.
        var terminal = try #require(Terminal(columns: 6, rows: 4))
        terminal.feed(Array("abcdef\r\nghijkl\r\nm".utf8))
        #expect(terminal.geometry.cursor?.row == 2)
        let screen = terminal.screenText
        let cursor = terminal.geometry.cursor
        let scrollbackRows = terminal.scrollbackRowCount

        terminal.resize(columns: 3, rows: 4)

        #expect(terminal.scrollbackRowCount == 2)
        #expect(terminal.screenText == "ghi\njkl\nm  \n   ")
        #expect(terminal.geometry.cursor?.row == 2)

        terminal.resize(columns: 6, rows: 4)

        #expect(terminal.screenText == screen)
        #expect(terminal.geometry.cursor == cursor)
        #expect(terminal.scrollbackRowCount == scrollbackRows)
        expectValidGrid(terminal)
    }

    @Test("post-clear shrink keeps history out and overflow shrink moves only top rows")
    func widthShrinkViewportBoundaries() throws {
        var cleared = try #require(Terminal(columns: 4, rows: 2))
        cleared.feed(Array("a\r\nb\r\nc".utf8))
        cleared.feed(Array("\u{001B}[2J".utf8))
        #expect(cleared.scrollbackRowCount == 1)
        cleared.resize(columns: 2, rows: 2)
        #expect(cleared.scrollbackRowCount == 1)
        #expect(cleared.screenText == "  \n  ")

        var overflow = try #require(Terminal(columns: 6, rows: 2))
        overflow.feed(Array("top\r\nabcdef".utf8))
        overflow.resize(columns: 3, rows: 2)
        #expect(overflow.scrollbackRowCount == 1)
        #expect(overflow.scrollbackRow(at: 0)?.isSoftWrapped == false)
        #expect(overflow.screenText == "abc\ndef")
    }

    @Test("odd and even widths create and remove spacer heads without splitting wide cells")
    func spacerRoundTripAcrossWidths() throws {
        var terminal = try #require(Terminal(columns: 4, rows: 3))
        terminal.feed(Array("ab\u{754C}c".utf8))
        let expected = terminal.fullHistoryText

        terminal.resize(columns: 3, rows: 3)
        #expect(terminal.geometry.rows[0].cells.last?.kind == .spacerHead)
        expectValidGrid(terminal)
        terminal.resize(columns: 4, rows: 3)
        #expect(terminal.geometry.rows[0].cells.map(\.kind) == [
            .narrow, .narrow, .wideHead, .wideTail,
        ])
        #expect(terminal.fullHistoryText == expected)
        expectValidGrid(terminal)

        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        var cluster = try #require(Terminal(columns: 6, rows: 3))
        cluster.feed(Array(("a" + family + "b").utf8))
        cluster.resize(columns: 2, rows: 3)
        #expect(cluster.scrollbackRowCount == 2)
        #expect(cluster.scrollbackRow(at: 0)?.cells.last?.kind == .spacerHead)
        #expect(
            cluster.scrollbackRow(at: 1)?.cells[0].scalars
                == TerminalScalars(family.unicodeScalars)
        )
        expectValidGrid(cluster)
    }

    @Test("history pulled back above a wide-wrap spacer goes back to history whole")
    func pulledWideWrapRowsReturnToHistoryWhole() throws {
        // Intent: a row that height growth pulls out of history comes back in the live grid's
        //   form, so pushing it into history again keeps the line's text and wide pairs.
        // Why it exists: the pull handed back each row as history paints it, with the spacer
        //   before a wide head stored as a cell. A later shrink admitted that spacer to a
        //   record with no wide head yet, which fails a debug assertion in the store.
        // Scenario: plan/2026-10-02-1848/FU9.
        var terminal = try #require(Terminal(columns: 8, rows: 4))
        terminal.feed(Array("\u{1B}[3;1Habcde\u{3042}".utf8))
        terminal.feed(Array("\u{1B}[3;1Habcde\u{3042}".utf8))
        terminal.feed(Array("\u{3042}".utf8))
        let expected = terminal.fullHistoryText

        terminal.resize(columns: 3, rows: 1)
        terminal.resize(columns: 3, rows: 6)
        #expect(terminal.geometry.rows[3].cells.map(\.kind) == [.narrow, .narrow, .spacerHead])
        terminal.feed(Array("\u{1B}[5;1H".utf8))
        terminal.resize(columns: 7, rows: 1)

        #expect(terminal.fullHistoryText == expected)
        expectValidGrid(terminal)
    }

    @Test("a height pull that cuts history before a wide head leaves history as admission does")
    func heightPullBeforeWideHeadLeavesAdmissionForm() throws {
        // Intent: history above a pull-back cut looks the same as history that never had rows
        //   pulled out of it, when the cut lands on a wide head the row above deferred.
        // Why it exists: the cut left the row above one cell short with no pending margin, a
        //   form admission never makes, so its margin lost its spacer and a later overwrite
        //   of the wide head moved the text one column.
        // Scenario: the review of 3c3b3125, repro A.
        let bytes = Array("abcdefg\u{3042}xy\r\nq".utf8)
        var pulled = try #require(Terminal(columns: 8, rows: 1))
        pulled.feed(bytes)
        pulled.resize(columns: 8, rows: 2)
        var fresh = try #require(Terminal(columns: 8, rows: 2))
        fresh.feed(bytes)
        #expect(pulled.rowStructure == fresh.rowStructure)

        for index in [0, 1] {
            var terminal = index == 0 ? pulled : fresh
            terminal.feed(Array("\u{1B}[1;1HZ".utf8))
            terminal.resize(columns: 8, rows: 1)
            if index == 0 { pulled = terminal } else { fresh = terminal }
        }
        #expect(pulled.fullHistoryText == fresh.fullHistoryText)
        expectValidGrid(pulled)
    }

    @Test("a width pull that cuts history before a wide head leaves history as admission does")
    func widthPullBeforeWideHeadLeavesAdmissionForm() throws {
        // Intent: the width change's pull-back of the open tail's last row leaves the same
        //   history admission would, when the row it pulls starts with a deferred wide head.
        // Why it exists: as in the height case, the cut dropped the pending margin, so the
        //   blank before the overwritten wide head read as nothing, and a later resize that
        //   refolded it gave the text a column it did not have before.
        // Scenario: the review of 3c3b3125, repro B.
        var terminal = try #require(Terminal(columns: 3, rows: 5))
        terminal.feed(Array("\u{1B}[99;1Habcdefg\u{3042}xy".utf8))
        terminal.resize(columns: 8, rows: 1)
        terminal.feed(Array("\u{1B}[2;1HZ".utf8))
        // The four blank rows above the text are the ones the 3x5 start pushed into history.
        // `Z` replaced the wide head, so the blank its wide wrap skipped is now content.
        #expect(terminal.fullHistoryText == "\n\n\n\nabcdefg Z xy")

        let before = terminal.fullHistoryText
        terminal.resize(columns: 6, rows: 6)
        #expect(terminal.fullHistoryText == before)
        expectValidGrid(terminal)
    }

    @Test("a history line a display erase ends folds like a hard-ended row")
    func eraseEndedHistoryLineFoldsToItsVisibleExtent() throws {
        // Intent: when a display erase ends the line history is still printing, the line's
        //   last row folds to its visible extent at any width, as it would if it had scrolled
        //   off hard-ended.
        // Why it exists: the open line kept its soft-wrapped row measured to full width, so
        //   never-written blanks stayed cells and a narrower width folded them into extra
        //   blank rows. A replica built by state sync admits the row hard-ended and does not.
        // Scenario: plan/2026-10-02-1848/FU12.
        var source = try #require(Terminal(columns: 6, rows: 1))
        source.feed(Array("\u{1B}[2;6H\u{3042}\u{3042}\u{1B}[2J\u{3042}\u{3042}".utf8))
        let sync = source.stateSynchronization
        var replica = try #require(Terminal(columns: sync.columns, rows: sync.rows))
        replica.feed(sync.bytes)

        source.resize(columns: 3, rows: 2)
        replica.resize(columns: 3, rows: 2)

        // The erased line is one blank row; the second line folds to `    ああ` at width 3.
        #expect(source.scrollbackRowCount == 2)
        #expect(source.rowStructure == replica.rowStructure)
        #expect(source.fullHistoryText == replica.fullHistoryText)
        expectValidGrid(source)
    }

    @Test("a refolded history line a display erase ends keeps its hard end across a resize")
    func eraseEndedRefoldedLineKeepsItsHardEnd() throws {
        // Intent: the same rule for a line whose last row a refold left in history with
        //   colored text: after the erase ends it, a resize folds it like a replica's copy.
        // Why it exists: the full-width row kept a cell past its visible extent, so the next
        //   width folded it into a soft-wrapped row the replica ends hard.
        // Scenario: the review of 883e8e99, repro 2 of plan/2026-10-02-1848/FU12.
        var source = try #require(Terminal(columns: 5, rows: 1))
        source.feed(Array("\u{1B}[31ma\u{3042}ba\u{3042}b".utf8))
        source.resize(columns: 9, rows: 5)
        source.resize(columns: 6, rows: 4)
        source.feed(Array("\u{1B}[2J".utf8))
        let sync = source.stateSynchronization
        var replica = try #require(Terminal(columns: sync.columns, rows: sync.rows))
        replica.feed(sync.bytes)

        source.resize(columns: 5, rows: 4)
        replica.resize(columns: 5, rows: 4)

        #expect(source.rowStructure == replica.rowStructure)
        #expect(source.fullHistoryText == replica.fullHistoryText)
        expectValidGrid(source)
    }

    @Test("width growth pulls reflowed history into the viewport")
    func widthGrowthPullsHistory() throws {
        var terminal = try #require(Terminal(columns: 4, rows: 2))
        terminal.feed(Array("abcdefgh".utf8))
        terminal.feed(Array("ij".utf8))
        #expect(terminal.scrollbackRowCount == 1)

        terminal.resize(columns: 8, rows: 2)

        #expect(terminal.scrollbackRowCount == 0)
        #expect(terminal.screenText == "abcdefgh\nij      ")
    }

    @Test("effective resize recovers an adjacent cluster and preserves partial parser input")
    func effectiveResizeStreamSemantics() throws {
        var utf8 = try #require(Terminal(columns: 4, rows: 2))
        utf8.feed([0xE7, 0x95])
        utf8.resize(columns: 5, rows: 2)
        utf8.feed([0x8C])
        #expect(utf8.cell(row: 0, column: 0)?.scalars == ["\u{754C}".unicodeScalars.first!])

        var csi = try #require(Terminal(columns: 4, rows: 2))
        csi.feed(Array("x\u{001B}[2;".utf8))
        csi.resize(columns: 5, rows: 3)
        csi.feed(Array("5Hq".utf8))
        #expect(csi.cell(row: 1, column: 4)?.scalars == ["q".unicodeScalars.first!])

        var cluster = try #require(Terminal(columns: 4, rows: 2))
        cluster.feed(Array("a".utf8))
        cluster.resize(columns: 5, rows: 2)
        cluster.feed(Array("\u{0301}".utf8))
        #expect(cluster.cell(row: 0, column: 0)?.scalars == ["a", "\u{0301}"])
    }

    @Test("interleaved random resize and input preserves a valid grid")
    func resizeFuzzMaintainsGridValidity() throws {
        let alphabet: [UInt8] = Array("ab \u{754C}\u{1F642}\r\n\u{001B}[2J".utf8)
        for seed in UInt64(1)...128 {
            var generator = SeededByteGenerator(state: seed)
            var terminal = try #require(Terminal(columns: 7, rows: 3))
            for _ in 0..<128 {
                if generator.nextByte().isMultiple(of: 4) {
                    let history = terminal.fullHistoryText
                    terminal.resize(
                        columns: Int(generator.nextByte() % 10),
                        rows: Int(generator.nextByte() % 6)
                    )
                    #expect(terminal.fullHistoryText == history)
                } else {
                    terminal.feed([alphabet[Int(generator.nextByte()) % alphabet.count]])
                }
                expectValidGrid(terminal)
            }
            terminal.feed([0x18, 0x7C])
            #expect(terminal.screenText.contains("|"))
        }
    }

    private func makeComposerFixture() throws -> Terminal {
        var terminal = try #require(Terminal(columns: 10, rows: 6))
        terminal.feed(Array("history-0\r\nhistory-1\r\nhistory-2\r\nhistory-3\r\nhistory-4\r\nhistory-5\r\n".utf8))
        terminal.feed(Array("\u{001B}[2J".utf8))
        terminal.moveCursor(row: 0, column: 0)
        terminal.feed(Array("ABCDEFGHIJ".utf8))
        terminal.moveCursor(row: 1, column: 0)
        terminal.feed(Array("KLMNOPQRST".utf8))
        terminal.moveCursor(row: 2, column: 0)
        terminal.feed(Array("compose".utf8))
        return terminal
    }
}
