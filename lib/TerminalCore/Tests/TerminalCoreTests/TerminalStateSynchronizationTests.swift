// Round-trip proofs for terminal state serialized as terminal-protocol bytes.

import Testing
@testable import TerminalCore

/// Proves that a reset terminal can resume from one complete engine state fence.
struct TerminalStateSynchronizationTests {
    @Test("state bytes preserve DECAWM-off live and saved last-column state")
    func reconstructsModeIndependentLastColumnState() throws {
        // Intent: synchronize both last-column flags while DECAWM is disabled, then prove the
        //   source and replica make the same later wrapping decision.
        // Why it exists: reconstruction used to gate both flags on the active DECAWM value.
        // Scenario: a pane saves one full row, fills another, reconnects, and then enables wrap.
        var source = try #require(Terminal(columns: 4, rows: 3))
        source.feed(Array("\u{1B}[?7lABCD\u{1B}7\rWXYZ".utf8))

        let synchronization = source.stateSynchronization
        var replica = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        replica.feed(synchronization.bytes)
        #expect(replica.geometry.cursor?.isPendingWrap == true)

        let continuation = Array("\u{1B}8\u{1B}[?7hQ".utf8)
        source.feed(continuation)
        replica.feed(continuation)
        expectObservableState(replica, equals: source, phase: "last-column continuation")
        #expect(replica.screenText == "WXYZ\nQ   \n    ")

        var wideSource = try #require(Terminal(columns: 4, rows: 3))
        wideSource.feed(Array("\u{1B}[?7l\u{754C}\u{754C}\u{1B}7\r\u{754C}\u{754C}".utf8))
        let wideSynchronization = wideSource.stateSynchronization
        var wideReplica = try #require(Terminal(
            columns: wideSynchronization.columns,
            rows: wideSynchronization.rows
        ))
        wideReplica.feed(wideSynchronization.bytes)

        wideSource.feed(continuation)
        wideReplica.feed(continuation)
        expectObservableState(wideReplica, equals: wideSource, phase: "wide last-column continuation")
        #expect(wideReplica.screenText == "\u{754C}\u{754C}\nQ   \n    ")
    }

    @Test("state bytes reconstruct retained and active terminal state")
    func reconstructsTerminalState() throws {
        // Intent: preserve the complete observable primary state and control modes.
        // Why it exists: a late tape reader cannot rely on later repaint traffic to restore history or input modes.
        // Scenario: a styled shell transcript leaves history, links, modes, margins, tabs, and a saved cursor.
        var source = try #require(Terminal(columns: 8, rows: 3))
        source.feed(Array("one\r\ntwo\r\nthree\r\nfour".utf8))
        source.feed(Array("\u{1B}[2;3H\u{1B}[1;3;4:3;38;2;9;8;7;48;5;17;58;5;33m".utf8))
        source.feed(Array("\u{1B}]8;id=sync;https://example.test/path\u{7}界x\u{1B}]8;;\u{7}".utf8))
        source.feed(Array("\u{1B}[?1;6;7;25;1004;1006;2004h\u{1B}[4h\u{1B}[3;3r".utf8))
        source.feed(Array("\u{1B}[2 q\u{1B}[?2026h\u{1B}[2;5H\u{1B}7".utf8))
        source.feed(Array("\u{1B}[3g\u{1B}[1;4H\u{1B}H\u{1B}[1;1H".utf8))
        source.feed(Array("\u{1B}]8;id=pen;https://pen.test\u{7}".utf8))

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        resumed.feed(Array("stale1\r\nstale2\r\nstale3\r\nstale4".utf8))
        resumed.feed(synchronization.bytes)

        expectObservableState(resumed, equals: source, phase: "initial")

        let continuation = Array("\u{1B}8Z\r\tT".utf8)
        source.feed(continuation)
        resumed.feed(continuation)
        expectObservableState(resumed, equals: source, phase: "continued")
    }

    @Test("state bytes retain primary state beneath an active alternate screen")
    func reconstructsActiveAlternateScreen() throws {
        // Intent: carry the active alternate grid and the primary state retained below it.
        // Why it exists: leaving a reconstructed full-screen program must reveal the real shell transcript.
        // Scenario: a shell has history before an alternate-screen program draws styled wide text.
        var source = try #require(Terminal(columns: 6, rows: 2))
        source.feed(Array("old1\r\nold2\r\nshell".utf8))
        source.feed(Array("\u{1B}[?1049h\u{1B}[?1h\u{1B}[31mALT界".utf8))

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(columns: synchronization.columns, rows: synchronization.rows))
        resumed.feed(synchronization.bytes)
        expectObservableState(resumed, equals: source, phase: "alternate")

        source.feed(Array("\u{1B}[?1049l".utf8))
        resumed.feed(Array("\u{1B}[?1049l".utf8))
        expectObservableState(resumed, equals: source, phase: "primary")
    }

    @Test("state bytes carry the alternate screen the source retains but is not showing")
    func reconstructsRetainedInactiveAlternateScreen() throws {
        // Intent: a retained alternate screen and everything about it that survives re-entry --
        //   its rows, its semantic ownership, its DECSC slot, and its Kitty keyboard stack --
        //   reach the replica, without disturbing the primary the source is showing.
        // Why it exists: mode 47 re-enters a retained grid without clearing it, so what an
        //   earlier program left there is content a later one can bring straight back. The
        //   busy primary here is what fails a replay ordered after the primary's own
        //   reconstruction: the switch carries the live cursor and its pending wrap.
        // Scenario: a full-screen program draws prompt-owned rows, saves a cursor, and leaves;
        //   the shell beneath it resumes with a loaded pen, origin mode, and a pending wrap.
        var source = try #require(Terminal(columns: 8, rows: 3))
        source.feed(Array("shell\r\n".utf8))
        source.feed(Array("\u{1B}[?47h\u{1B}]133;A\u{7}frame that wraps".utf8))
        source.feed(Array("\u{1B}]133;B\u{7}\u{1B}[>3u\u{1B}[2;3H\u{1B}[36m\u{1B}7".utf8))
        source.feed(Array("\u{1B}[?47l".utf8))
        source.feed(Array("\u{1B}[2;3r\u{1B}[?6h\u{1B}[1;1H\u{1B}7\u{1B}[41mZ".utf8))
        source.feed(Array("\u{1B}[2;8Hw".utf8))
        #expect(source.geometry.cursor?.isPendingWrap == true)

        let synchronization = source.stateSynchronization
        var replica = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        replica.feed(synchronization.bytes)
        expectObservableState(replica, equals: source, phase: "retained alternate, primary live")

        // Everything that survives re-entry is judged by what a later re-entry shows and by
        // what the state it restores does, never by the encoded bytes.
        let reentry = Array("\u{1B}[?47h".utf8)
        source.feed(reentry)
        replica.feed(reentry)
        expectObservableState(replica, equals: source, phase: "re-entered alternate")

        source.resize(columns: 5, rows: 4)
        replica.resize(columns: 5, rows: 4)
        expectObservableState(replica, equals: source, phase: "re-entered alternate resized")

        let restore = Array("\u{1B}[3;5H\u{1B}8Q\u{1B}[?u".utf8)
        source.feed(restore)
        replica.feed(restore)
        expectObservableState(replica, equals: source, phase: "alternate saved state restored")
        #expect(replica.drainReplyBytes() == source.drainReplyBytes())
    }

    @Test("a blank retained alternate screen costs nothing and still overwrites a dirty replica")
    func reconstructsBlankRetainedAlternateScreen() throws {
        // Intent: a source whose retained alternate is blank and default converges a replica
        //   that holds an alternate frame of its own, and spends no bytes doing it.
        // Why it exists: the synchronization stream opens with RIS, so the only thing that can
        //   drop a frame the replica retains and the source does not is RIS itself.
        // Scenario: a replica reconnects to a session that never drew on its alternate screen.
        var source = try #require(Terminal(columns: 6, rows: 2))
        source.feed(Array("shell\u{1B}[?47h\u{1B}[?47l".utf8))
        var quiet = try #require(Terminal(columns: 6, rows: 2))
        // The trailing cursor address only matches what the round trip through the alternate
        // screen already did to grapheme attachment; it says nothing about the retained screen.
        quiet.feed(Array("shell\u{1B}[1;6H".utf8))
        #expect(source.stateSynchronization.bytes == quiet.stateSynchronization.bytes)

        let synchronization = source.stateSynchronization
        var replica = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        replica.feed(Array("\u{1B}[?47hSTALE\u{1B}[?47l".utf8))
        replica.feed(synchronization.bytes)

        let reentry = Array("\u{1B}[?47h".utf8)
        source.feed(reentry)
        replica.feed(reentry)
        expectObservableState(replica, equals: source, phase: "blank retained alternate")
    }

    @Test("a blank retained alternate screen still carries its screen-scoped state")
    func reconstructsScreenScopedStateOfBlankRetainedAlternate() throws {
        // Intent: an alternate screen left blank but holding a non-default DECSC slot and a
        //   non-empty Kitty keyboard stack reaches the replica anyway.
        // Why it exists: a blank grid costs no bytes, and the cheapest way to get that property
        //   is to skip a retained screen whose rows are blank -- which silently drops the state
        //   that a later re-entry restores.
        // Scenario: a program enters the alternate screen only to park a cursor and a keyboard
        //   mode there, then leaves without drawing anything.
        var source = try #require(Terminal(columns: 6, rows: 2))
        source.feed(Array("shell\u{1B}[?47h\u{1B}[>5u\u{1B}[2;4H\u{1B}[35m\u{1B}7".utf8))
        source.feed(Array("\u{1B}[?47l".utf8))

        let synchronization = source.stateSynchronization
        var replica = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        replica.feed(synchronization.bytes)

        let reentry = Array("\u{1B}[?47h\u{1B}[1;1H\u{1B}8X\u{1B}[?u".utf8)
        source.feed(reentry)
        replica.feed(reentry)
        expectObservableState(replica, equals: source, phase: "blank alternate screen-scoped state")
        #expect(replica.drainReplyBytes() == source.drainReplyBytes())
    }

    @Test(
        "state bytes reconstruct every terminal mode on an active alternate screen",
        arguments: [0, 1000, 1002, 1003]
    )
    func reconstructsTerminalModes(mouseMode: Int) throws {
        // Intent: preserve every terminal-scoped mode, every mouse state, both screen-owned
        //   keyboard stacks, and origin-relative cursor placement through one state fence.
        // Why it exists: a mode accepted by set/reset must not disappear from synchronization,
        //   and terminal-scoped modes must not replay twice when the alternate screen is active.
        // Scenario: a full-screen program reconnects with non-default input and presentation
        //   modes while the shell beneath it retains a different kitty keyboard stack.
        var source = try #require(Terminal(columns: 8, rows: 6))
        source.feed(Array("primary\u{1B}[>1u".utf8))
        source.feed(Array("\u{1B}[4;20h\u{1B}[?1;6;12;1004;1006;2004;2026h".utf8))
        source.feed(Array("\u{1B}[?7;25;1007l\u{1B}=\u{1B}[4 q".utf8))
        if mouseMode != 0 {
            source.feed(Array("\u{1B}[?\(mouseMode)h".utf8))
        }
        source.feed(Array("\u{1B}[?1047h\u{1B}[>2ualt\u{1B}[2;5r\u{1B}[3;4H".utf8))

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        resumed.feed(synchronization.bytes)

        expectObservableState(resumed, equals: source, phase: "mode catalog mouse \(mouseMode)")

        let queries = Array(
            "\u{1B}[4$p\u{1B}[20$p"
                .appending("\u{1B}[?1$p\u{1B}[?6$p\u{1B}[?7$p\u{1B}[?12$p\u{1B}[?25$p")
                .appending("\u{1B}[?1000$p\u{1B}[?1002$p\u{1B}[?1003$p\u{1B}[?1004$p")
                .appending("\u{1B}[?1006$p\u{1B}[?1007$p\u{1B}[?1047$p\u{1B}[?1048$p\u{1B}[?1049$p")
                .appending("\u{1B}[?2004$p\u{1B}[?2026$p\u{1B}[?2027$p")
                .utf8
        )
        source.feed(queries)
        resumed.feed(queries)
        #expect(resumed.drainReplyBytes() == source.drainReplyBytes())

        let continuation = Array("\u{1B}[?1047l\u{1B}[?6l\rX\nY".utf8)
        source.feed(continuation)
        resumed.feed(continuation)
        expectObservableState(resumed, equals: source, phase: "mode continuation \(mouseMode)")
    }

    @Test("state bytes round-trip a style carrying every attribute and RGB color")
    func reconstructsFullyLoadedStyle() throws {
        // Intent: the worst-case style the writer can emit survives its own round trip.
        // Why it exists: that sequence spends exactly the parser's 24-parameter budget, so
        //   the resync sits on the overflow boundary and must stay on the safe side of it.
        // Scenario: a cell and the live pen both carry every attribute plus an RGB
        //   foreground, background, and underline color.
        var source = try #require(Terminal(columns: 4, rows: 1))
        source.feed(Array("\u{1B}[1\"q\u{1B}[1;2;3;4:3;7;8;9;38;2;1;2;3;48;2;4;5;6;58;2;7;8;9mx".utf8))

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        resumed.feed(synchronization.bytes)

        expectObservableState(resumed, equals: source, phase: "fully loaded style")
    }

    @Test("state bytes preserve DECSCA protection on cells, the pen, and the saved pen")
    func reconstructsCharacterProtection() throws {
        // Intent: protected cells in the viewport and in history, a protected live pen, and a
        //   protected saved pen all survive the round trip.
        // Why it exists: the writer's leading SGR 0 no longer clears protection, so every
        //   style run has to state it -- a run that inherited it would replicate the wrong
        //   cells the moment a resync landed mid-stream.
        // Scenario: a replica resumes a form-drawing program that protects its field labels.
        var source = try #require(Terminal(columns: 4, rows: 2))
        source.feed(Array("\u{1B}[1\"qP\u{1B}[0\"qq\r\n".utf8))
        source.feed(Array("x\r\n".utf8))
        #expect(source.scrollbackRowCount == 1)
        #expect(source.scrollbackRow(at: 0)?.cells[0].style.protected == true)
        source.feed(Array("\u{1B}[1\"q\u{1B}[31mR\u{1B}7\u{1B}[0\"q\u{1B}[msT".utf8))

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        resumed.feed(synchronization.bytes)

        expectObservableState(resumed, equals: source, phase: "protection")

        // The saved pen is only observable through a restore, so both terminals restore it and
        // print with what came back.
        let continuation = Array("\u{1B}8Z".utf8)
        source.feed(continuation)
        resumed.feed(continuation)
        #expect(source.currentStyle.protected)
        expectObservableState(resumed, equals: source, phase: "protection restored")
    }

    @Test("state bytes preserve live hyperlinks at the shared metadata cap")
    func reconstructsHyperlinkMetadataCap() throws {
        // Intent: replay the same surviving link set when admission has no metadata space left.
        // Why it exists: a different replay order can accept a target that the source rejected.
        // Scenario: four live maximum-size links fill the cap before a fifth open is attempted.
        var source = try #require(Terminal(columns: 4, rows: 1))
        let target = String(repeating: "h", count: 65_527)
        for index in 0..<4 {
            source.feed(Array("\u{1B}]8;id=\(index);https://\(target)\u{7}x".utf8))
        }
        #expect(source.retainedTerminalMetadataBytes == Terminal.maximumTerminalMetadataBytes)

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(columns: synchronization.columns, rows: synchronization.rows))
        resumed.feed(synchronization.bytes)
        expectObservableState(resumed, equals: source, phase: "metadata cap")

        let continuation = Array("\u{1B}[H\u{1B}]8;id=overflow;https://overflow.test\u{7}y".utf8)
        source.feed(continuation)
        resumed.feed(continuation)
        expectObservableState(resumed, equals: source, phase: "metadata rejection")
    }

    @Test("state bytes preserve shell-owned prompt behavior", arguments: ["0", "1", "last"])
    func reconstructsShellPromptState(redraw: String) throws {
        // Intent: preserve shell integration ownership across later geometry changes.
        // Why it exists: prompt marks control which cells a shell promises to repaint after resize.
        // Scenario: a marked prompt is active when the reader joins, then both terminals resize.
        var source = try #require(Terminal(columns: 8, rows: 3))
        source.feed(Array(
            "output\r\n\u{1B}]133;A;redraw=\(redraw)\u{7}$ \r\n"
                .appending("\u{1B}]133;P;k=c\u{7}> \u{1B}]133;B\u{7}command")
                .utf8
        ))

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(columns: synchronization.columns, rows: synchronization.rows))
        resumed.feed(synchronization.bytes)
        expectObservableState(resumed, equals: source, phase: "prompt \(redraw)")

        source.resize(columns: 10, rows: 3)
        resumed.resize(columns: 10, rows: 3)
        expectObservableState(resumed, equals: source, phase: "prompt resize \(redraw)")
    }

    @Test("state bytes preserve vacated prompt ownership")
    func reconstructsVacatedPromptRows() throws {
        // Intent: retain blank prompt rows that the shell still owns after a redraw resize.
        // Why it exists: cell contents cannot distinguish a vacated prompt from ordinary padding.
        // Scenario: a full-redraw prompt is vacated, synchronized, and later reclaimed by a new head.
        var source = try #require(Terminal(columns: 8, rows: 3))
        source.feed(Array("output\r\n\u{1B}]133;A;redraw=1\u{7}$ prompt".utf8))
        source.resize(columns: 10, rows: 3)
        #expect(source.semanticPromptRowsForTesting.contains { $0.stamp == .vacated })

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(columns: synchronization.columns, rows: synchronization.rows))
        resumed.feed(synchronization.bytes)
        expectObservableState(resumed, equals: source, phase: "vacated prompt")

        let continuation = Array("\r\n\u{1B}]133;A;redraw=1\u{7}$ next".utf8)
        source.feed(continuation)
        resumed.feed(continuation)
        expectObservableState(resumed, equals: source, phase: "reclaimed prompt")
    }

    @Test("state bytes preserve DECLRMM, the margins, origin mode, a pending wrap, and the saved cursor")
    func reconstructsLeftRightMargins() throws {
        // Intent: pin plan/2026-10-02-1848/I10: the replica holds the same mode 69 state and
        //   margins, and later output takes the same path in both terminals.
        // Why it exists: the margins must take effect after the grid paint, and a pending wrap
        //   at the right margin latches only while they are in force.
        // Scenario: an editor saves its cursor under DECOM, then prints through the right
        //   margin of a narrowed rectangle, and the pane reconnects before the next glyph.
        var source = try #require(Terminal(columns: 8, rows: 5))
        source.feed(Array("\u{1B}[?69h\u{1B}[2;4r\u{1B}[3;6s\u{1B}[?6h\u{1B}[2;2H\u{1B}7".utf8))
        source.feed(Array("\u{1B}[1;3Hab".utf8))
        #expect(source.geometry.cursor == TerminalCursor(row: 1, column: 5, isPendingWrap: true))

        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "margins")
        expectSameMarginState(replica, source)

        for (phase, bytes) in [
            ("wrap at the right margin", "c"),
            ("restore under DECOM", "\u{1B}8"),
            ("print after restore", "xyz"),
            ("reset the mode", "\u{1B}[?69l\u{1B}[?6lq"),
        ] {
            source.feed(Array(bytes.utf8))
            replica.feed(Array(bytes.utf8))
            expectObservableState(replica, equals: source, phase: phase)
            expectSameMarginState(replica, source)
        }
    }

    @Test("a live cursor restored above and left of the origin survives reconnect")
    func liveCursorBeforeOriginRoundTrips() throws {
        var source = try #require(Terminal(columns: 8, rows: 5))
        source.feed(Array("\u{1B}[?6h\u{1B}7\u{1B}[3;5r\u{1B}[?69h\u{1B}[4;8s\u{1B}8".utf8))
        #expect(source.geometry.cursor == TerminalCursor(row: 0, column: 0, isPendingWrap: false))
        var replica = try replicate(source)
        #expect(replica.geometry.cursor == source.geometry.cursor)
        expectSameMarginState(replica, source)

        let continuation = Array("X\u{1B}[HY".utf8)
        source.feed(continuation)
        replica.feed(continuation)
        #expect(replica.screenText == source.screenText)
    }

    @Test("a saved cursor outside narrowed margins replays unclamped")
    func savedCursorOutsideMarginsReplaysUnclamped() throws {
        // Intent: a saved cursor that lies outside the margins because it was saved before they
        //   narrowed comes back from the replica where it comes back from the source.
        // Why it exists: replaying it after the margins, or under their DECOM addressing, would
        //   clamp it to the right margin (plan/2026-10-02-1848/PO6).
        // Scenario: a shell saves its cursor near the right edge, then a program narrows the
        //   margins, and the pane reconnects before the program resets them.
        var source = try #require(Terminal(columns: 8, rows: 3))
        source.feed(Array("\u{1B}[2;7H\u{1B}7\u{1B}[?69h\u{1B}[2;4s".utf8))
        var replica = try replicate(source)
        expectSameMarginState(replica, source)

        let restore = Array("\u{1B}[?69l\u{1B}8".utf8)
        source.feed(restore)
        replica.feed(restore)
        #expect(source.geometry.cursor == TerminalCursor(row: 1, column: 6, isPendingWrap: false))
        expectObservableState(replica, equals: source, phase: "restored outside the margins")
    }

    @Test("a saved pending wrap replays under the margins it was saved with")
    func savedPendingWrapReplaysUnderItsOwnMargins() throws {
        // Intent: pin plan/2026-10-02-1848/I10 for a saved slot whose pending wrap was latched
        //   at a right margin that is no longer in force.
        // Why it exists: the replica latches a pending wrap only by printing at a right
        //   margin. Latching it under the margins the replica holds at replay time printed the
        //   cell one column too far right and saved a cursor past it.
        // Scenario: probe E from the review of commit 93894c07. The slot saves a pending wrap
        //   at column 5 under margins 1-5, mode 69 is reset, and a restore then prints.
        var source = try #require(Terminal(columns: 8, rows: 3))
        source.feed(Array("\u{1B}[?69h\u{1B}[1;5s\u{1B}[1;5Hx\u{1B}7\u{1B}[?69l\u{1B}[3;1H".utf8))
        var replica = try replicate(source)
        expectSameMarginState(replica, source)

        let restore = Array("\u{1B}8Q".utf8)
        source.feed(restore)
        replica.feed(restore)
        #expect(source.geometry.cursor == TerminalCursor(row: 0, column: 5, isPendingWrap: false))
        expectObservableState(replica, equals: source, phase: "restored saved pending wrap")

        // The slot still holds the pending wrap, so a restore under the original margins
        // latches it again in both terminals.
        let reenter = Array("\u{1B}[?69h\u{1B}[1;5s\u{1B}8Z".utf8)
        source.feed(reenter)
        replica.feed(reenter)
        expectObservableState(replica, equals: source, phase: "restored under the original margins")
    }

    @Test("a retained alternate screen's saved pending wrap replays under its own margins")
    func retainedAlternateSavedPendingWrapReplaysUnderItsOwnMargins() throws {
        // Intent: the retained alternate screen's saved slot round-trips a pending wrap latched
        //   at a right margin narrower than the screen (plan/2026-10-02-1848/I10).
        // Why it exists: the retained screen's slot was replayed under full-width margins, so
        //   its latching print landed short of any margin and no pending wrap was saved.
        // Scenario: probe A from the review of commit 93894c07.
        var source = try #require(Terminal(columns: 8, rows: 3))
        source.feed(Array("\u{1B}[?47h\u{1B}[?69h\u{1B}[3;6s\u{1B}[1;3Habcd\u{1B}7\u{1B}[?47l".utf8))
        var replica = try replicate(source)
        expectSameMarginState(replica, source)

        let reenter = Array("\u{1B}[?47h\u{1B}8X".utf8)
        source.feed(reenter)
        replica.feed(reenter)
        #expect(source.geometry.cursor == TerminalCursor(row: 1, column: 3, isPendingWrap: false))
        expectObservableState(replica, equals: source, phase: "retained saved pending wrap")
    }

    @Test("a retained alternate screen's saved cursor under DECOM keeps its row")
    func retainedAlternateSavedOriginCursorKeepsItsRow() throws {
        // Intent: a retained saved slot saved under DECOM with a top margin comes back on the
        //   same row (plan/2026-10-02-1848/I10).
        // Why it exists: the slot was addressed relative to the source's top margin while the
        //   replica held none yet, so it landed one row too high.
        // Scenario: the out-of-scope probe from the review of commit 93894c07.
        var source = try #require(Terminal(columns: 8, rows: 4))
        source.feed(Array(
            "\u{1B}[?47h\u{1B}[2;4r\u{1B}[?6h\u{1B}[2;2H\u{1B}7\u{1B}[?6l\u{1B}[?47l".utf8
        ))
        var replica = try replicate(source)

        let reenter = Array("\u{1B}[?47h\u{1B}8X".utf8)
        source.feed(reenter)
        replica.feed(reenter)
        #expect(source.geometry.cursor?.row == 2)
        expectObservableState(replica, equals: source, phase: "retained saved origin cursor")
    }

    @Test("a saved pending wrap over a blanked cell round-trips", arguments: [
        "abcdef\u{1B}7\u{1B}[2J",
        "\u{1B}[3;1Habcdef\u{1B}7\r\n",
        "\u{1B}[?47habcdef\u{1B}7\u{1B}[?47l\u{1B}[?1049h\u{1B}[?1049l\u{1B}[?47h",
    ])
    func savedPendingWrapOverBlankedCellRoundTrips(input: String) throws {
        // Intent: the replica's saved slot keeps the pending wrap, so a restore and a print
        //   wrap in both terminals (plan/2026-10-02-1848/I10).
        // Why it exists: the slot's cell was blanked after the save, so the replica cannot
        //   latch the wrap by reprinting it.
        var source = try #require(Terminal(columns: 6, rows: 3))
        source.feed(Array(input.utf8))
        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "synchronized")

        let restore = Array("\u{1B}8X".utf8)
        source.feed(restore)
        replica.feed(restore)
        expectObservableState(replica, equals: source, phase: "restored and printed")
    }

    @Test("a live pending wrap latched at a margin since reset replays")
    func livePendingWrapFromResetMarginsReplays() throws {
        // Intent: the live cursor's pending wrap round-trips when it was latched at a right
        //   margin that mode 69's reset has since removed (plan/2026-10-02-1848/I10).
        // Why it exists: resetting mode 69 keeps the cursor and its pending wrap, but the
        //   replica could latch it only under the full-width margins it then held.
        // Scenario: a program prints to a right margin at column 4 and resets mode 69 just
        //   before the pane reconnects.
        var source = try #require(Terminal(columns: 8, rows: 3))
        source.feed(Array("\u{1B}[?69h\u{1B}[1;4sabcd\u{1B}[?69l".utf8))
        #expect(source.geometry.cursor == TerminalCursor(row: 0, column: 3, isPendingWrap: true))
        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "live pending wrap")
        expectSameMarginState(replica, source)

        source.feed(Array("X".utf8))
        replica.feed(Array("X".utf8))
        expectObservableState(replica, equals: source, phase: "print after live pending wrap")
    }

    @Test("state bytes preserve pending autowrap")
    func reconstructsPendingAutowrap() throws {
        // Intent: retain the cursor boundary after printing exactly through the right margin.
        // Why it exists: the next printable byte must wrap only when the source would wrap it.
        // Scenario: the fence lands after the margin cell and before the next printable byte.
        var source = try #require(Terminal(columns: 4, rows: 2))
        source.feed(Array("abcX".utf8))

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(columns: synchronization.columns, rows: synchronization.rows))
        resumed.feed(synchronization.bytes)
        expectObservableState(resumed, equals: source, phase: "pending wrap")

        source.feed(Array("Y".utf8))
        resumed.feed(Array("Y".utf8))
        expectObservableState(resumed, equals: source, phase: "wrapped")
    }

    @Test("state bytes preserve one linked derived wide-wrap gap")
    func reconstructsDerivedWideWrapGap() throws {
        // Intent: synchronization carries the visible spacer projection and its following wide
        //   glyph once, with the follower's current style, hyperlink, and run identity intact.
        // Why it exists: the source stores a plain wrap-time blank at the margin, so serializing
        //   stored rows would lose the projected cell or emit the wide head twice to restyle it.
        // Scenario: a blue linked glyph wraps early, its live head is redrawn red, and a fresh
        //   terminal resumes from the resulting state fence.
        var source = try #require(Terminal(columns: 4, rows: 2))
        source.feed(Array(
            "\u{1B}[44m\u{1B}]8;id=sync-gap;https://gap.test\u{7}"
                .appending("\u{1B}[1;4H\u{754C}\u{1B}[2;1H\u{1B}[41m\u{754C}\u{1B}]8;;\u{7}")
                .utf8
        ))
        #expect(source.cell(row: 0, column: 3)?.kind == .spacerHead)
        #expect(source.cell(row: 0, column: 3)?.style.background == .indexed(1))

        let synchronization = source.stateSynchronization
        let wideBytes = Array("\u{754C}".utf8)
        let wideEmissionCount = synchronization.bytes.indices.reduce(into: 0) { count, index in
            guard index + wideBytes.count <= synchronization.bytes.count else { return }
            if Array(synchronization.bytes[index..<(index + wideBytes.count)]) == wideBytes {
                count += 1
            }
        }
        #expect(wideEmissionCount == 1)

        var resumed = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        resumed.feed(synchronization.bytes)

        expectObservableState(resumed, equals: source, phase: "derived wide-wrap gap")
        let sourceGap = try #require(source.activatableLink(at: .init(row: 0, column: 3)))
        let resumedGap = try #require(resumed.activatableLink(at: .init(row: 0, column: 3)))
        let resumedHead = try #require(resumed.activatableLink(at: .init(row: 1, column: 0)))
        #expect(resumedGap == sourceGap)
        #expect(resumedGap == resumedHead)
        #expect(resumedGap.matchesActivation(resumedHead))
    }

    @Test("state bytes preserve a blank wide-wrap row in the live primary grid")
    func reconstructsBlankWideWrapRowInPrimaryGrid() throws {
        // Intent: serialize the projected spacer that a live primary row derives at its margin.
        // Why it exists: raw grid storage keeps that margin as default padding, which lets the
        //   following wide head print on the wrong row during replay.
        // Scenario: a default-pen wide glyph wraps from the last column of a blank 4x2 grid.
        var source = try #require(Terminal(columns: 4, rows: 2))
        source.feed(Array("\u{1B}[4G\u{754C}".utf8))

        try expectRoundTrip(of: source, phase: "blank primary wide wrap")
    }

    @Test("state bytes preserve a blank wide-wrap row on the active alternate screen")
    func reconstructsBlankWideWrapRowOnActiveAlternateScreen() throws {
        // Intent: project each active alternate row through the same margin rule as primary rows.
        // Why it exists: alternate grids have no history store but derive the same live spacer.
        // Scenario: a default-pen wide glyph wraps from a blank row after DECSET 1049.
        var source = try #require(Terminal(columns: 4, rows: 2))
        source.feed(Array("\u{1B}[?1049h\u{1B}[4G\u{754C}".utf8))

        try expectRoundTrip(of: source, phase: "blank active alternate wide wrap")
    }

    @Test("state bytes preserve a blank wide-wrap row on a retained alternate screen")
    func reconstructsBlankWideWrapRowOnRetainedAlternateScreen() throws {
        // Intent: serialize a derived spacer retained on an inactive alternate grid.
        // Why it exists: mode 47 preserves alternate content, so active-grid comparison cannot
        //   prove the offscreen row survived synchronization.
        // Scenario: a wide glyph wraps on the alternate, both terminals leave it, synchronize,
        //   and then re-enter mode 47 to compare the retained grid.
        var source = try #require(Terminal(columns: 4, rows: 2))
        source.feed(Array("\u{1B}[?47h\u{1B}[4G\u{754C}\u{1B}[?47l".utf8))

        let synchronization = source.stateSynchronization
        var replica = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        replica.feed(synchronization.bytes)

        let reentry = Array("\u{1B}[?47h".utf8)
        source.feed(reentry)
        replica.feed(reentry)
        expectObservableState(replica, equals: source, phase: "blank retained alternate wide wrap")
    }

    @Test("row state precedes a deferred wide head")
    func reconstructsMarksAcrossBlankWideWrapRow() throws {
        // Intent: apply each synchronized semantic mark to the row it describes.
        // Why it exists: printing a deferred wide head wraps to the follower before later bytes
        //   can address the spacer row's state.
        // Scenario: a prompt-marked blank row wraps into a follower marked as output.
        var source = try #require(Terminal(columns: 4, rows: 2))
        source.feed(Array(
            "\u{1B}]133;A\u{7}\u{1B}[4G\u{754C}\u{1B}]133;C\u{7}".utf8
        ))

        try expectRoundTrip(of: source, phase: "wide-wrap row marks")
    }

    @Test("seeded synchronization round trips projected row shapes")
    func seededProjectedRowRoundTrips() throws {
        // Intent: reproduce every observable row and cell after mixed writes, jumps, and erases.
        // Why it exists: styling accidentally hid the blank wide-wrap failure in the focused test.
        // Scenario: one fixed random stream drives narrow and wide glyphs, horizontal cursor
        //   jumps, and line erases across 300 small terminals before their state fences.
        var random = SynchronizationRandom(state: 250)
        for iteration in 0..<300 {
            var source = try #require(Terminal(columns: 4, rows: 3))
            for _ in 0..<2 {
                let bytes: [UInt8] = switch (random.next() >> 32) % 8 {
                case 0: Array("a".utf8)
                case 1: Array("Z".utf8)
                case 2: Array("\u{754C}".utf8)
                case 3: Array("\u{1B}[\(((random.next() >> 32) % 4) + 1)G".utf8)
                default: Array("\u{1B}[K".utf8)
                }
                source.feed(bytes)
            }

            try expectRoundTrip(of: source, phase: "seeded iteration \(iteration)")
        }
    }

    @Test("seeded synchronization round trips screen switches under left/right margins")
    func seededMarginScreenSwitchRoundTrips() throws {
        // Intent: reproduce every observable row and cell, and the next output's effect, after
        //   mixed prints, screen switches, and margin changes.
        // Why it exists: the seeded row-shape stream never switched screens or set margins, so
        //   it missed a pending wrap that an inactive screen kept from narrower margins.
        // Scenario: one fixed random stream drives 300 small terminals through prints, cursor
        //   jumps, DECSC/DECRC, line feeds, ED, modes 47, 1049 and 69, and DECSLRM before their
        //   state fences. It enters the alternate screen only from the primary and prints no
        //   wide glyph: bugs in those paths are open (plan/2026-10-02-1848/FU6).
        var random = SynchronizationRandom(state: 69)
        func pick(_ count: UInt64) -> UInt64 { (random.next() >> 32) % count }
        for iteration in 0..<300 {
            var source = try #require(Terminal(columns: 6, rows: 3))
            for _ in 0..<20 {
                let bytes: String = switch pick(16) {
                case 0, 1: "a"
                case 2: "bcd"
                case 3: "\u{1B}[\(pick(3) + 1);\(pick(6) + 1)H"
                case 4, 5: "\u{1B}[?69h"
                case 6: "\u{1B}[?69l"
                case 7, 8: "\u{1B}[\(pick(3) + 1);\(pick(3) + 4)s"
                case 9, 10: "\u{1B}7"
                case 11: "\u{1B}8"
                case 12: "\r\n"
                case 13: "\u{1B}[2J"
                default:
                    "\u{1B}[?\(pick(2) == 0 ? "47" : "1049")"
                        + (source.isAlternateScreenActive ? "l" : "h")
                }
                source.feed(Array(bytes.utf8))
            }

            var replica = try replicate(source)
            expectObservableState(replica, equals: source, phase: "seeded iteration \(iteration)")
            expectSameMarginState(replica, source)
            let continuation = Array("X\u{1B}[?47l\u{1B}[?1049l\u{1B}8Y".utf8)
            source.feed(continuation)
            replica.feed(continuation)
            expectObservableState(replica, equals: source, phase: "seeded continuation \(iteration)")
        }
    }

    #if os(macOS)
    @Test("an inactive primary screen's pending wrap from narrower margins can be synchronized")
    func inactivePrimaryPendingWrapSynchronizes() async {
        // Intent: state sync encodes a terminal whose inactive primary screen latched a pending
        //   wrap at a right margin the live screen has since narrowed.
        // Why it exists: the encoder replays the primary's control state while the alternate
        //   screen is live, and the screen going out kept its pending wrap. The encoder's
        //   pending-wrap precondition then failed, and every pane encodes on reconnect.
        // Scenario: the probe from the review of commit 6c1a3cd3.
        await #expect(processExitsWith: .success) {
            guard var source = Terminal(columns: 8, rows: 3) else { return }
            source.feed(Array("\u{1B}[?69h\u{1B}[1;5sabcde\u{1B}[?47h\u{1B}[1;3s".utf8))
            _ = source.stateSynchronization
        }
        await #expect(processExitsWith: .success) {
            guard var source = Terminal(columns: 8, rows: 3) else { return }
            source.feed(Array("\u{1B}[?69h\u{1B}[1;5sabcde\u{1B}[?1049h\u{1B}[1;3s".utf8))
            _ = source.stateSynchronization
        }
    }

    @Test("a wrap from a pending wrap latched at a reset right margin can be synchronized")
    func wrapFromResetMarginSynchronizes() async {
        // Intent: state sync encodes a terminal after a print wraps from a pending wrap that a
        //   narrower right margin latched before mode 69 reset.
        // Why it exists: that wrap marked a row whose text stops short of the screen edge, and
        //   the encoder's soft-wrap precondition then failed on every reconnect.
        // Scenario: the FU3 probe from the review of commit 93894c07.
        await #expect(processExitsWith: .success) {
            guard var source = Terminal(columns: 8, rows: 3) else { return }
            source.feed(Array("\u{1B}[?69h\u{1B}[1;4sabcd\u{1B}[?69lX".utf8))
            _ = source.stateSynchronization
        }
    }

    @Test("a resize that moves a cursor to another row clears its pending wrap", arguments: [
        ("\u{1B}[?1049h\u{1B}[5;1Habcdef", ""),
        ("\u{1B}[?47h\u{1B}[5;1Habcdef", ""),
        ("\u{1B}[?1049h\u{1B}[5;1Habcdef\u{1B}7\u{1B}[H", "\u{1B}8"),
        ("\u{1B}[?47h\u{1B}[5;1Habcdef\u{1B}7\u{1B}[H", "\u{1B}8"),
    ])
    func resizeThatMovesTheCursorRowClearsItsPendingWrap(input: String, restore: String) throws {
        // Intent: a pending wrap stays on the row it was latched on. A row shrink that keeps
        //   the alternate screen's top rows clamps a cursor or saved slot on a dropped row up
        //   to the new last row, so its wrap must go: a print there overwrites the last cell.
        // Why it exists: the live case left the wrap over a blank padding cell and crashed
        //   state sync (plan/2026-10-02-1848, entry 11).
        var source = try #require(Terminal(columns: 6, rows: 5))
        source.feed(Array(input.utf8))
        source.resize(columns: 6, rows: 3)
        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "synchronized")

        let print = Array("\(restore)X".utf8)
        source.feed(print)
        replica.feed(print)
        #expect(source.geometry.cursor == TerminalCursor(row: 2, column: 5, isPendingWrap: true))
        expectObservableState(replica, equals: source, phase: "printed")
    }

    @Test("an open hyperlink pen does not leak onto the alternate screen's unlinked cells")
    func hyperlinkPenDoesNotLeakIntoAlternatePaint() throws {
        // Intent: the replica's alternate cells carry the source's links, and its pen the
        //   source's pen.
        // Why it exists: the primary's control state sent the open pen past the writer's
        //   record of the current link, so the alternate paint never closed it and every
        //   unlinked cell took the link (plan/2026-10-02-1848, entry 12).
        var source = try #require(Terminal(columns: 6, rows: 3))
        source.feed(Array("\u{1B}[?1049habc\u{1B}]8;;http://x\u{7}".utf8))
        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "synchronized")

        let print = Array("d".utf8)
        source.feed(print)
        replica.feed(print)
        expectObservableState(replica, equals: source, phase: "printed with the pen")
    }

    @Test("a pending wrap that crosses a screen switch round-trips", arguments: [
        "abcdef\u{1B}[?47h",
        "abcdef\u{1B}[?1049h",
        "abcdef\u{1B}[?47h\u{1B}[?47l",
        "abcdef\u{1B}[?1049h\u{1B}[?1049l",
        "\u{1B}[?47hxyz\u{1B}[?47labcdef\u{1B}[?47h",
        "abcdef\u{1B}[?47hX",
        "abcdef\u{1B}[?1049hX",
    ])
    func pendingWrapAcrossScreenSwitchRoundTrips(input: String) throws {
        // Intent: the replica holds the source's pending wrap after a switch, though the cell
        //   under it on the live screen never reached the margin, and the row that wrap then
        //   marks soft-wrapped round-trips too (plan/2026-10-02-1848, entry 14).
        var source = try #require(Terminal(columns: 6, rows: 3))
        source.feed(Array(input.utf8))
        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "synchronized")

        let print = Array("Y".utf8)
        source.feed(print)
        replica.feed(print)
        expectObservableState(replica, equals: source, phase: "printed")
    }

    @Test("a resize that pushes the inactive primary's cursor row into history keeps the live wrap",
          arguments: ["47", "1049"])
    func inactivePrimaryShrinkKeepsLiveAlternateWrap(mode: String) throws {
        // Intent: a resize clears the terminal's pending wrap only for the live screen's
        //   cursor. The inactive primary's cursor row leaving for history says nothing about
        //   the alternate's wrap (plan/2026-10-02-1848, entry 14).
        // Why it exists: once the flag left the screens, the primary's resize clears could
        //   reach the live alternate's wrap.
        var source = try #require(Terminal(columns: 6, rows: 5))
        source.feed(Array("\u{1B}[5;1Hx\u{1B}[1;1H\u{1B}[?\(mode)habcdef".utf8))
        source.resize(columns: 6, rows: 3)
        #expect(source.geometry.cursor == TerminalCursor(row: 0, column: 5, isPendingWrap: true))
        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "synchronized")

        let print = Array("Y".utf8)
        source.feed(print)
        replica.feed(print)
        #expect(source.geometry.cursor == TerminalCursor(row: 1, column: 1, isPendingWrap: false))
        expectObservableState(replica, equals: source, phase: "printed")
    }

    @Test("a width change that parks a cursor on row 0 because its row left clears its pending wrap", arguments: [
        // The review's live repro prints `abあc` on row 2; a narrow row keeps this test off
        // FU8's spacer divergence in the refolded history row.
        ("\u{1B}[2;1Habcd\u{1B}[3;1Hz\u{1B}[1;1Habcdef", ""),
        ("\u{1B}[2;1Habcdefgh\u{1B}[3;1Hz\u{1B}[1;1Habcdef\u{1B}7\u{1B}[3;2H", "\u{1B}8"),
    ])
    func widthChangeThatParksTheCursorClearsItsPendingWrap(input: String, restore: String) throws {
        // Intent: the refold parks a cursor or saved slot whose row it pushed above the
        //   viewport on row 0, and the wrap does not go with it: the next print lands on row 0
        //   instead of wrapping from a row the wrap was never latched on.
        // Why it exists: the width leg kept the wrap where the height leg already dropped it
        //   (plan/2026-10-02-1848, entry 15, from the review of 21c6a691).
        var source = try #require(Terminal(columns: 8, rows: 3))
        source.feed(Array(input.utf8))
        source.resize(columns: 3, rows: 3)
        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "synchronized")

        let print = Array("\(restore)X".utf8)
        source.feed(print)
        replica.feed(print)
        #expect(source.geometry.cursor?.row == 0)
        expectObservableState(replica, equals: source, phase: "printed")
    }

    @Test("narrowing the primary below the cursor's column keeps its distance, and state sync carries it", arguments: [
        // An empty line whose cursor distance ends exactly at the new margin: a pending wrap.
        (6, 3, "\u{1B}[1;3H", 2, 3, TerminalCursor(row: 0, column: 1, isPendingWrap: true), [false, false, false]),
        // A cursor that crossed a ?47 switch past an empty line: the refold opens a row for it.
        (8, 2, "\u{1B}[?47hああ\u{1B}[?47l", 3, 7, TerminalCursor(row: 1, column: 1, isPendingWrap: false),
         [true, false, false, false, false, false, false]),
    ])
    func narrowingBelowTheCursorColumnRoundTrips(
        columns: Int,
        rows: Int,
        input: String,
        newColumns: Int,
        newRows: Int,
        cursor: TerminalCursor,
        softWraps: [Bool]
    ) throws {
        // Intent: the refold keeps a parked cursor's distance from its line head as folded
        //   blanks (the audit's REFLOW-1), so a soft-wrapped row may hold only padding, and
        //   state sync rebuilds that row, the cursor, and what a print and a widen do next.
        // Why it exists: both inputs crashed the state-sync encoder on the precondition "a
        //   projected soft-wrapped row must reach its margin" until commit dcb43e34 dropped it
        //   (plan/2026-10-02-1848, entry 16). ghostty
        //   clamps such a cursor into the last column instead
        //   (`references/ghostty/src/terminal/PageList.zig#reflowRow`); DanTerm keeps the
        //   distance on purpose, so the padding row's soft-wrap claim is right.
        var source = try #require(Terminal(columns: columns, rows: rows))
        source.feed(Array(input.utf8))
        let oldColumn = try #require(source.geometry.cursor?.column)
        source.resize(columns: newColumns, rows: newRows)
        #expect(source.geometry.cursor == cursor)
        #expect(source.geometry.rows.map(\.isSoftWrapped) == softWraps)
        #expect(source.fullHistoryText == "")
        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "synchronized")

        let print = Array("X".utf8)
        source.feed(print)
        replica.feed(print)
        expectObservableState(replica, equals: source, phase: "printed")

        // Widening absorbs the padding rows, and X lands where the cursor sat before.
        source.resize(columns: columns, rows: rows)
        replica.resize(columns: columns, rows: rows)
        #expect(source.geometry.cursor == TerminalCursor(row: 0, column: oldColumn + 1, isPendingWrap: false))
        #expect(source.screenText.hasPrefix(String(repeating: " ", count: oldColumn) + "X"))
        expectObservableState(replica, equals: source, phase: "widened")
    }

    /// One step of a scripted source: bytes to feed, or a resize.
    enum ScriptStep: Sendable {
        case feed(String)
        case resize(columns: Int, rows: Int)
    }

    @Test("state sync reaches the row after a soft-wrapped row without losing either row's wrap claim", arguments: [
        // A padding row from the refold scrolls into history: an LF at the bottom severed the
        // claim of the row it left.
        (6, 2, [ScriptStep.feed("\u{1B}[1;6H"), .resize(columns: 2, rows: 2)]),
        // A padding row after a row that wrapped by autowrap: nothing printed, so its state
        // landed on the row before it and the row itself was lost.
        (6, 2, [.feed("ab\u{1B}[1;6H"), .resize(columns: 2, rows: 2)]),
        // The review's case 32: the height leg parks the cursor, the width leg opens a padding
        // row for it, and that row goes into history.
        (5, 6, [
            .feed("\u{1B}[1;3H\u{1B}[6;1Hz"), .resize(columns: 7, rows: 7),
            .feed("\u{1B}[3;1Habcdeあ"), .resize(columns: 4, rows: 2), .feed("\u{1B}[K"),
        ]),
        // An erase at the head of a continuation row: the CUF over it cleared the wrap.
        (6, 3, [.feed("abcdefghij\u{1B}[2;1H\u{1B}[2X")]),
        // The review's case 662: a row whose wide head the row before it printed.
        (6, 6, [.feed("\u{1B}[?69l"), .resize(columns: 2, rows: 6), .feed("\u{1B}[6;1Hzああ")]),
    ])
    func synchronizationReachesTheRowAfterASoftWrap(
        columns: Int,
        rows: Int,
        steps: [ScriptStep]
    ) throws {
        // Intent: every soft-wrapped row keeps its claim through a sync, wherever its painted
        //   cells stop and whatever starts the row after it.
        // Why it exists: commit dcb43e34 sent CR LF after a soft-wrapped row that stops short
        //   of the margin, and an LF at the bottom severs that row's claim. A row that starts
        //   with padding after an autowrap printed nothing, so it never left the row before.
        //   The review of dcb43e34 found these (plan/2026-10-02-1848, entry 16).
        var source = try #require(Terminal(columns: columns, rows: rows))
        for step in steps {
            switch step {
            case let .feed(text): source.feed(Array(text.utf8))
            case let .resize(columns, rows): source.resize(columns: columns, rows: rows)
            }
        }
        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "synchronized")
        #expect(replica.fullHistoryText == source.fullHistoryText)

        let print = Array("X\r\n\r\n\r\n".utf8)
        source.feed(print)
        replica.feed(print)
        expectObservableState(replica, equals: source, phase: "printed")
    }

    @Test("state sync reaches the next row with a neutral pen, so a scroll fills no background", arguments: [
        // A soft-wrapped row that stops short of the margin: the latch path.
        (6, 1, "\u{1B}[?47habcdef\u{1B}[?47lX\u{1B}[1;1H\u{1B}[44mx\u{1B}[0m"),
        // A soft-wrapped row that reaches the margin: its own last print wraps.
        (4, 1, "abcde\u{1B}[1;1H\u{1B}[44mx\u{1B}[0m"),
        // A row that wraps before a wide head in a colored pen.
        (3, 1, "ab\u{1B}[44mあ\u{1B}[0m"),
    ])
    func synchronizationWrapsIntoTheNextRowWithANeutralPen(columns: Int, rows: Int, input: String) throws {
        // Intent: the print that carries the replica into the next row of a soft-wrapped line
        //   uses the default pen, so a scroll it causes fills the new row with no background.
        // Why it exists: the writer wrapped by printing a cell with that cell's own pen, and a
        //   scroll at the bottom erased the new row in the pen's background, which the paint's
        //   CUF over default padding never undid (plan/2026-10-02-1848, entry 22).
        var source = try #require(Terminal(columns: columns, rows: rows))
        source.feed(Array(input.utf8))
        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "synchronized")
        #expect(replica.fullHistoryText == source.fullHistoryText)

        let print = Array("Y\r\n\r\n".utf8)
        source.feed(print)
        replica.feed(print)
        expectObservableState(replica, equals: source, phase: "printed")
    }

    @Test("state sync erases the row a deferred wide head opens in the default pen", arguments: [
        (3, 1, [ScriptStep.feed("ab\u{1B}[44mあ\u{1B}[0m\u{1B}[K")]),
        (3, 2, [.feed("xx\r\nab\u{1B}[44mあ\u{1B}[0m\u{1B}[K")]),
        (4, 2, [.feed("\u{1B}[44m"), .resize(columns: 3, rows: 6), .feed("\u{1B}[2;1Habcあ"), .resize(columns: 4, rows: 1)]),
        (8, 1, [.feed("abcdefaあb\u{1B}[31m\u{1B}[3;1Habcdeあ")]),
        (5, 3, [.feed("abcdef\u{1B}[31m"), .resize(columns: 4, rows: 1), .feed("\u{1B}[1;1HZ")]),
    ])
    func synchronizationErasesTheRowADeferredWideHeadOpens(
        columns: Int,
        rows: Int,
        steps: [ScriptStep]
    ) throws {
        // Intent: the wide head that the writer prints at the margin to make the replica's wide
        //   wrap leaves no trace of its pen on the row it opens.
        // Why it exists: when that wrap scrolled during the paint, the erase filled the new row
        //   in the head's pen, background and foreground alike, and the paint skipped the row's
        //   default padding, so the fill stayed (plan/2026-10-02-1848, entry 23; the last two
        //   cases are the entry 19 review's O1).
        var source = try #require(Terminal(columns: columns, rows: rows))
        for step in steps {
            switch step {
            case let .feed(text): source.feed(Array(text.utf8))
            case let .resize(columns, rows): source.resize(columns: columns, rows: rows)
            }
        }
        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "synchronized")

        let print = Array("Y\r\n\r\n".utf8)
        source.feed(print)
        replica.feed(print)
        expectObservableState(replica, equals: source, phase: "printed")
    }

    @Test("the wide wrap state applies only over a blank margin cell")
    func wideWrapStateNeedsABlankMargin() throws {
        // Intent: `OSC 133;S;wrap=wide` cannot mark a row whose margin holds a printed cell.
        // Why it exists: the mark made history drop the "d" of `abcd` while a widen kept it,
        //   a state no print can reach (plan/2026-10-02-1848, entry 22).
        var terminal = try #require(Terminal(columns: 4, rows: 3))
        terminal.feed(Array("abcde\u{1B}[1;1H\u{1B}]133;S;wrap=wide\u{7}\u{1B}[3;1H\r\n".utf8))
        #expect(terminal.scrollbackRowCount == 1)
        #expect(terminal.fullHistoryText.hasPrefix("abcde"))
    }

    @Test("state sync keeps the spacer head of a row that wrapped before a wide character", arguments: [
        // The live row: the wide print wrapped it, and the cursor went back to it.
        (3, 4, [ScriptStep.feed("ああ\u{1B}[H")]),
        // The refold wrapped it, and parked the cursor on it.
        (8, 3, [.feed("\u{1B}[2;1Habあc\u{1B}[3;1Hz\u{1B}[1;1Habcdef"), .resize(columns: 3, rows: 3)]),
    ])
    func synchronizationKeepsTheCursorRowsWideWrapSpacer(
        columns: Int,
        rows: Int,
        steps: [ScriptStep]
    ) throws {
        // Intent: a row that wrapped before a wide character keeps its spacer head through a
        //   sync, also when the cursor sits on it.
        // Why it exists: the row state said only "soft", so the cursor row's state, sent last,
        //   dropped the wide-wrap provenance the spacer is derived from, and the replica showed
        //   padding (plan/2026-10-02-1848, entry 17, was FU8).
        var source = try #require(Terminal(columns: columns, rows: rows))
        for step in steps {
            switch step {
            case let .feed(text): source.feed(Array(text.utf8))
            case let .resize(columns, rows): source.resize(columns: columns, rows: rows)
            }
        }
        #expect(source.cell(row: 0, column: 2)?.kind == .spacerHead)
        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "synchronized")

        let print = Array("X\r\n\r\n\r\n".utf8)
        source.feed(print)
        replica.feed(print)
        expectObservableState(replica, equals: source, phase: "printed")
    }

    @Test("state sync keeps the cell geometry after a wide glyph prints over a wide-wrap spacer")
    func synchronizationAfterAWideGlyphOverAWideWrapSpacer() throws {
        // Intent: a wide glyph printed over the spacer head of a row that wrapped before a wide
        //   character leaves the same cells on the replica as on the source.
        // Why it exists: the replica's cell geometry differed while the screen text matched
        //   (plan/2026-10-02-1848, entry 18, was FU6). The cursor ends on the spacer's row, so
        //   its row state, sent last, dropped the wide-wrap provenance; the `wrap=wide` value
        //   from entry 17 fixed it. It predates the plan.
        var source = try #require(Terminal(columns: 6, rows: 3))
        source.feed(Array("\u{1B}[?1049h\u{1B}7ab\u{1B}7ab\u{1B}[4Gab界\u{1B}8界".utf8))
        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "synchronized")

        let print = Array("X\r\n\r\n\r\n".utf8)
        source.feed(print)
        replica.feed(print)
        expectObservableState(replica, equals: source, phase: "printed")
    }

    @Test("a primary height shrink that pushes a cursor's row into history clears its pending wrap", arguments: [
        ("\u{1B}[3;1Hghijk\u{1B}[5;1Hx\u{1B}[1;1Habcdef", ""),
        ("abcdef\u{1B}7\u{1B}[5;1Hx", "\u{1B}8"),
    ])
    func primaryShrinkThatPushesTheCursorRowIntoHistoryClearsItsPendingWrap(
        input: String,
        restore: String
    ) throws {
        // Intent: a pending wrap stays on the row it was latched on. A content row below the
        //   cursor stops the blank-row trim, so the shrink pushes the cursor's own row into
        //   history and parks the cursor or saved slot on row 0, under another row's cell.
        // Why it exists: the wrap survived there, so the next print wrapped from a cell that
        //   never reached the margin (plan/2026-10-02-1848, entry 13).
        var source = try #require(Terminal(columns: 6, rows: 5))
        source.feed(Array(input.utf8))
        source.resize(columns: 6, rows: 3)
        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "synchronized")

        let print = Array("\(restore)X".utf8)
        source.feed(print)
        replica.feed(print)
        #expect(source.geometry.cursor == TerminalCursor(row: 0, column: 5, isPendingWrap: true))
        expectObservableState(replica, equals: source, phase: "printed")
    }

    @Test("a primary pending wrap on a row a height shrink pushes into history can be synchronized")
    func primaryShrinkPendingWrapSynchronizes() async {
        // Intent: state sync encodes the live cursor after a shrink parked it on another row.
        // Why it exists: the wrap stayed over the wide character the new row 0 ends in, so
        //   the encoder's live-cursor precondition failed and every reconnect crashed the app.
        // Scenario: the entry 13 probe from the review of 04de7cc6 (plan/2026-10-02-1848).
        await #expect(processExitsWith: .success) {
            guard var source = Terminal(columns: 6, rows: 5) else { return }
            source.feed(Array("\u{1B}[3;1Habcdeあ\u{1B}[5;1Hx\u{1B}[1;1Habcdef".utf8))
            source.resize(columns: 6, rows: 3)
            _ = source.stateSynchronization
        }
    }

    @Test("a live alternate screen with a pending wrap on a row a resize drops can be synchronized")
    func resizedAlternatePendingWrapSynchronizes() async {
        // Intent: state sync encodes the live cursor after a row shrink clamped it upward.
        // Why it exists: the clamp kept the pending wrap over a blank padding cell, so the
        //   encoder's live-cursor precondition failed and every reconnect crashed the app.
        // Scenario: the entry 11 probe from the review of commits 6-8 (plan/2026-10-02-1848).
        await #expect(processExitsWith: .success) {
            guard var source = Terminal(columns: 6, rows: 5) else { return }
            source.feed(Array("\u{1B}[?1049h\u{1B}[5;1Habcdef".utf8))
            source.resize(columns: 6, rows: 3)
            _ = source.stateSynchronization
        }
        await #expect(processExitsWith: .success) {
            guard var source = Terminal(columns: 6, rows: 5) else { return }
            source.feed(Array("\u{1B}[?47h\u{1B}[5;1Habcdef".utf8))
            source.resize(columns: 6, rows: 3)
            _ = source.stateSynchronization
        }
    }

    @Test("a saved pending wrap over a cell blanked since can be synchronized")
    func savedPendingWrapOverBlankedCellSynchronizes() async {
        // Intent: state sync encodes a saved slot whose pending wrap no longer has the printed
        //   cell under it.
        // Why it exists: the encoder latched a saved pending wrap by reprinting that cell, and
        //   its precondition failed on every reconnect once an erase, a scroll, or a 1049 entry
        //   had blanked it. xterm keeps the slot's wrap flag whatever happens to the cell
        //   (`references/xterm/cursor.c#CursorRestoreFlags`).
        // Scenario: the three entry 8 probes from the review of commit 6c1a3cd3.
        await #expect(processExitsWith: .success) {
            guard var source = Terminal(columns: 6, rows: 3) else { return }
            source.feed(Array("abcdef\u{1B}7\u{1B}[2J".utf8))
            _ = source.stateSynchronization
        }
        await #expect(processExitsWith: .success) {
            guard var source = Terminal(columns: 6, rows: 3) else { return }
            source.feed(Array("\u{1B}[3;1Habcdef\u{1B}7\r\n".utf8))
            _ = source.stateSynchronization
        }
        await #expect(processExitsWith: .success) {
            guard var source = Terminal(columns: 6, rows: 3) else { return }
            source.feed(Array("\u{1B}[?47habcdef\u{1B}7\u{1B}[?47l\u{1B}[?1049h\u{1B}[?1049l".utf8))
            _ = source.stateSynchronization
        }
    }
    #endif

    @Test("a projected soft wrap that stops before the margin round-trips")
    func softWrapThatStopsBeforeItsMarginRoundTrips() throws {
        // Intent: a soft-wrapped row whose painted cells stop short of the margin reaches the
        //   next row by CR LF, and its row state carries the wrap claim.
        // Why it exists: the writer used to reach the next row only by autowrap, so it
        //   rejected this shape with a precondition. A pending wrap that crosses a screen
        //   switch can now wrap from a blank cell, so the shape is ordinary
        //   (plan/2026-10-02-1848, entry 14).
        // Scenario: the public input that used to trip that precondition.
        var source = try #require(Terminal(columns: 4, rows: 3))
        source.feed(Array(
            "\u{1B}[4G\u{754C}\u{1B}[2K\u{754C}\r\n\u{1B}[K"
                .appending("\u{1B}[4Ga\u{1B}[2K\u{1B}[2K\u{1B}[K\r\n\u{1B}[K")
                .appending("\u{1B}[2G\u{754C}\u{754C}\r\naZ\u{754C}Z\r\na\u{1B}[2K")
                .utf8
        ))
        var replica = try replicate(source)
        expectObservableState(replica, equals: source, phase: "synchronized")

        let print = Array("YY".utf8)
        source.feed(print)
        replica.feed(print)
        expectObservableState(replica, equals: source, phase: "printed")
    }

    @Test("state bytes preserve a stale wrap claim")
    func reconstructsStaleWrapClaim() throws {
        // Intent: retain the raw wrap transient that line-structure readers deliberately gate.
        // Why it exists: an erased margin cell cannot reveal the printer's surviving wrap claim.
        // Scenario: EL 0 erases the margin after the following character witnessed a soft wrap.
        var source = try #require(Terminal(columns: 10, rows: 3))
        source.feed(Array("AAAAAAAAAABB\u{1B}[H\u{1B}[2Kcccc".utf8))
        #expect(source.rowStructure[0].staleWrapClaim)

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(columns: synchronization.columns, rows: synchronization.rows))
        resumed.feed(synchronization.bytes)
        expectObservableState(resumed, equals: source, phase: "stale wrap")
    }

    @Test("state bytes preserve the last printed cluster after its cell is erased")
    func reconstructsRepeatMemory() throws {
        // Intent: retain REP's source independently from the cells that still remain on screen.
        // Why it exists: a reset reader cannot infer an erased last cluster from the rebuilt grid.
        // Scenario: the fence follows ED 2, then later traffic repeats the erased cluster.
        var source = try #require(Terminal(columns: 4, rows: 1))
        source.feed(Array("A\u{1B}[2J".utf8))

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(columns: synchronization.columns, rows: synchronization.rows))
        resumed.feed(synchronization.bytes)

        let continuation = Array("\u{1B}[2G\u{1B}[b".utf8)
        source.feed(continuation)
        resumed.feed(continuation)
        expectObservableState(resumed, equals: source, phase: "repeat")
    }

    @Test("state bytes preserve an open grapheme cluster")
    func reconstructsOpenGraphemeCluster() throws {
        // Intent: retain the target and segmentation state for a following joining scalar.
        // Why it exists: cursor restoration clears the printer's open-cluster context.
        // Scenario: the fence lands after a base scalar and before its combining mark.
        var source = try #require(Terminal(columns: 4, rows: 1))
        source.feed(Array("A".utf8))

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(columns: synchronization.columns, rows: synchronization.rows))
        resumed.feed(synchronization.bytes)

        let continuation = Array("\u{0301}".utf8)
        source.feed(continuation)
        resumed.feed(continuation)
        expectObservableState(resumed, equals: source, phase: "open cluster")
    }

    @Test("state bytes preserve live and saved character-set state")
    func reconstructsCharsetState() throws {
        // Intent: carry the designations, the GL invocation, and the saved slot's copy of both.
        // Why it exists: no charset field is compared directly, so a lost designation only
        // shows up as later text that stops being translated.
        // Scenario: a reader joins while G1 holds DEC Special under SO, with a different
        // designation saved by DECSC.
        var source = try #require(Terminal(columns: 8, rows: 2))
        source.feed(Array("\u{1B})0\u{0E}\u{1B}7".utf8))
        source.feed(Array("\u{0F}\u{1B}(A".utf8))

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        resumed.feed(synchronization.bytes)
        expectObservableState(resumed, equals: source, phase: "charset")

        let live = Array("#".utf8)
        source.feed(live)
        resumed.feed(live)
        #expect(source.screenText.hasPrefix("\u{00A3}"))
        expectObservableState(resumed, equals: source, phase: "charset live")

        let restored = Array("\u{1B}8lqk".utf8)
        source.feed(restored)
        resumed.feed(restored)
        #expect(source.screenText.hasPrefix("\u{250C}\u{2500}\u{2510}"))
        expectObservableState(resumed, equals: source, phase: "charset restored")
    }

    @Test("state bytes preserve character-set state beneath an active alternate screen")
    func reconstructsCharsetStateUnderAlternateScreen() throws {
        // Intent: carry the terminal-scoped live charset and each screen's own saved slot
        // across a synchronized alternate screen.
        // Why it exists: leaving a reconstructed full-screen program must restore the shell's
        // designations, which is the regression a per-screen implementation would show.
        // Scenario: a full-screen program runs with DEC Special invoked over a shell that had
        // designated the British set.
        var source = try #require(Terminal(columns: 8, rows: 2))
        source.feed(Array("\u{1B}(A\u{1B}7\u{1B}[?1049h".utf8))
        source.feed(Array("\u{1B})0\u{0E}".utf8))

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        resumed.feed(synchronization.bytes)
        expectObservableState(resumed, equals: source, phase: "alternate charset")

        let inAlternate = Array("lqk".utf8)
        source.feed(inAlternate)
        resumed.feed(inAlternate)
        #expect(source.screenText.hasPrefix("\u{250C}\u{2500}\u{2510}"))
        expectObservableState(resumed, equals: source, phase: "alternate charset live")

        let leave = Array("\u{1B}[?1049l#".utf8)
        source.feed(leave)
        resumed.feed(leave)
        #expect(source.screenText.hasPrefix("\u{00A3}"))
        expectObservableState(resumed, equals: source, phase: "alternate charset restored")
    }

    @Test("state bytes preserve a live pending single shift")
    func reconstructsLivePendingSingleShift() throws {
        // Intent: carry an armed SS2 across the fence, spent by exactly one character.
        // Why it exists: a single shift has no cancel sequence, so it cannot ride the replay
        // as ordinary bytes.
        // Scenario: the reader joins between SS2 and the character it shifts.
        var source = try #require(Terminal(columns: 8, rows: 2))
        source.feed(Array("\u{1B}*0\u{1B}N".utf8))

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        resumed.feed(synchronization.bytes)
        expectObservableState(resumed, equals: source, phase: "pending single shift")

        let continuation = Array("qq".utf8)
        source.feed(continuation)
        resumed.feed(continuation)
        #expect(source.screenText.hasPrefix("\u{2500}q"))
        expectObservableState(resumed, equals: source, phase: "pending single shift spent")
    }

    @Test("state bytes preserve a single shift saved by DECSC")
    func reconstructsSavedPendingSingleShift() throws {
        // Intent: carry the pending single shift stored in the saved-cursor slot, which the
        // VT420 list includes and only DECRC can reveal.
        // Why it exists: the saved slot cannot be written without routing through live state,
        // so a replay that only restores live state silently drops it.
        // Scenario: DECSC runs with SS2 armed, the shift is then spent, and the reader joins
        // before DECRC re-arms it.
        var source = try #require(Terminal(columns: 8, rows: 2))
        source.feed(Array("\u{1B}*0\u{1B}N\u{1B}7q".utf8))

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        resumed.feed(synchronization.bytes)
        expectObservableState(resumed, equals: source, phase: "saved single shift")

        let continuation = Array("\u{1B}8qq".utf8)
        source.feed(continuation)
        resumed.feed(continuation)
        #expect(source.screenText.hasPrefix("\u{2500}q"))
        expectObservableState(resumed, equals: source, phase: "saved single shift restored")
    }

    @Test("state bytes preserve unfinished input recognition", arguments: [
        (prefix: [0xE2], continuation: [0x82, 0xAC]),
        // A scalar run followed by an unfinished sequence: the run's scalars live in a scratch
        // that dies with the feed, so the fence has to carry the pending prefix and nothing else.
        (prefix: Array("\u{65E5}\u{672C}".utf8) + [0xE2], continuation: [0x82, 0xAC]),
        (prefix: Array("\u{1B}[31".utf8), continuation: Array("mX".utf8)),
        (prefix: Array("\u{1B}[?6$".utf8), continuation: Array("p".utf8)),
        (prefix: Array("\u{1B}P1;2|payload".utf8), continuation: Array("\u{1B}\\X".utf8)),
        // A routed DCS retains its header, so the fence has to replay the parameters that
        // decide the request invalid -- not just the intermediate and the final.
        (prefix: Array("\u{1B}P$qm".utf8), continuation: Array("\u{1B}\\X".utf8)),
        (prefix: Array("\u{1B}P1$qm".utf8), continuation: Array("\u{1B}\\X".utf8)),
        (prefix: Array("\u{1B}P1;2$qm".utf8), continuation: Array("\u{1B}\\X".utf8)),
        (prefix: Array("\u{1B}P12+q544e".utf8), continuation: Array("\u{1B}\\X".utf8)),
        (prefix: Array("\u{1B}]8;id=p;https://partial.test".utf8), continuation: Array("\u{7}X\u{1B}]8;;\u{7}".utf8)),
    ] as [(prefix: [UInt8], continuation: [UInt8])])
    func reconstructsUnfinishedInput(prefix: [UInt8], continuation: [UInt8]) throws {
        // Intent: keep chunk boundaries from changing state after a synchronization fence.
        // Why it exists: a fence can land between any two recorded PTY byte chunks.
        // Scenario: the source stops inside UTF-8, CSI, DCS, or OSC input and later completes it.
        var source = try #require(Terminal(columns: 8, rows: 2))
        source.feed(Array("base".utf8))
        source.feed(prefix)

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(columns: synchronization.columns, rows: synchronization.rows))
        resumed.feed(synchronization.bytes)

        source.feed(continuation)
        resumed.feed(continuation)
        expectObservableState(resumed, equals: source, phase: "unfinished")
    }

    @Test("state bytes carry an open tail's pending wide margin at full width")
    func reconstructsPendingWideMarginOpenTail() throws {
        // Intent: the last retained row of a source whose open tail is waiting on a wide
        //   margin comes back `columns` wide on the replica, spacer included.
        // Why it exists: history stores that row one column short and the seam is re-derived
        //   from the live grid's first cell; the encoder has to reproduce the seam whichever
        //   route it takes to the row.
        // Scenario: a wide glyph at the last column of a one-row grid wraps, retiring a
        //   three-cell row `abc` with a pending margin under a live wide head.
        var source = try #require(Terminal(columns: 4, rows: 1))
        source.feed(Array("abc\u{754C}".utf8))
        #expect(source.scrollbackRow(at: 0)?.cells[3].kind == .spacerHead)

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(columns: synchronization.columns, rows: synchronization.rows))
        resumed.feed(synchronization.bytes)

        #expect(resumed.scrollbackRow(at: 0)?.cells.count == 4)
        expectObservableState(resumed, equals: source, phase: "pending margin")
    }

    @Test("state bytes carry a pending wide margin beneath an active alternate screen")
    func reconstructsPendingWideMarginUnderAlternateScreen() throws {
        // Intent: the same open tail synchronized while the alternate screen is active
        //   matches the source both then and after the source leaves the alternate screen.
        // Why it exists: the active stream severs the seam while the alternate screen is
        //   up, but the encoder replays the primary stream, whose seam is never severed.
        // Scenario: the wrapped wide glyph of the test above, then the alternate screen is
        //   entered before synchronization and left afterwards on both terminals.
        var source = try #require(Terminal(columns: 4, rows: 1))
        source.feed(Array("abc\u{754C}\u{1B}[?1047h".utf8))
        #expect(source.scrollbackRow(at: 0)?.isSoftWrapped == false)

        let synchronization = source.stateSynchronization
        var resumed = try #require(Terminal(columns: synchronization.columns, rows: synchronization.rows))
        resumed.feed(synchronization.bytes)
        expectObservableState(resumed, equals: source, phase: "alternate")

        source.feed(Array("\u{1B}[?1047l".utf8))
        resumed.feed(Array("\u{1B}[?1047l".utf8))
        #expect(resumed.scrollbackRow(at: 0)?.cells[3].kind == .spacerHead)
        expectObservableState(resumed, equals: source, phase: "primary")
    }

    @Test("a resized retained line crosses former record seams during synchronization")
    func resizedLongRetainedLineSynchronizes() throws {
        // Intent: a retained logical line stays continuous at a width that does not divide its
        //   admitting width, and the projected rows can be serialized and replayed.
        // Why it exists: DanTerm 0.1.25 split retained lines at storage seams. After a resize,
        //   one split piece ended short of the margin while still claiming a soft wrap, and the
        //   synchronization encoder trapped on that impossible row.
        // Scenario: one 4,000-cell line scrolls at 20 columns, then a remote client claims the
        //   pane after it has resized to 53 columns.
        var source = try #require(Terminal(
            columns: 20,
            rows: 4,
            scrollbackBudgetBytes: 1 << 16
        ))
        source.feed(Array(repeating: UInt8(ascii: "x"), count: 4_000))
        source.resize(columns: 53, rows: 4)

        let synchronization = source.stateSynchronization
        var replica = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows,
            scrollbackBudgetBytes: 1 << 16
        ))
        replica.feed(synchronization.bytes)

        #expect(replica.screenText == source.screenText)
        #expect(replica.fullHistoryText == source.fullHistoryText)
    }

    private func expectObservableState(
        _ actual: Terminal,
        equals expected: Terminal,
        phase: String
    ) {
        #expect(actual.geometry == expected.geometry)
        #expect(actual.presentation == expected.presentation)
        #expect(actual.inputModes == expected.inputModes)
        #expect(actual.isAlternateScreenActive == expected.isAlternateScreenActive)
        #expect(actual.currentStyle == expected.currentStyle)
        #expect(actual.pendingReplyBytes == expected.pendingReplyBytes)
        #expect(actual.rowStructure == expected.rowStructure)
        #expect(actual.semanticPromptRowsForTesting == expected.semanticPromptRowsForTesting)
        #expect(actual.scrollbackRowCount == expected.scrollbackRowCount)
        for index in 0..<expected.scrollbackRowCount {
            #expect(actual.scrollbackRow(at: index) == expected.scrollbackRow(at: index))
        }
        for row in expected.geometry.rows.indices {
            for column in 0..<expected.geometry.columns {
                #expect(
                    actual.cell(row: row, column: column) == expected.cell(row: row, column: column),
                    "\(phase) cell \(row),\(column)"
                )
            }
        }
    }

    private func replicate(_ source: Terminal) throws -> Terminal {
        let synchronization = source.stateSynchronization
        var replica = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        replica.feed(synchronization.bytes)
        return replica
    }

    /// Compares what `expectObservableState` cannot see: DECLRMM, DECOM, and both margin pairs,
    /// read through the terminals' own reports on copies.
    private func expectSameMarginState(
        _ actual: Terminal,
        _ expected: Terminal,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        func reports(_ terminal: Terminal) -> [UInt8] {
            var probe = terminal
            _ = probe.drainReplyBytes()
            probe.feed(Array("\u{1B}[?69$p\u{1B}[?6$p\u{1B}P$qs\u{1B}\\\u{1B}P$qr\u{1B}\\".utf8))
            return probe.drainReplyBytes()
        }
        #expect(reports(actual) == reports(expected), sourceLocation: sourceLocation)
    }

    private func expectRoundTrip(of source: Terminal, phase: String) throws {
        let synchronization = source.stateSynchronization
        var replica = try #require(Terminal(
            columns: synchronization.columns,
            rows: synchronization.rows
        ))
        replica.feed(synchronization.bytes)
        expectObservableState(replica, equals: source, phase: phase)
    }

    private struct SynchronizationRandom {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }
}
