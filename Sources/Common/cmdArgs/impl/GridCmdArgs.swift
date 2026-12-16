public struct GridCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .grid,
        help: grid_help_generated,
        flags: [
            "--workspace": workspaceSubArgParser(),
            "--by-rows": trueBoolFlag(\.byRows),
            "--once": trueBoolFlag(\.once),
        ],
        posArgs: [newMandatoryPosArgParser(\.spec, parseGridSpecArg, placeholder: "(<spec>|auto|off)")],
    )

    public var spec: Lateinit<GridSpecArg> = .uninitialized
    public var byRows: Bool = false
    public var once: Bool = false
}

public enum GridSpecArg: Equatable, Sendable {
    /// Number of cells in each column (or in each row, with `--by-rows`), left to right (top to bottom)
    case cells([Int])
    /// Pick the shape from the number of windows, see `autoGridCells`
    case auto
    /// Forget the sticky grid of the workspace
    case off
}

private func parseGridSpecArg(i: PosArgParserInput) -> ParsedCliArgs<GridSpecArg> {
    if i.arg == "off" { return .succ(.off, advanceBy: 1) }
    if i.arg == "auto" { return .succ(.auto, advanceBy: 1) }
    return .init(parseGridSpec(i.arg).map(GridSpecArg.cells), advanceBy: 1)
}

private let maxGridCells = 64

/// Accepts two forms:
/// - `<columns>x<rows>`, e.g. `2x2`, `3x1`: every column gets the same number of rows
/// - comma separated rows per column, e.g. `3,2`, `1,2,1`, `4`
public func parseGridSpec(_ raw: String) -> ResOrStr<[Int]> {
    let spec = raw.lowercased()
    let error = "Can't parse grid spec '\(raw)'. Expected '<columns>x<rows>' (e.g. 2x2), rows per column separated by commas (e.g. 3,2), 'auto' or 'off'"
    let cells: [Int]
    if spec.contains("x") {
        let parts = spec.split(separator: "x", omittingEmptySubsequences: false)
        guard parts.count == 2, let columns = Int(parts[0]), let rows = Int(parts[1]), columns > 0, rows > 0 else {
            return .failure(error)
        }
        guard columns <= maxGridCells, rows <= maxGridCells else { return .failure(error) }
        cells = Array(repeating: rows, count: columns)
    } else {
        let parsed = spec.split(separator: ",", omittingEmptySubsequences: false).map { Int($0) }
        guard !parsed.isEmpty, parsed.allSatisfy({ ($0 ?? 0) > 0 }) else { return .failure(error) }
        cells = parsed.map { $0! }
    }
    guard cells.count <= maxGridCells, cells.reduce(0, +) <= maxGridCells else {
        return .failure("Grid spec '\(raw)' has too many cells. The maximum is \(maxGridCells)")
    }
    return .success(cells)
}

/// The shape `grid auto` uses for `windowCount` windows: about as many columns as rows (columns = ceil(sqrt(n))),
/// windows spread evenly over the columns, and the left columns take the extra window when it doesn't divide evenly.
/// 1 → [1], 2 → [1, 1], 3 → [2, 1], 4 → [2, 2], 5 → [2, 2, 1], 6 → [2, 2, 2], 7 → [3, 2, 2], 9 → [3, 3, 3]
public func autoGridCells(windowCount: Int) -> [Int] {
    if windowCount <= 0 { return [] }
    var columns = 1
    while columns * columns < windowCount { columns += 1 }
    let base = windowCount / columns
    let extra = windowCount % columns
    return (0 ..< columns).map { base + ($0 < extra ? 1 : 0) }
}
