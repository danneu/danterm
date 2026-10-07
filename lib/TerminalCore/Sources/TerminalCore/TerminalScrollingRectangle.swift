// The scrolling rectangle: the one area that scrolling and line editing act inside.
//
// Only the value, its full-screen default, and its validity rule live here. Which controls set
// the margins, and which operations read them, belong to the reducer in `Terminal.swift`. The type
// earns its own file because every margin-limited operation reads it, so its shape is the
// contract they share.

/// The top/bottom margins (DECSTBM) and the left/right margins (DECSLRM) as one value.
///
/// A terminal with no margins holds the full-screen value, not a missing one. So no operation
/// has a separate, unclipped path to take when margins are absent, and none can forget to clip.
///
/// The edges are read-only outside this type, and every way to build or change one checks it
/// against the screen size. So a stored rectangle is never empty and never reaches past the
/// screen edge, whatever a caller passes.
struct TerminalScrollingRectangle: Equatable, Sendable {
    /// The rows from the top margin through the bottom margin, zero-based and half-open.
    private(set) var rows: Range<Int>
    /// The columns from the left margin through the right margin, zero-based and half-open.
    private(set) var columns: Range<Int>

    private init(rows: Range<Int>, columns: Range<Int>) {
        self.rows = rows
        self.columns = columns
    }

    /// The rectangle that covers the whole screen, which is every margin at its default.
    static func fullScreen(rowCount: Int, columnCount: Int) -> Self {
        Self(rows: 0..<rowCount, columns: 0..<columnCount)
    }

    /// Replaces the top and bottom margins, or returns false and changes nothing when `rows` is
    /// empty or leaves a screen of `rowCount` rows.
    mutating func setRows(_ rows: Range<Int>, rowCount: Int) -> Bool {
        guard Self.isValid(rows, within: rowCount) else { return false }
        self.rows = rows
        return true
    }

    /// Replaces the left and right margins, or returns false and changes nothing when `columns`
    /// is empty or leaves a screen of `columnCount` columns.
    mutating func setColumns(_ columns: Range<Int>, columnCount: Int) -> Bool {
        guard Self.isValid(columns, within: columnCount) else { return false }
        self.columns = columns
        return true
    }

    /// Puts the left and right margins back at the screen edges.
    mutating func resetColumns(columnCount: Int) {
        columns = 0..<columnCount
    }

    /// Whether the rectangle spans every column. Only such a scroll may add history, keep the
    /// fast whole-row move, or mark an autowrap as a soft wrap.
    func isFullWidth(columnCount: Int) -> Bool {
        columns == 0..<columnCount
    }

    /// Whether `row` and `column` both lie inside the rectangle.
    func contains(row: Int, column: Int) -> Bool {
        rows.contains(row) && columns.contains(column)
    }

    /// The exclusive right edge a print starting at `column` wraps at.
    ///
    /// A cursor at or left of the right margin wraps there; a cursor already past it, which
    /// cursor addressing without DECOM can reach, wraps at the screen edge. This is xterm's
    /// `dotext` rule.
    func printRightEdge(from column: Int, columnCount: Int) -> Int {
        column < columns.upperBound ? columns.upperBound : columnCount
    }

    private static func isValid(_ range: Range<Int>, within count: Int) -> Bool {
        range.isEmpty == false && range.lowerBound >= 0 && range.upperBound <= count
    }
}
