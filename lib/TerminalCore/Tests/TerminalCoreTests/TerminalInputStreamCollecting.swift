// Test-only eager collection of the parser's token stream.
//
// Production streams tokens straight into the grid reducer -- `Terminal.feed` pulls one action,
// applies it, and pulls the next -- so no `[TerminalStreamAction]` is built anywhere outside this
// file (`research/33/T7`). The parser's contract is still a token *sequence*, and asserting on one
// array is how these tests state it, so the array lives here rather than in the engine.
import Testing

@testable import TerminalCore

/// One captured scratch entry: the scalar a stretch stored and the kind of the segment that holds
/// it.
struct TerminalStretchEntry: Equatable {
    let scalar: Unicode.Scalar
    let kind: TerminalStretchSegmentKind
}

/// One text stretch copied out of the scratch while it was current.
///
/// The scratch is two spans that the next stretch overwrites, so a suite that wants to assert on a
/// stretch copies it out here.
struct CapturedTextStretch {
    let segments: [TerminalStretchSegment]
    /// The stretch's scalars, each beside the kind of the segment that holds it.
    let entries: [TerminalStretchEntry]
}

/// Lends a scratch the size production uses, for a suite that drives `nextAction` itself.
func withStretchScratch<R>(
    _ body: (TerminalStretchScratch) -> R
) -> R {
    TerminalStretchScratch.withScratch(body)
}

extension TerminalInputStream {
    /// Drains a whole chunk into an array, leaving unfinished UTF-8 and VT state in `self`.
    mutating func feed(_ bytes: [UInt8]) -> [TerminalStreamAction] {
        feedCapturingStretches(bytes).actions
    }

    /// Drains a chunk and copies out what each text stretch left in the scratch.
    ///
    /// The scratch lives for one feed and every stretch in it overwrites the last one's entries,
    /// so a caller that wants a stretch's scalars must take them while that stretch is the current
    /// action -- which is what the grid reducer does, and what this reproduces for the suites. A
    /// test that only wants the token stream uses `feed` instead.
    ///
    /// Every parser suite feeds through here, so this is where each stretch's segments are held
    /// to `plan/261217-2104/I2`: they tile the stretch in order, none is empty, and no two
    /// adjacent segments share a kind. The printer trusts all three without checking them.
    mutating func feedCapturingStretches(
        _ bytes: [UInt8]
    ) -> (actions: [TerminalStreamAction], stretches: [CapturedTextStretch]) {
        var actions: [TerminalStreamAction] = []
        var stretches: [CapturedTextStretch] = []
        bytes.withUnsafeBufferPointer { buffer in
            withStretchScratch { scratch in
                var index = 0
                while let action = nextAction(in: buffer, from: &index, into: scratch) {
                    if case let .printTextStretch(range, scalarCount) = action {
                        stretches.append(
                            Self.captureStretch(scratch, scalarCount: scalarCount, range: range)
                        )
                    }
                    actions.append(action)
                }
            }
        }
        return (actions, stretches)
    }

    private static func captureStretch(
        _ scratch: TerminalStretchScratch,
        scalarCount: Int,
        range: Range<Int>
    ) -> CapturedTextStretch {
        var segments: [TerminalStretchSegment] = []
        var entries: [TerminalStretchEntry] = []
        var start = 0
        while start < scalarCount, segments.count < scratch.segments.count {
            let segment = scratch.segments[segments.count]
            let end = Int(segment.end)
            #expect(end > start, "stretch \(range) has an empty or backward segment \(segment)")
            #expect(
                segments.last?.kind != segment.kind,
                "stretch \(range) splits one kind across adjacent segments at \(start)"
            )
            segments.append(segment)
            guard end > start else { break }
            for offset in start..<min(end, scalarCount) {
                entries.append(TerminalStretchEntry(scalar: scratch.scalars[offset], kind: segment.kind))
            }
            start = end
        }
        #expect(
            start == scalarCount,
            "stretch \(range) segments end at \(start), not at its \(scalarCount) scalars"
        )
        return CapturedTextStretch(segments: segments, entries: entries)
    }
}
