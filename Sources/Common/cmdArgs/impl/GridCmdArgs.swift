public struct GridCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .grid,
        help: grid_help_generated,
        flags: [
            "--workspace": workspaceSubArgParser(),
            "--by-rows": trueBoolFlag(\.byRows),
        ],
        posArgs: [newMandatoryPosArgParser(\.cells, parseGridSpecArg, placeholder: "<spec>")],
    )

    /// Number of cells in each column (or in each row, with `--by-rows`), left to right (top to bottom)
    public var cells: Lateinit<[Int]> = .uninitialized
    public var byRows: Bool = false
}

private func parseGridSpecArg(i: PosArgParserInput) -> ParsedCliArgs<[Int]> {
    .init(parseGridSpec(i.arg), advanceBy: 1)
}

private let maxGridCells = 64

/// Accepts two forms:
/// - `<columns>x<rows>`, e.g. `2x2`, `3x1`: every column gets the same number of rows
/// - comma separated rows per column, e.g. `3,2`, `1,2,1`, `4`
public func parseGridSpec(_ raw: String) -> ResOrStr<[Int]> {
    let spec = raw.lowercased()
    let error = "Can't parse grid spec '\(raw)'. Expected '<columns>x<rows>' (e.g. 2x2) or rows per column separated by commas (e.g. 3,2)"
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
