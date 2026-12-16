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
        arrangeGrid(workspace.rootTilingContainer, windows, cells: shape.cells(windowCount: windows.inhabitedIds.count), byRows: args.byRows)
        workspace.stickyGrid = args.once
            ? nil
            : StickyGrid(shape: shape, byRows: args.byRows, windowIds: windows.map(\.windowId), inhabitedIds: windows.inhabitedIds)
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
    /// Tiling windows of the workspace (visible or not), in tree order, as of the last check
    var windowIds: [OpaqueWindowId]
    /// The visible ones among them. Only these get cells, so the grid is rebuilt when this set changes
    var inhabitedIds: Set<OpaqueWindowId>
}

extension Workspace {
    /// Re-applies the sticky grid if visible tiling windows appeared or disappeared since the last check: windows
    /// opened, closed, moved in or out, and also tab switches and macOS Spaces (a background tab is invisible).
    /// Windows that stayed keep their current order (so manual swaps survive); new windows fill the next cells.
    /// Returns true if the tree was rebuilt.
    @MainActor
    @discardableResult
    func reapplyStickyGridIfWindowsChanged() -> Bool {
        guard var grid = stickyGrid else { return false }
        // Don't rebuild under a window that is being dragged or resized. Releasing the mouse schedules a full
        // refresh session, which brings us back here
        if currentlyManipulatedWithMouseWindowId != nil { return false }
        let windows = rootTilingContainer.allLeafWindowsRecursive
        let inhabitedIds = windows.inhabitedIds
        let previousIds = grid.windowIds.toSet()
        if inhabitedIds == grid.inhabitedIds {
            // Nothing visible changed. Remember manual reorders, and invisible windows coming and going
            grid.windowIds = windows.map(\.windowId)
            stickyGrid = grid
            return false
        }
        let ordered = windows.filter { previousIds.contains($0.windowId) } +
            windows.filter { !previousIds.contains($0.windowId) }
        arrangeGrid(rootTilingContainer, ordered, cells: grid.shape.cells(windowCount: inhabitedIds.count), byRows: grid.byRows)
        grid.windowIds = ordered.map(\.windowId)
        grid.inhabitedIds = inhabitedIds
        stickyGrid = grid
        return true
    }
}

extension [Window] {
    var inhabitedIds: Set<OpaqueWindowId> { filter { $0.lifeStatus.isInhabited }.map(\.windowId).toSet() }
}

@MainActor
private func arrangeGrid(_ root: TilingContainer, _ windows: [Window], cells: [Int], byRows: Bool) {
    if !windows.contains(where: { $0.lifeStatus.isInhabited }) { return } // Nothing visible to arrange
    // `bind` marks every rebound node as the most recent one, all the way up the tree. AeroSpace relies on that
    // order (which window gets focus on workspace switch or close, fullscreen, which workspace a monitor shows),
    // so remember it and put it back after the rebuild
    let windowsLeastRecentFirst = Array(root.windowsInMruOrderRecursive.reversed())
    let ancestorsMru = root.parentsWithSelf.dropFirst().map { ($0, Array($0._mruChildren)) }

    let outerOrientation: Orientation = byRows ? .v : .h
    let oldChildren = root.children
    root.layout = .tiles
    root.changeOrientation(outerOrientation)

    // Only visible windows take cells. An invisible window (background tab, other macOS Space, closed during
    // screen lock) stays in the group of the window before it, so when it becomes visible it takes that slot
    let capacities = distributeGridCells(windowCount: windows.count(where: { $0.lifeStatus.isInhabited }), cells: cells)
    var groups: [[Window]] = [[]]
    var groupIndex = 0
    var taken = 0
    for window in windows {
        if window.lifeStatus.isInhabited {
            if taken == capacities[groupIndex] {
                groupIndex += 1
                taken = 0
                groups.append([])
            }
            taken += 1
        }
        groups[groupIndex].append(window)
    }
    for group in groups {
        if group.count == 1 {
            group[0].bind(to: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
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

    // Restore MRU: inside the root, raise windows (and their new containers) from least to most recent...
    for window in windowsLeastRecentFirst {
        var node: TreeNode = window
        while let parent = node.parent, node !== root {
            parent._mruChildren.pushOrRaise(node)
            node = parent
        }
    }
    // ...and above the root, put back exactly what was there
    for (ancestor, mruChildren) in ancestorsMru {
        for child in mruChildren.reversed() {
            ancestor._mruChildren.pushOrRaise(child)
        }
    }
}

extension TreeNode {
    /// Leaf windows, most recently used first
    var windowsInMruOrderRecursive: [Window] {
        if let window = self as? Window { return [window] }
        let mruFirst = Array(_mruChildren)
        let rest = children.filter { child in !mruFirst.contains { $0 === child } }
        return (mruFirst + rest).flatMap(\.windowsInMruOrderRecursive)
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
