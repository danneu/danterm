// The scrolling rectangle: the one area that scrolling and line editing act inside.
//
// Only the value and its full-screen default live here. Which controls set the margins, and
// which operations read them, belong to the reducer in `Terminal.swift`. The type earns its own
// file because every margin-limited operation reads it, so its shape is the contract they share.

/// The top/bottom margins (DECSTBM) and the left/right margins as one value.
///
/// A terminal with no margins holds the full-screen value, not a missing one. So no operation
/// has a separate, unclipped path to take when margins are absent, and none can forget to clip.
struct TerminalScrollingRectangle: Equatable, Sendable {
    /// The rows from the top margin through the bottom margin, zero-based and half-open.
    var rows: Range<Int>
    /// The columns from the left margin through the right margin, zero-based and half-open.
    var columns: Range<Int>

    /// The rectangle that covers the whole screen, which is every margin at its default.
    static func fullScreen(rowCount: Int, columnCount: Int) -> Self {
        Self(rows: 0..<rowCount, columns: 0..<columnCount)
    }

    /// Whether the rectangle spans every column, the condition for a scroll to add history.
    func isFullWidth(columnCount: Int) -> Bool {
        columns == 0..<columnCount
    }

    /// Whether `row` and `column` both lie inside the rectangle.
    func contains(row: Int, column: Int) -> Bool {
        rows.contains(row) && columns.contains(column)
    }
}
