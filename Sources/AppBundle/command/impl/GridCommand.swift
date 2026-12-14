import AppKit
import Common

/// Rebuilds the tiling tree of a workspace into a grid: the root container holds one container per column
/// (per row with `--by-rows`), and each of those holds the requested number of windows. All sizes are equal.
/// Unless `--once` is given, the grid is remembered and re-applied whenever windows join or leave the workspace.
struct GridCommand: Command {
    let args: GridCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache: Bool = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        let workspace = target.workspace
        let shape: StickyGrid.Shape
        switch args.spec.val {
            case .off:
                workspace.stickyGrid = nil
                return .succ
            case .cells(let cells): shape = .fixed(cells)
            case .auto: shape = .auto
        }
        let windows = workspace.rootTilingContainer.allLeafWindowsRecursive
        arrangeGrid(workspace.rootTilingContainer, windows, cells: shape.cells(windowCount: windows.count), byRows: args.byRows)
        workspace.stickyGrid = args.once
            ? nil
            : StickyGrid(shape: shape, byRows: args.byRows, windowIds: windows.map(\.windowId))
        return .succ
    }
}

struct StickyGrid: Equatable {
    enum Shape: Equatable {
        case fixed([Int])
        case auto

        func cells(windowCount: Int) -> [Int] {
            switch self {
                case .fixed(let cells): cells
                case .auto: autoGridCells(windowCount: windowCount)
            }
        }
    }

    let shape: Shape
    let byRows: Bool
    /// Tiling windows of the workspace, in tree order, as of the last check
    var windowIds: [OpaqueWindowId]
}

extension Workspace {
    /// Re-applies the sticky grid if windows joined or left the workspace since the last check.
    /// Windows that stayed keep their current order (so manual swaps survive); new windows fill the next cells.
    /// Returns true if the tree was rebuilt.
    @MainActor
    @discardableResult
    func reapplyStickyGridIfWindowsChanged() -> Bool {
        guard var grid = stickyGrid else { return false }
        let windows = rootTilingContainer.allLeafWindowsRecursive
        let currentIds = windows.map(\.windowId)
        let previousIds = grid.windowIds.toSet()
        if currentIds.toSet() == previousIds {
            grid.windowIds = currentIds // Remember manual reorders
            stickyGrid = grid
            return false
        }
        let ordered = windows.filter { previousIds.contains($0.windowId) } +
            windows.filter { !previousIds.contains($0.windowId) }
        arrangeGrid(rootTilingContainer, ordered, cells: grid.shape.cells(windowCount: ordered.count), byRows: grid.byRows)
        grid.windowIds = ordered.map(\.windowId)
        stickyGrid = grid
        return true
    }
}

@MainActor
private func arrangeGrid(_ root: TilingContainer, _ windows: [Window], cells: [Int], byRows: Bool) {
    if windows.isEmpty { return }
    let outerOrientation: Orientation = byRows ? .v : .h
    let oldChildren = root.children
    root.layout = .tiles
    root.changeOrientation(outerOrientation)

    var remaining = windows[...]
    for count in distributeGridCells(windowCount: windows.count, cells: cells) {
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
