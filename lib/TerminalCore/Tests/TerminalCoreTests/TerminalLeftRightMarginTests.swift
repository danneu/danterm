// Proves DECLRMM (mode 69) and DECSLRM: the parse, the resets, and every operation the
// scrolling rectangle limits.
//
// The scroll-region suites pin the top and bottom margins at full width; this file owns what
// changes once the left and right margins narrow. Ports from libvterm and wezterm name their
// upstream case. Cases the corpora do not cover follow xterm, the plan's authority
// (plan/2026-10-02-1848).
import Testing

@testable import TerminalCore

/// Locks the left/right margins to xterm's behavior on every path the rectangle governs.
struct TerminalLeftRightMarginTests {
    // MARK: - Parse, report, and reset

    @Test("CSI s is DECSLRM only while DECLRMM is set")
    func csiSDependsOnMode() throws {
        var terminal = try #require(Terminal(columns: 6, rows: 3))
        terminal.feed(Array("\u{1B}[2;3H\u{1B}[s\u{1B}[2;4s".utf8))
        #expect(Self.marginReport(terminal) == "1;6s")
        #expect(terminal.geometry.cursor == TerminalCursor(row: 1, column: 2, isPendingWrap: false))

        // A bare CSI s under the mode is DECSLRM with defaults: full width, cursor home. It
        // does not overwrite the slot SCOSC filled above.
        terminal.feed(Array("\u{1B}[?69h\u{1B}[3;3H\u{1B}[s".utf8))
        #expect(Self.marginReport(terminal) == "1;6s")
        #expect(terminal.geometry.cursor == TerminalCursor(row: 0, column: 0, isPendingWrap: false))
        terminal.feed(Array("\u{1B}[u".utf8))
        #expect(terminal.geometry.cursor == TerminalCursor(row: 1, column: 2, isPendingWrap: false))
    }

    @Test("DECSLRM defaults and clamps its edges, ignores an invalid pair, and homes to the origin")
    func decslrmParse() throws {
        var terminal = try #require(Terminal(columns: 8, rows: 4))
        terminal.feed(Array("\u{1B}[?69h\u{1B}[3;2H\u{1B}[0;0s".utf8))
        #expect(Self.marginReport(terminal) == "1;8s")
        #expect(terminal.geometry.cursor == TerminalCursor(row: 0, column: 0, isPendingWrap: false))

        terminal.feed(Array("\u{1B}[3;5H\u{1B}[2;20s".utf8))
        #expect(Self.marginReport(terminal) == "2;8s")
        #expect(terminal.geometry.cursor == TerminalCursor(row: 0, column: 0, isPendingWrap: false))

        for invalid in ["\u{1B}[5;5s", "\u{1B}[6;3s"] {
            terminal.feed(Array("\u{1B}[3;5H\(invalid)".utf8))
            #expect(Self.marginReport(terminal) == "2;8s")
            #expect(terminal.geometry.cursor == TerminalCursor(row: 2, column: 4, isPendingWrap: false))
        }

        terminal.feed(Array("\u{1B}[?6h".utf8))
        #expect(terminal.geometry.cursor == TerminalCursor(row: 0, column: 1, isPendingWrap: false))
        terminal.feed(Array("\u{1B}[3;6s".utf8))
        #expect(Self.marginReport(terminal) == "3;6s")
        #expect(terminal.geometry.cursor == TerminalCursor(row: 0, column: 2, isPendingWrap: false))
    }

    @Test("DECRQM and DECRQSS report the mode and the margins")
    func reports() throws {
        var terminal = try #require(Terminal(columns: 8, rows: 4))
        #expect(Self.reply(&terminal, "\u{1B}[?69$p") == "\u{1B}[?69;2$y")
        #expect(Self.reply(&terminal, "\u{1B}P$qs\u{1B}\\") == "\u{1B}P1$r1;8s\u{1B}\\")
        terminal.feed(Array("\u{1B}[?69h\u{1B}[2;5s".utf8))
        #expect(Self.reply(&terminal, "\u{1B}[?69$p") == "\u{1B}[?69;1$y")
        #expect(Self.reply(&terminal, "\u{1B}P$qs\u{1B}\\") == "\u{1B}P1$r2;5s\u{1B}\\")

        // The status re-establishes the margins it reports.
        var replayed = try #require(Terminal(columns: 8, rows: 4))
        replayed.feed(Array("\u{1B}[?69h\u{1B}[2;5s".utf8))
        #expect(Self.marginReport(replayed) == "2;5s")
    }

    @Test("every reset restores full-width margins, and only DECSTR and RIS reset the mode")
    func resetsRestoreFullWidth() throws {
        // Intent: pin plan/2026-10-02-1848/I1 for every reset the plan names.
        // Why it exists: margins that survive a reset would clip a program that never set them.
        // Scenario: each reset runs against margins narrowed to columns 2 through 5.
        var terminal = try #require(Terminal(columns: 8, rows: 4))
        terminal.feed(Array("\u{1B}[?69h\u{1B}[2;5s\u{1B}[2;3H\u{1B}[?69l".utf8))
        #expect(Self.marginReport(terminal) == "1;8s")
        #expect(Self.modeStatus(terminal) == 2)
        #expect(terminal.geometry.cursor == TerminalCursor(row: 1, column: 2, isPendingWrap: false))
        terminal.feed(Array("\u{1B}[?69h".utf8))
        #expect(Self.marginReport(terminal) == "1;8s")

        terminal.feed(Array("\u{1B}[2;5s\u{1B}#8".utf8))
        #expect(Self.marginReport(terminal) == "1;8s")
        #expect(Self.modeStatus(terminal) == 1)

        terminal.feed(Array("\u{1B}[2;5s\u{1B}[!p".utf8))
        #expect(Self.marginReport(terminal) == "1;8s")
        #expect(Self.modeStatus(terminal) == 2)

        terminal.feed(Array("\u{1B}[?69h\u{1B}[2;5s\u{1B}c".utf8))
        #expect(Self.marginReport(terminal) == "1;8s")
        #expect(Self.modeStatus(terminal) == 2)

        terminal.feed(Array("\u{1B}[?69h\u{1B}[2;5s".utf8))
        terminal.resize(columns: 9, rows: 4)
        #expect(Self.marginReport(terminal) == "1;9s")
        #expect(Self.modeStatus(terminal) == 1)

        // DECSC does not save the margins, and the alternate screen does not change them.
        terminal.feed(Array("\u{1B}[2;5s\u{1B}7\u{1B}[s\u{1B}8".utf8))
        #expect(Self.marginReport(terminal) == "1;9s")
        terminal.feed(Array("\u{1B}[2;5s\u{1B}[?1049h".utf8))
        #expect(Self.marginReport(terminal) == "2;5s")
        terminal.feed(Array("\u{1B}[?1049l".utf8))
        #expect(Self.marginReport(terminal) == "2;5s")
    }

    // MARK: - Scrolling inside the rectangle

    @Test("SU and SD move only the rectangle, and a narrow scroll adds no history")
    func scrollUpAndDown() throws {
        var terminal = try Self.labeled()
        terminal.feed(Array("\u{1B}[?69h\u{1B}[2;4s\u{1B}[1;3r\u{1B}[4;1H\u{1B}[S".utf8))
        #expect(terminal.screenText == "AGHIE\nFLMNJ\nK   O\nPQRST")
        #expect(terminal.scrollbackRowCount == 0)
        expectValidGrid(terminal)

        terminal.feed(Array("\u{1B}[T".utf8))
        #expect(terminal.screenText == "A   E\nFGHIJ\nKLMNO\nPQRST")
        expectValidGrid(terminal)

        // The same scroll at full width still adds to history.
        terminal.feed(Array("\u{1B}[?69l\u{1B}[S".utf8))
        #expect(terminal.scrollbackRowCount == 1)
    }

    @Test("LF and RI scroll at a margin only when the cursor column is inside the margins")
    func lineFeedAndReverseIndexHonorColumns() throws {
        let setup = "\u{1B}[?69h\u{1B}[2;4s\u{1B}[1;3r"

        var outsideLF = try Self.labeled()
        outsideLF.feed(Array("\(setup)\u{1B}[3;1H\n".utf8))
        #expect(outsideLF.screenText == Self.labeledText)
        #expect(outsideLF.geometry.cursor == TerminalCursor(row: 2, column: 0, isPendingWrap: false))

        var insideLF = try Self.labeled()
        insideLF.feed(Array("\(setup)\u{1B}[3;3H\n".utf8))
        #expect(insideLF.screenText == "AGHIE\nFLMNJ\nK   O\nPQRST")
        #expect(insideLF.geometry.cursor == TerminalCursor(row: 2, column: 2, isPendingWrap: false))

        var outsideRI = try Self.labeled()
        outsideRI.feed(Array("\(setup)\u{1B}[1;1H\u{1B}M".utf8))
        #expect(outsideRI.screenText == Self.labeledText)
        #expect(outsideRI.geometry.cursor == TerminalCursor(row: 0, column: 0, isPendingWrap: false))

        var insideRI = try Self.labeled()
        insideRI.feed(Array("\(setup)\u{1B}[1;2H\u{1B}M".utf8))
        #expect(insideRI.screenText == "A   E\nFBCDJ\nKGHIO\nPQRST")
        #expect(insideRI.geometry.cursor == TerminalCursor(row: 0, column: 1, isPendingWrap: false))
    }

    @Test("IL and DL act inside the rectangle, end on the left margin, and do nothing outside it")
    func lineEditsInsideTheRectangle() throws {
        var inserted = try Self.labeled()
        inserted.feed(Array("\u{1B}[?69h\u{1B}[2;4s\u{1B}[2;3H\u{1B}[L".utf8))
        #expect(inserted.screenText == "ABCDE\nF   J\nKGHIO\nPLMNT")
        #expect(inserted.geometry.cursor == TerminalCursor(row: 1, column: 1, isPendingWrap: false))
        #expect(inserted.scrollbackRowCount == 0)

        var deleted = try Self.labeled()
        deleted.feed(Array("\u{1B}[?69h\u{1B}[2;4s\u{1B}[2;3H\u{1B}[M".utf8))
        #expect(deleted.screenText == "ABCDE\nFLMNJ\nKQRSO\nP   T")
        #expect(deleted.geometry.cursor == TerminalCursor(row: 1, column: 1, isPendingWrap: false))

        for sequence in ["\u{1B}[L", "\u{1B}[M"] {
            var outsideColumn = try Self.labeled()
            outsideColumn.feed(Array("\u{1B}[?69h\u{1B}[2;4s\u{1B}[2;1H\(sequence)".utf8))
            #expect(outsideColumn.screenText == Self.labeledText)
            #expect(outsideColumn.geometry.cursor == TerminalCursor(row: 1, column: 0, isPendingWrap: false))

            var outsideRow = try Self.labeled()
            outsideRow.feed(Array("\u{1B}[?69h\u{1B}[2;4s\u{1B}[2;3r\u{1B}[4;3H\(sequence)".utf8))
            #expect(outsideRow.screenText == Self.labeledText)
            #expect(outsideRow.geometry.cursor == TerminalCursor(row: 3, column: 2, isPendingWrap: false))
        }
    }

    @Test("ICH, DCH, and insert-mode printing shift only up to the right margin, on any row")
    func characterEditsStopAtTheRightMargin() throws {
        let setup = "\u{1B}[?69h\u{1B}[2;4s"
        var inserted = try Self.labeled()
        inserted.feed(Array("\(setup)\u{1B}[1;2H\u{1B}[@".utf8))
        #expect(inserted.screenText.split(separator: "\n").first == "A BCE")

        var deleted = try Self.labeled()
        deleted.feed(Array("\(setup)\u{1B}[1;2H\u{1B}[P".utf8))
        #expect(deleted.screenText.split(separator: "\n").first == "ACD E")

        for outside in ["\u{1B}[1;5H\u{1B}[@", "\u{1B}[1;1H\u{1B}[P"] {
            var terminal = try Self.labeled()
            terminal.feed(Array("\(setup)\(outside)".utf8))
            #expect(terminal.screenText == Self.labeledText)
        }

        // A row outside the top and bottom margins still edits up to the right margin.
        var outsideRows = try Self.labeled()
        outsideRows.feed(Array("\(setup)\u{1B}[2;3r\u{1B}[1;2H\u{1B}[@".utf8))
        #expect(outsideRows.screenText.split(separator: "\n").first == "A BCE")

        var insertMode = try Self.labeled()
        insertMode.feed(Array("\(setup)\u{1B}[4h\u{1B}[1;2Hx".utf8))
        #expect(insertMode.screenText.split(separator: "\n").first == "AxBCE")
        #expect(insertMode.geometry.cursor == TerminalCursor(row: 0, column: 2, isPendingWrap: false))
    }

    // MARK: - Printing and autowrap

    @Test(
        "every print path wraps at the right margin onto the left margin and marks no soft wrap",
        arguments: [
            ("ASCII run", "abcdefghij", " def  \n ghi  \n j    "),
            ("non-ASCII narrow run", "\u{E0}\u{E1}\u{E2}\u{E3}\u{E4}\u{E5}\u{E6}\u{E7}\u{E8}\u{E9}",
             " \u{E3}\u{E4}\u{E5}  \n \u{E6}\u{E7}\u{E8}  \n \u{E9}    "),
            ("REP", "a\u{1B}[9b", " aaa  \n aaa  \n a    "),
            ("single-scalar print", String(repeating: "\u{263A}", count: 10),
             " \u{263A}\u{263A}\u{263A}  \n \u{263A}\u{263A}\u{263A}  \n \u{263A}    "),
            ("wide run", "\u{754C}\u{754C}\u{754C}\u{754C}", " \u{754C}   \n \u{754C}   \n \u{754C}   "),
        ]
    )
    func autowrapAtTheRightMargin(path: String, text: String, expected: String) throws {
        // Intent: pin plan/2026-10-02-1848/I6 on each print path: the ASCII and stretch bulk
        //   writers, REP's cluster writer, the per-scalar path, and the wide writer.
        // Why it exists: each path computes its own wrap edge, so one that kept the screen edge
        //   would print past the margin while the others passed.
        // Scenario: text longer than three rows of a three-column rectangle, which also forces
        //   a rectangle scroll at the bottom margin.
        var terminal = try #require(Terminal(columns: 6, rows: 3))
        terminal.feed(Array("\u{1B}[?69h\u{1B}[2;4s\u{1B}[1;2H\(text)".utf8))
        #expect(terminal.screenText == expected, "\(path)")
        #expect(terminal.geometry.rows.allSatisfy { $0.isSoftWrapped == false }, "\(path)")
        #expect(terminal.scrollbackRowCount == 0, "\(path)")
        for row in 0..<3 {
            #expect(terminal.cell(row: row, column: 0)?.kind == .padding, "\(path)")
            #expect(terminal.cell(row: row, column: 4)?.kind == .padding, "\(path)")
            #expect(terminal.cell(row: row, column: 5)?.kind == .padding, "\(path)")
        }
        expectValidGrid(terminal)
    }

    @Test("a cluster that widens at the right margin moves to the left margin of the next row")
    func clusterWidensAtTheRightMargin() throws {
        var terminal = try #require(Terminal(columns: 6, rows: 3))
        terminal.feed(Array("\u{1B}[?69h\u{1B}[2;4s\u{1B}[1;2Hab\u{263A}\u{FE0F}".utf8))
        #expect(terminal.geometry.rows[0].cells.map(\.kind) == [
            .padding, .narrow, .narrow, .padding, .padding, .padding,
        ])
        #expect(terminal.geometry.rows[1].cells.map(\.kind) == [
            .padding, .wideHead, .wideTail, .padding, .padding, .padding,
        ])
        #expect(terminal.cell(row: 1, column: 1)?.scalars == ["\u{263A}", "\u{FE0F}"])
        #expect(terminal.geometry.rows[0].isSoftWrapped == false)
        #expect(terminal.geometry.cursor == TerminalCursor(row: 1, column: 3, isPendingWrap: false))
        expectValidGrid(terminal)
    }

    @Test("a print past the right margin wraps at the screen edge onto the left margin")
    func wrapPastTheRightMargin() throws {
        var terminal = try #require(Terminal(columns: 6, rows: 3))
        terminal.feed(Array("\u{1B}[?69h\u{1B}[2;4s\u{1B}[1;5Hxyz".utf8))
        #expect(terminal.screenText == "    xy\n z    \n      ")
        #expect(terminal.geometry.rows[0].isSoftWrapped == false)
        #expect(terminal.geometry.cursor == TerminalCursor(row: 1, column: 2, isPendingWrap: false))
    }

    @Test("an autowrap marks a soft wrap when DECLRMM is set but the margins span the width")
    func fullWidthMarginsStillMarkWraps() throws {
        var terminal = try #require(Terminal(columns: 4, rows: 2))
        terminal.feed(Array("\u{1B}[?69habcde".utf8))
        #expect(terminal.geometry.rows[0].isSoftWrapped)
    }

    @Test("a pending wrap latched at a narrower right margin marks nothing after mode 69 resets")
    func pendingWrapFromNarrowMarginMarksNothing() throws {
        // Intent: pin plan/2026-10-02-1848/I6 for a wrap whose pending state outlived the margin
        //   it was latched at.
        // Why it exists: the wrap marked its row whenever the rectangle spanned the full width
        //   at wrap time, so the row joined the next one across blank columns, and state sync
        //   crashed on the soft-wrapped row that stopped short of the screen edge.
        // Scenario: the FU3 probe from the review of commit 93894c07.
        var terminal = try #require(Terminal(columns: 8, rows: 3))
        terminal.feed(Array("\u{1B}[?69h\u{1B}[1;4sabcd\u{1B}[?69lX".utf8))
        #expect(terminal.screenText == "abcd    \nX       \n        ")
        #expect(terminal.geometry.rows[0].isSoftWrapped == false)
        #expect(terminal.fullHistoryText == "abcd\nX")
    }

    @Test("a narrow scroll keeps every row's wrap mark")
    func narrowScrollKeepsWrapMarks() throws {
        var terminal = try #require(Terminal(columns: 4, rows: 3))
        terminal.feed(Array("abcdefg".utf8))
        #expect(terminal.geometry.rows[0].isSoftWrapped)
        terminal.feed(Array("\u{1B}[?69h\u{1B}[2;3s\u{1B}[S".utf8))
        #expect(terminal.screenText == "afgd\ne   \n    ")
        #expect(terminal.geometry.rows[0].isSoftWrapped)
    }

    // MARK: - Cursor motion

    @Test("CR, BS, CUB, CUF, CNL, CPL, NEL, and an LNM line feed honor the margins")
    func horizontalMotion() throws {
        // Margins at columns 3 through 6 of 8, zero-based 2 through 5.
        let cases: [(String, TerminalCursor)] = [
            ("\u{1B}[1;5H\r", TerminalCursor(row: 0, column: 2, isPendingWrap: false)),
            ("\u{1B}[1;8H\r", TerminalCursor(row: 0, column: 2, isPendingWrap: false)),
            ("\u{1B}[1;1H\r", TerminalCursor(row: 0, column: 0, isPendingWrap: false)),
            ("\u{1B}[1;4H\u{8}\u{8}\u{8}", TerminalCursor(row: 0, column: 2, isPendingWrap: false)),
            ("\u{1B}[1;4H\u{1B}[5D", TerminalCursor(row: 0, column: 2, isPendingWrap: false)),
            ("\u{1B}[1;2H\u{1B}[5D", TerminalCursor(row: 0, column: 0, isPendingWrap: false)),
            ("\u{1B}[1;3H\u{1B}[9C", TerminalCursor(row: 0, column: 5, isPendingWrap: false)),
            ("\u{1B}[1;7H\u{1B}[9C", TerminalCursor(row: 0, column: 7, isPendingWrap: false)),
            ("\u{1B}[1;5H\u{1B}[E", TerminalCursor(row: 1, column: 2, isPendingWrap: false)),
            ("\u{1B}[2;5H\u{1B}[F", TerminalCursor(row: 0, column: 2, isPendingWrap: false)),
            ("\u{1B}[1;1H\u{1B}[E", TerminalCursor(row: 1, column: 0, isPendingWrap: false)),
            ("\u{1B}[1;5H\u{1B}E", TerminalCursor(row: 1, column: 2, isPendingWrap: false)),
            ("\u{1B}[20h\u{1B}[1;5H\n", TerminalCursor(row: 1, column: 2, isPendingWrap: false)),
            ("\u{1B}[?6h\u{1B}[1;3H\r", TerminalCursor(row: 0, column: 2, isPendingWrap: false)),
        ]
        for (sequence, expected) in cases {
            var terminal = try #require(Terminal(columns: 8, rows: 3))
            terminal.feed(Array("\u{1B}[?69h\u{1B}[3;6s\(sequence)".utf8))
            #expect(terminal.geometry.cursor == expected, "\(sequence.debugDescription)")
        }
    }

    @Test("HT stops at the right margin, as xterm's TabToNextStop does")
    func horizontalTabStopsAtTheRightMargin() throws {
        // xterm caps the next stop at the right margin even for a cursor already past it, so
        // that cursor moves left; ghostty leaves it in place. The plan takes xterm.
        let cases: [(String, Int)] = [
            ("\u{1B}[1;3H\t", 5),
            ("\u{1B}[1;3H\u{1B}[2I", 5),
            ("\u{1B}[1;7H\t", 5),
        ]
        for (sequence, column) in cases {
            var terminal = try #require(Terminal(columns: 8, rows: 2))
            terminal.feed(Array("\u{1B}[3g\u{1B}[1;8H\u{1B}H\u{1B}[?69h\u{1B}[3;6s\(sequence)".utf8))
            #expect(terminal.geometry.cursor?.column == column, "\(sequence.debugDescription)")
        }
    }

    @Test("CBT stops at the left margin only under origin mode, as xterm's TabToPrevStop does")
    func backTabStopsAtTheLeftMarginUnderOriginMode() throws {
        // Stops at columns 1 and 3; margins at columns 3 through 6 of 8, zero-based 2 through 5.
        // xterm clamps each step to `ScrnLeftMargin` only when DECOM is set, so without it CBT
        // passes the margin, and with mode 69 reset the clamp is column 0.
        let cases: [(String, Int)] = [
            ("\u{1B}[?69h\u{1B}[3;6s\u{1B}[?6h\u{1B}[1;4H\u{1B}[Z", 3),
            ("\u{1B}[?69h\u{1B}[3;6s\u{1B}[?6h\u{1B}[1;4H\u{1B}[2Z", 2),
            ("\u{1B}[?69h\u{1B}[3;6s\u{1B}[?6h\u{1B}[1;2H\u{1B}[Z", 2),
            ("\u{1B}[?69h\u{1B}[3;6s\u{1B}[1;6H\u{1B}[2Z", 1),
            ("\u{1B}[?69h\u{1B}[3;6s\u{1B}[?69l\u{1B}[?6h\u{1B}[1;6H\u{1B}[3Z", 0),
        ]
        for (sequence, column) in cases {
            var terminal = try #require(Terminal(columns: 8, rows: 2))
            terminal.feed(Array("\u{1B}[3g\u{1B}[1;2H\u{1B}H\u{1B}[1;4H\u{1B}H\(sequence)".utf8))
            #expect(terminal.geometry.cursor?.column == column, "\(sequence.debugDescription)")
        }
    }

    @Test("origin mode addresses, confines, and reports columns relative to the left margin")
    func originModeColumns() throws {
        var terminal = try #require(Terminal(columns: 8, rows: 4))
        terminal.feed(Array("\u{1B}[?69h\u{1B}[3;6s\u{1B}[?6h".utf8))
        #expect(terminal.geometry.cursor == TerminalCursor(row: 0, column: 2, isPendingWrap: false))
        terminal.feed(Array("\u{1B}[2;3H".utf8))
        #expect(terminal.geometry.cursor == TerminalCursor(row: 1, column: 4, isPendingWrap: false))
        terminal.feed(Array("\u{1B}[1;9H".utf8))
        #expect(terminal.geometry.cursor == TerminalCursor(row: 0, column: 5, isPendingWrap: false))
        terminal.feed(Array("\u{1B}[2G".utf8))
        #expect(terminal.geometry.cursor == TerminalCursor(row: 0, column: 3, isPendingWrap: false))
        terminal.feed(Array("\u{1B}[3d".utf8))
        #expect(terminal.geometry.cursor == TerminalCursor(row: 2, column: 3, isPendingWrap: false))
        #expect(Self.reply(&terminal, "\u{1B}[6n") == "\u{1B}[3;2R")

        // DECRC under DECOM confines the restored column to the margins in force now.
        terminal.feed(Array("\u{1B}[1;4H\u{1B}7\u{1B}[3;4s\u{1B}8".utf8))
        #expect(terminal.geometry.cursor == TerminalCursor(row: 0, column: 3, isPendingWrap: false))
    }

    @Test("DECRC under origin mode clamps only to the margins' far edges, as xterm's CursorSet does")
    func restoreUnderOriginModeClampsToTheFarEdges() throws {
        // xterm's `CursorRestoreFlags` hands `CursorSet` the slot's absolute position, which
        // clamps it to column and row 0 below and to the right and bottom margins above.
        let cases: [(String, TerminalCursor)] = [
            (
                "\u{1B}[?6h\u{1B}7\u{1B}[?69h\u{1B}[3;6s\u{1B}8",
                TerminalCursor(row: 0, column: 0, isPendingWrap: false)
            ),
            (
                "\u{1B}[?6h\u{1B}7\u{1B}[2;3r\u{1B}8",
                TerminalCursor(row: 0, column: 0, isPendingWrap: false)
            ),
            (
                "\u{1B}[?6h\u{1B}[4;8H\u{1B}7\u{1B}[1;2r\u{1B}[?69h\u{1B}[3;6s\u{1B}8",
                TerminalCursor(row: 1, column: 5, isPendingWrap: false)
            ),
        ]
        for (sequence, expected) in cases {
            var terminal = try #require(Terminal(columns: 8, rows: 4))
            terminal.feed(Array(sequence.utf8))
            #expect(terminal.geometry.cursor == expected, "\(sequence.debugDescription)")
        }
    }

    @Test("cursor reports before the origin use xterm's unsigned parameters")
    func reportsBeforeOrigin() throws {
        var terminal = try #require(Terminal(columns: 8, rows: 5))
        terminal.feed(Array("\u{1B}[?6h\u{1B}7\u{1B}[3;5r\u{1B}[?69h\u{1B}[4;8s\u{1B}8".utf8))
        #expect(Self.reply(&terminal, "\u{1B}[6n") == "\u{1B}[65535;65534R")
        #expect(Self.reply(&terminal, "\u{1B}[?6n") == "\u{1B}[?65535;65534R")
    }

    // MARK: - Cell content across a move

    @Test("a rectangle scroll keeps clusters and blanks both halves of each cut wide pair")
    func rectangleScrollCellContent() throws {
        // Intent: pin plan/2026-10-02-1848/I3 and I5 for a row move across rows.
        // Why it exists: a cell that changes row must carry its cluster out of the source row's
        //   arena, and a wide pair across a margin edge must not leave half a pair behind.
        // Scenario: one row holds wide pairs across both edges, the next a pair, a cluster, and
        //   a pair outside the margins.
        var terminal = try #require(Terminal(columns: 6, rows: 3))
        terminal.feed(Array("\u{1B}[1;1H\u{754C}y\u{754C}z\u{1B}[2;1HX\u{754C}e\u{301}\u{754C}".utf8))
        terminal.feed(Array("\u{1B}[?69h\u{1B}[2;4s\u{1B}[S".utf8))

        #expect(terminal.geometry.rows[0].cells.map(\.kind) == [
            .padding, .wideHead, .wideTail, .narrow, .padding, .narrow,
        ])
        #expect(terminal.cell(row: 0, column: 1)?.scalars == ["\u{754C}"])
        #expect(terminal.cell(row: 0, column: 3)?.scalars == ["e", "\u{301}"])
        #expect(terminal.cell(row: 0, column: 5)?.scalars == ["z"])
        #expect(terminal.geometry.rows[1].cells.map(\.kind) == [
            .narrow, .padding, .padding, .padding, .wideHead, .wideTail,
        ])
        #expect(terminal.cell(row: 1, column: 0)?.scalars == ["X"])
        expectValidGrid(terminal)
    }

    @Test("a narrow scroll that writes the last column shows the moved cell on a wide-wrapped row")
    func narrowScrollIntoTheLastColumnOfAWideWrappedRow() throws {
        // Intent: pin plan/2026-10-02-1848/I5 when a rectangle move reaches the screen's last
        //   column of a row that wrapped on a wide glyph.
        // Why it exists: such a row re-derived its last cell as a spacer for the wide head on
        //   the next row, so the cell the move put there vanished.
        // Scenario: probe C from the review of commit 93894c07.
        var terminal = try #require(Terminal(columns: 6, rows: 3))
        terminal.feed(Array("abcde\u{754C}XYZW".utf8))
        terminal.feed(Array("\u{1B}[?69h\u{1B}[3;6s\u{1B}[1;2r\u{1B}[1;3H\u{1B}[M".utf8))
        #expect(terminal.screenText.split(separator: "\n").first == "abXYZW")
        #expect(terminal.fullHistoryText == "abXYZW\u{754C}")
        expectValidGrid(terminal)
    }

    @Test("a narrow scroll that blanks the last column withdraws the row's wrap evidence")
    func narrowScrollBlanksTheLastColumn() throws {
        // Intent: a rectangle move that leaves a blank in the screen's last column counts as an
        //   erase there, as EL does, so the row's kept wrap mark no longer joins it to the next.
        // Why it exists: the move is the last writer of that cell, and only a print to it
        //   witnesses a wrap (`Terminal.swift#GridRow.marginProvenance`).
        // Scenario: a soft-wrapped line scrolls down inside a rectangle that ends at the
        //   screen edge, leaving its first row's right half blank.
        var terminal = try #require(Terminal(columns: 6, rows: 3))
        terminal.feed(Array("abcdefgh".utf8))
        terminal.feed(Array("\u{1B}[?69h\u{1B}[3;6s\u{1B}[1;2r\u{1B}[T".utf8))
        #expect(terminal.screenText == "ab    \nghcdef\n      ")
        #expect(terminal.geometry.rows[0].isSoftWrapped)
        #expect(terminal.fullHistoryText == "ab\nghcdef")
    }

    @Test("ICH and DCH keep clusters and blank both halves of a pair cut at the right margin")
    func characterEditCellContent() throws {
        let row = "\u{1B}[1;1Hae\u{301}b\u{754C}c"
        var inserted = try #require(Terminal(columns: 6, rows: 2))
        inserted.feed(Array("\(row)\u{1B}[?69h\u{1B}[2;4s\u{1B}[1;2H\u{1B}[@".utf8))
        #expect(inserted.geometry.rows[0].cells.map(\.kind) == [
            .narrow, .padding, .narrow, .narrow, .padding, .narrow,
        ])
        #expect(inserted.cell(row: 0, column: 2)?.scalars == ["e", "\u{301}"])
        #expect(inserted.cell(row: 0, column: 3)?.scalars == ["b"])
        #expect(inserted.cell(row: 0, column: 5)?.scalars == ["c"])
        expectValidGrid(inserted)

        var deleted = try #require(Terminal(columns: 6, rows: 2))
        deleted.feed(Array("\(row)\u{1B}[?69h\u{1B}[2;4s\u{1B}[1;3H\u{1B}[P".utf8))
        #expect(deleted.geometry.rows[0].cells.map(\.kind) == [
            .narrow, .narrow, .padding, .padding, .padding, .narrow,
        ])
        #expect(deleted.cell(row: 0, column: 1)?.scalars == ["e", "\u{301}"])
        expectValidGrid(deleted)
    }

    // MARK: - libvterm ports (t/12state_scroll.test, t/13state_edit.test, t/15state_mode.test)

    @Test("libvterm Linefeed and IND/RI in DECSTBM+DECSLRM")
    func libvtermLinefeedAndIndexInRectangle() throws {
        var (terminal, model) = try Self.filled()
        terminal.feed(Array("\u{1B}[?69h\u{1B}[3;10r\u{1B}[10;40s\u{1B}[10;10H\n".utf8))
        model.scrollRect(rows: 2..<10, columns: 9..<40, downward: 1, rightward: 0)
        #expect(terminal.screenText == model.text)

        terminal.feed(Array("\u{1B}D".utf8))
        model.scrollRect(rows: 2..<10, columns: 9..<40, downward: 1, rightward: 0)
        #expect(terminal.screenText == model.text)

        terminal.feed(Array("\u{1B}[3;10H\u{1B}M".utf8))
        model.scrollRect(rows: 2..<10, columns: 9..<40, downward: -1, rightward: 0)
        #expect(terminal.screenText == model.text)
        #expect(Self.reply(&terminal, "\u{1B}P$qs\u{1B}\\") == "\u{1B}P1$r10;40s\u{1B}\\")
    }

    @Test("libvterm Setting invalid DECSLRM with !DECVSSM is still rejected")
    func libvtermInvalidDECSLRMWithModeReset() throws {
        // libvterm keeps margins stored while the mode is reset, so it still holds 10;40 here.
        // xterm resets them with the mode, which is what DanTerm follows.
        var terminal = try #require(Terminal(columns: 80, rows: 25))
        terminal.feed(Array("\u{1B}[?69h\u{1B}[10;40s\u{1B}[?69l\u{1B}[;0s\u{1B}[?69h".utf8))
        #expect(Self.marginReport(terminal) == "1;80s")
    }

    @Test("libvterm SD/SU in DECSTBM+DECSLRM")
    func libvtermScrollInRectangle() throws {
        var (terminal, model) = try Self.filled()
        terminal.feed(Array("\u{1B}[?69h\u{1B}[3;10r\u{1B}[10;40s".utf8))
        #expect(terminal.geometry.cursor == TerminalCursor(row: 0, column: 0, isPendingWrap: false))
        terminal.feed(Array("\u{1B}[3;10H".utf8))
        #expect(terminal.geometry.cursor == TerminalCursor(row: 2, column: 9, isPendingWrap: false))
        terminal.feed(Array("\u{1B}[S".utf8))
        model.scrollRect(rows: 2..<10, columns: 9..<40, downward: 1, rightward: 0)
        #expect(terminal.screenText == model.text)
        terminal.feed(Array("\u{1B}[?69l\u{1B}[S".utf8))
        model.scrollRect(rows: 2..<10, columns: 0..<80, downward: 1, rightward: 0)
        #expect(terminal.screenText == model.text)
    }

    @Test("libvterm ICH and DCH with and outside DECSLRM")
    func libvtermCharacterEditsWithMargins() throws {
        for (sequence, rightward) in [("\u{1B}[@", -1), ("\u{1B}[P", 1)] {
            var (terminal, model) = try Self.filled()
            terminal.feed(Array("\u{1B}[?69h\u{1B}[;50s\u{1B}[20G\(sequence)".utf8))
            model.scrollRect(rows: 0..<1, columns: 19..<50, downward: 0, rightward: rightward)
            #expect(terminal.screenText == model.text)

            terminal.feed(Array("\u{1B}[70G\(sequence)".utf8))
            #expect(terminal.screenText == model.text)
        }
    }

    @Test("libvterm IL and DL with DECSTBM+DECSLRM")
    func libvtermLineEditsWithMargins() throws {
        // The upstream case inherits `CSI 5;15 r` from the case before it; the port sets it.
        for (sequence, downward) in [("\u{1B}[L", -1), ("\u{1B}[M", 1)] {
            var (terminal, model) = try Self.filled()
            terminal.feed(Array("\u{1B}[5;15r\u{1B}[?69h\u{1B}[10;50s\u{1B}[5;10H\(sequence)".utf8))
            model.scrollRect(rows: 4..<15, columns: 9..<50, downward: downward, rightward: 0)
            #expect(terminal.screenText == model.text)
        }
    }

    @Test("libvterm Origin mode with DECSLRM")
    func libvtermOriginModeWithMargins() throws {
        // The upstream case inherits `CSI 5;15 r` from `DEC origin mode`; the port sets it.
        var terminal = try #require(Terminal(columns: 80, rows: 25))
        terminal.feed(Array("\u{1B}[5;15r\u{1B}[?6h\u{1B}[?69h\u{1B}[20;60s\u{1B}[H".utf8))
        #expect(terminal.geometry.cursor == TerminalCursor(row: 4, column: 19, isPendingWrap: false))
    }

    // MARK: - wezterm ports (term/src/test/mod.rs)

    @Test("wezterm scroll_up_within_left_and_right_margins")
    func weztermScrollUpWithinMargins() throws {
        var terminal = try Self.weztermFixture()
        terminal.feed(Array("\u{1B}[?69h\u{1B}[2;5s\u{1B}[3;5r\u{1B}[5;2H\n".utf8))
        #expect(terminal.screenText == "111  \n222  \n34444\n455  \n5    ")
    }

    @Test("wezterm scroll_down_within_left_and_right_margins")
    func weztermScrollDownWithinMargins() throws {
        var terminal = try Self.weztermFixture()
        terminal.feed(Array("\u{1B}[?69h\u{1B}[2;5s\u{1B}[3;6r\u{1B}[3;2H\u{1B}[L".utf8))
        #expect(terminal.screenText == "111  \n222  \n3    \n433  \n54444")
    }

    // MARK: - Helpers

    private static let labeledText = "ABCDE\nFGHIJ\nKLMNO\nPQRST"

    /// A 5x4 grid with a distinct letter in every cell.
    private static func labeled() throws -> Terminal {
        var terminal = try #require(Terminal(columns: 5, rows: 4))
        for (row, text) in labeledText.split(separator: "\n").enumerated() {
            terminal.feed(Array("\u{1B}[\(row + 1);1H\(text)".utf8))
        }
        return terminal
    }

    private static func weztermFixture() throws -> Terminal {
        var terminal = try #require(Terminal(columns: 5, rows: 5))
        terminal.feed(Array("111\r\n222\r\n333\r\n44444\r\n555".utf8))
        return terminal
    }

    /// An 80x25 terminal, libvterm's size, painted from a model so a scrollrect can be checked
    /// against the same model moved.
    private static func filled() throws -> (Terminal, GridModel) {
        let model = GridModel(columns: 80, rows: 25)
        var terminal = try #require(Terminal(columns: 80, rows: 25))
        for row in 0..<25 {
            terminal.feed(Array("\u{1B}[\(row + 1);1H".utf8) + Array(String(model.cells[row]).utf8))
        }
        terminal.feed(Array("\u{1B}[H".utf8))
        return (terminal, model)
    }

    private static func reply(_ terminal: inout Terminal, _ request: String) -> String {
        _ = terminal.drainReplyBytes()
        terminal.feed(Array(request.utf8))
        return String(decoding: terminal.drainReplyBytes(), as: UTF8.self)
    }

    /// The DECRQSS status for DECSLRM, read from a copy so the probe leaves no trace.
    private static func marginReport(_ terminal: Terminal) -> String {
        var probe = terminal
        let reply = Self.reply(&probe, "\u{1B}P$qs\u{1B}\\")
        return String(reply.dropFirst("\u{1B}P1$r".count).dropLast("\u{1B}\\".count))
    }

    private static func modeStatus(_ terminal: Terminal) -> Int? {
        var probe = terminal
        let reply = Self.reply(&probe, "\u{1B}[?69$p")
        return reply.dropFirst("\u{1B}[?69;".count).first.flatMap { Int(String($0)) }
    }

    /// A plain character grid that applies libvterm's `scrollrect` to itself.
    struct GridModel {
        var cells: [[Character]]

        init(columns: Int, rows: Int) {
            let letters = Array("abcdefghijklmnopqrstuvwxyz")
            cells = (0..<rows).map { row in
                (0..<columns).map { column in letters[(row * 7 + column) % letters.count] }
            }
        }

        /// Moves the rectangle's content up by `downward` rows and left by `rightward` columns,
        /// blanking what it vacates -- libvterm's `scrollrect ... => downward,rightward`.
        mutating func scrollRect(rows: Range<Int>, columns: Range<Int>, downward: Int, rightward: Int) {
            let old = cells
            for row in rows {
                for column in columns {
                    let sourceRow = row + downward
                    let sourceColumn = column + rightward
                    cells[row][column] = rows.contains(sourceRow) && columns.contains(sourceColumn)
                        ? old[sourceRow][sourceColumn]
                        : " "
                }
            }
        }

        var text: String {
            cells.map { String($0) }.joined(separator: "\n")
        }
    }
}
