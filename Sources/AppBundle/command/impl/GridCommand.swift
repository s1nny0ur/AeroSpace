import AppKit
import Common

/// Rebuilds the tiling tree of a workspace into a grid: the root container holds one container per column
/// (per row with `--by-rows`), and each of those holds the requested number of windows. All sizes are equal.
struct GridCommand: Command {
    let args: GridCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache: Bool = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        let root = target.workspace.rootTilingContainer
        let windows = root.allLeafWindowsRecursive
        if windows.isEmpty { return .succ }

        let outerOrientation: Orientation = args.byRows ? .v : .h
        let oldChildren = root.children
        root.layout = .tiles
        root.changeOrientation(outerOrientation)

        var remaining = windows[...]
        for count in distributeGridCells(windowCount: windows.count, cells: args.cells.val) {
            let group = remaining.prefix(count)
            remaining = remaining.dropFirst(count)
            if group.count == 1 {
                group.first!.bind(to: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
            } else {
                let line = TilingContainer(parent: root, adaptiveWeight: 1, outerOrientation.opposite, .tiles, index: INDEX_BIND_LAST)
                for window in group {
                    window.bind(to: line, adaptiveWeight: 1, index: INDEX_BIND_LAST)
                }
            }
        }
        // Every window was rebound above, so the old containers are empty
        for child in oldChildren where child is TilingContainer {
            child.unbindFromParent()
        }
        return .succ
    }
}

/// How many windows go into each column. Columns are filled in order; when there are fewer windows than cells the
/// trailing columns are dropped (or come out shorter), and extra windows are appended to the last column.
func distributeGridCells(windowCount: Int, cells: [Int]) -> [Int] {
    var result: [Int] = []
    var left = windowCount
    for capacity in cells where left > 0 {
        let taken = min(capacity, left)
        result.append(taken)
        left -= taken
    }
    if left > 0, !result.isEmpty {
        result[result.count - 1] += left
    }
    return result
}
