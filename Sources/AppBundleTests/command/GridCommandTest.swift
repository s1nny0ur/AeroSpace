@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct GridCommandTest {
    init() { setUpWorkspacesForTests() }

    @MainActor private func workspaceWithWindows(_ count: Int, floating: Int? = nil) -> Workspace {
        Workspace.get(byName: name).apply { workspace in
            workspace.rootTilingContainer.apply {
                // Start from a messy tree: one window in the root, the rest nested
                TestWindow.new(id: 1, parent: $0)
                if count > 1 {
                    TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                        for id in 2 ... count {
                            TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: $0)
                        }
                    }
                }
            }
            if let floating {
                TestWindow.new(id: OpaqueWindowId(UInt64(floating)), parent: workspace.floatingWindowsContainer)
            }
        }
    }

    @MainActor private func runGrid(_ args: String, _ workspace: Workspace) async {
        assertEquals(workspace.focusWorkspace(), true)
        await parseCommand("grid \(args)").cmdOrDie.run(.defaultEnv, .emptyStdin)
        workspace.normalizeContainers()
    }

    @Test func test2x2() async {
        let workspace = workspaceWithWindows(4)
        await runGrid("2x2", workspace)
        assertEquals(workspace.layoutDescription, .workspace([
            .h_tiles([.v_tiles([.window(1), .window(2)]), .v_tiles([.window(3), .window(4)])]),
        ]))
    }

    @Test func testUnevenColumns() async {
        let workspace = workspaceWithWindows(5)
        await runGrid("3,2", workspace)
        assertEquals(workspace.layoutDescription, .workspace([
            .h_tiles([.v_tiles([.window(1), .window(2), .window(3)]), .v_tiles([.window(4), .window(5)])]),
        ]))
    }

    @Test func testSingleCellColumnsBindWindowsDirectly() async {
        let workspace = workspaceWithWindows(3)
        await runGrid("1,2", workspace)
        assertEquals(workspace.layoutDescription, .workspace([
            .h_tiles([.window(1), .v_tiles([.window(2), .window(3)])]),
        ]))
    }

    @Test func testFewerWindowsThanCells() async {
        let workspace = workspaceWithWindows(3)
        await runGrid("2x2", workspace)
        assertEquals(workspace.layoutDescription, .workspace([
            .h_tiles([.v_tiles([.window(1), .window(2)]), .window(3)]),
        ]))
    }

    @Test func testExtraWindowsGoToLastColumn() async {
        let workspace = workspaceWithWindows(5)
        await runGrid("2x1", workspace)
        assertEquals(workspace.layoutDescription, .workspace([
            .h_tiles([.window(1), .v_tiles([.window(2), .window(3), .window(4), .window(5)])]),
        ]))
    }

    @Test func testByRows() async {
        let workspace = workspaceWithWindows(5)
        await runGrid("--by-rows 3,2", workspace)
        assertEquals(workspace.layoutDescription, .workspace([
            .v_tiles([.h_tiles([.window(1), .window(2), .window(3)]), .h_tiles([.window(4), .window(5)])]),
        ]))
    }

    @Test func testFloatingWindowsAreUntouched() async {
        let workspace = workspaceWithWindows(2, floating: 9)
        await runGrid("2x1", workspace)
        assertEquals(workspace.layoutDescription, .workspace([
            .h_tiles([.window(1), .window(2)]),
            .floatingWindowsContainer([.window(9)]),
        ]))
    }

    @Test func testSizesAreEqual() async {
        let workspace = workspaceWithWindows(5)
        await runGrid("3,2", workspace)
        let root = workspace.rootTilingContainer
        assertEquals(root.children.map { $0.getWeight(.h) }, [1, 1])
        for column in root.children {
            assertEquals(Set(column.children.map { $0.getWeight(.v) }), [1])
        }
    }

    @Test func testParseSpec() {
        assertEquals(parseGridSpec("2x2").getIgnoringErrorsOrNil(), [2, 2])
        assertEquals(parseGridSpec("3X1").getIgnoringErrorsOrNil(), [1, 1, 1])
        assertEquals(parseGridSpec("3,2").getIgnoringErrorsOrNil(), [3, 2])
        assertEquals(parseGridSpec("4").getIgnoringErrorsOrNil(), [4])
        assertNil(parseGridSpec("0x2").getIgnoringErrorsOrNil())
        assertNil(parseGridSpec("2x").getIgnoringErrorsOrNil())
        assertNil(parseGridSpec("3,,2").getIgnoringErrorsOrNil())
        assertNil(parseGridSpec("3,-1").getIgnoringErrorsOrNil())
        assertNil(parseGridSpec("abc").getIgnoringErrorsOrNil())
        assertNil(parseGridSpec("65x1").getIgnoringErrorsOrNil())
        assertNotNil(parseCommand("grid").errorOrNil)
        assertNotNil(parseCommand("grid nope").errorOrNil)
        assertNil(parseCommand("grid --by-rows --workspace W 2x2").errorOrNil)
        assertNil(parseCommand("grid auto").errorOrNil)
        assertNil(parseCommand("grid --once off").errorOrNil)
    }

    @Test func testDistribute() {
        assertEquals(distributeGridCells(windowCount: 4, cells: [2, 2]), [2, 2])
        assertEquals(distributeGridCells(windowCount: 1, cells: [2, 2]), [1])
        assertEquals(distributeGridCells(windowCount: 7, cells: [3, 2]), [3, 4])
        assertEquals(distributeGridCells(windowCount: 0, cells: [3, 2]), [])
    }
}

@MainActor
@Suite(.serializedGlobally)
struct StickyGridTest {
    init() { setUpWorkspacesForTests() }

    @MainActor private func workspaceWith2x2() async -> Workspace {
        let workspace = Workspace.get(byName: name).apply {
            $0.rootTilingContainer.apply {
                TestWindow.new(id: 1, parent: $0)
                TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
            }
        }
        assertEquals(workspace.focusWorkspace(), true)
        await parseCommand("grid 2x2").cmdOrDie.run(.defaultEnv, .emptyStdin)
        workspace.normalizeContainers()
        return workspace
    }

    @Test func testNewWindowFillsNextCell() async {
        let workspace = await workspaceWith2x2()
        assertEquals(workspace.layoutDescription, .workspace([.h_tiles([.v_tiles([.window(1), .window(2)]), .window(3)])]))
        // A new window lands wherever AeroSpace puts it, e.g. at the start of the root
        TestWindow.new(id: 4, parent: workspace.rootTilingContainer).bind(to: workspace.rootTilingContainer, adaptiveWeight: 1, index: 0)
        assertEquals(workspace.reapplyStickyGridIfWindowsChanged(), true)
        workspace.normalizeContainers()
        assertEquals(workspace.layoutDescription, .workspace([
            .h_tiles([.v_tiles([.window(1), .window(2)]), .v_tiles([.window(3), .window(4)])]),
        ]))
    }

    @Test func testClosedWindowReflows() async {
        let workspace = await workspaceWith2x2()
        workspace.allLeafWindowsRecursive.first { $0.windowId == OpaqueWindowId(1) }!.unbindFromParent()
        assertEquals(workspace.reapplyStickyGridIfWindowsChanged(), true)
        workspace.normalizeContainers()
        assertEquals(workspace.layoutDescription, .workspace([.h_tiles([.v_tiles([.window(2), .window(3)])])]))
    }

    @Test func testNoChangeNoRebuildAndReorderIsRemembered() async {
        let workspace = await workspaceWith2x2()
        assertEquals(workspace.reapplyStickyGridIfWindowsChanged(), false)
        // Swap window 3 to the front by hand
        let window3 = workspace.allLeafWindowsRecursive.first { $0.windowId == OpaqueWindowId(3) }!
        window3.bind(to: workspace.rootTilingContainer, adaptiveWeight: 1, index: 0)
        assertEquals(workspace.reapplyStickyGridIfWindowsChanged(), false)
        TestWindow.new(id: 4, parent: workspace.rootTilingContainer)
        assertEquals(workspace.reapplyStickyGridIfWindowsChanged(), true)
        workspace.normalizeContainers()
        assertEquals(workspace.layoutDescription, .workspace([
            .h_tiles([.v_tiles([.window(3), .window(1)]), .v_tiles([.window(2), .window(4)])]),
        ]))
    }

    @Test func testOffOnceAndFlattenForgetTheGrid() async {
        let workspace = await workspaceWith2x2()
        assertNotNil(workspace.stickyGrid)
        await parseCommand("grid off").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertNil(workspace.stickyGrid)

        await parseCommand("grid 2x2").cmdOrDie.run(.defaultEnv, .emptyStdin)
        await parseCommand("grid --once 3x1").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertNil(workspace.stickyGrid)

        await parseCommand("grid 2x2").cmdOrDie.run(.defaultEnv, .emptyStdin)
        await parseCommand("flatten-workspace-tree").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertNil(workspace.stickyGrid)
        TestWindow.new(id: 4, parent: workspace.rootTilingContainer)
        assertEquals(workspace.reapplyStickyGridIfWindowsChanged(), false)
    }
}

@MainActor
@Suite(.serializedGlobally)
struct AutoGridTest {
    init() { setUpWorkspacesForTests() }

    @Test func testAutoCells() {
        assertEquals(autoGridCells(windowCount: 0), [])
        assertEquals(autoGridCells(windowCount: 1), [1])
        assertEquals(autoGridCells(windowCount: 2), [1, 1])
        assertEquals(autoGridCells(windowCount: 3), [2, 1])
        assertEquals(autoGridCells(windowCount: 4), [2, 2])
        assertEquals(autoGridCells(windowCount: 5), [2, 2, 1])
        assertEquals(autoGridCells(windowCount: 6), [2, 2, 2])
        assertEquals(autoGridCells(windowCount: 7), [3, 2, 2])
        assertEquals(autoGridCells(windowCount: 9), [3, 3, 3])
        assertEquals(autoGridCells(windowCount: 10), [3, 3, 2, 2])
    }

    @Test func testAutoFollowsWindowCount() async {
        let workspace = Workspace.get(byName: name).apply {
            $0.rootTilingContainer.apply {
                TestWindow.new(id: 1, parent: $0)
                TestWindow.new(id: 2, parent: $0)
            }
        }
        assertEquals(workspace.focusWorkspace(), true)
        await parseCommand("grid auto").cmdOrDie.run(.defaultEnv, .emptyStdin)
        workspace.normalizeContainers()
        assertEquals(workspace.layoutDescription, .workspace([.h_tiles([.window(1), .window(2)])]))

        TestWindow.new(id: 3, parent: workspace.rootTilingContainer)
        workspace.reapplyStickyGridIfWindowsChanged()
        workspace.normalizeContainers()
        assertEquals(workspace.layoutDescription, .workspace([.h_tiles([.v_tiles([.window(1), .window(2)]), .window(3)])]))

        TestWindow.new(id: 4, parent: workspace.rootTilingContainer)
        workspace.reapplyStickyGridIfWindowsChanged()
        workspace.normalizeContainers()
        assertEquals(workspace.layoutDescription, .workspace([
            .h_tiles([.v_tiles([.window(1), .window(2)]), .v_tiles([.window(3), .window(4)])]),
        ]))
    }
}

@MainActor
@Suite(.serializedGlobally)
struct GridMruTest {
    init() { setUpWorkspacesForTests() }

    @Test func testGridKeepsMostRecentWindow() async {
        let workspace = Workspace.get(byName: name).apply {
            $0.rootTilingContainer.apply {
                TestWindow.new(id: 1, parent: $0)
                TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
                TestWindow.new(id: 4, parent: $0)
            }
        }
        assertEquals(workspace.focusWorkspace(), true)
        let window2 = workspace.allLeafWindowsRecursive.first { $0.windowId == OpaqueWindowId(2) }!
        window2.markAsMostRecentChild()
        assertEquals(workspace.mostRecentWindowRecursive?.windowId, OpaqueWindowId(2))

        await parseCommand("grid 2x2").cmdOrDie.run(.defaultEnv, .emptyStdin)
        workspace.normalizeContainers()
        // Without the MRU restore, window 4 (bound last) would win
        assertEquals(workspace.mostRecentWindowRecursive?.windowId, OpaqueWindowId(2))

        TestWindow.new(id: 5, parent: workspace.rootTilingContainer)
        window2.markAsMostRecentChild()
        workspace.reapplyStickyGridIfWindowsChanged()
        workspace.normalizeContainers()
        assertEquals(workspace.mostRecentWindowRecursive?.windowId, OpaqueWindowId(2))
    }

    @Test func testGridOnHiddenWorkspaceDoesNotRaiseIt() async {
        let hidden = Workspace.get(byName: "hidden-grid-ws").apply {
            $0.rootTilingContainer.apply {
                TestWindow.new(id: 1, parent: $0)
                TestWindow.new(id: 2, parent: $0)
            }
        }
        let visible = Workspace.get(byName: name)
        assertEquals(visible.focusWorkspace(), true)
        TestWindow.new(id: 3, parent: visible.rootTilingContainer).markAsMostRecentChild()
        let container = visible.parent!
        let mruBefore = Array(container._mruChildren)

        await parseCommand("grid --workspace hidden-grid-ws 2x1").cmdOrDie.run(.defaultEnv, .emptyStdin)
        // Empty workspaces may get garbage collected meanwhile; compare the ones that are still there
        let stillBound = mruBefore.filter { $0.parent === container }
        assertEquals(Array(container._mruChildren).map { ObjectIdentifier($0) }, stillBound.map { ObjectIdentifier($0) })
        assertEquals(container.mostRecentChild === visible, true)
        assertNotNil(hidden.stickyGrid)
    }

    @Test func testNoRebuildWhileDraggingWithMouse() async {
        let workspace = Workspace.get(byName: name).apply {
            $0.rootTilingContainer.apply {
                TestWindow.new(id: 1, parent: $0)
                TestWindow.new(id: 2, parent: $0)
            }
        }
        assertEquals(workspace.focusWorkspace(), true)
        await parseCommand("grid auto").cmdOrDie.run(.defaultEnv, .emptyStdin)
        TestWindow.new(id: 3, parent: workspace.rootTilingContainer)

        currentlyManipulatedWithMouseWindowId = OpaqueWindowId(1)
        defer { currentlyManipulatedWithMouseWindowId = nil }
        assertEquals(workspace.reapplyStickyGridIfWindowsChanged(), false)
        currentlyManipulatedWithMouseWindowId = nil
        assertEquals(workspace.reapplyStickyGridIfWindowsChanged(), true)
    }
}

@MainActor
@Suite(.serializedGlobally)
struct GridInvisibleWindowsTest {
    init() { setUpWorkspacesForTests() }

    @Test func testInvisibleWindowsGetNoCell() async {
        // A visible window with a background tab, plus one more visible window
        let workspace = Workspace.get(byName: name).apply {
            $0.rootTilingContainer.apply {
                TestWindow.new(id: 1, parent: $0)
                TestWindow.new(id: 2, parent: $0).lifeStatus = .invisible
                TestWindow.new(id: 3, parent: $0)
            }
        }
        assertEquals(workspace.focusWorkspace(), true)
        await parseCommand("grid auto").cmdOrDie.run(.defaultEnv, .emptyStdin)
        workspace.normalizeContainers()
        // Two visible windows: side by side. The tab rides along with window 1, it doesn't get its own cell
        assertEquals(workspace.layoutDescription, .workspace([.h_tiles([.v_tiles([.window(1), .window(2)]), .window(3)])]))
        assertEquals(workspace.rootTilingContainer.inhabitedChildren.count, 2)
    }

    @Test func testSingleVisibleWindowFillsTheScreen() async {
        let workspace = Workspace.get(byName: name).apply {
            $0.rootTilingContainer.apply {
                TestWindow.new(id: 1, parent: $0)
                TestWindow.new(id: 2, parent: $0).lifeStatus = .invisible
            }
        }
        assertEquals(workspace.focusWorkspace(), true)
        await parseCommand("grid auto").cmdOrDie.run(.defaultEnv, .emptyStdin)
        workspace.normalizeContainers()
        assertEquals(workspace.rootTilingContainer.inhabitedChildren.count, 1)
    }

    @Test func testTabSwitchKeepsTheSlot() async {
        let workspace = Workspace.get(byName: name).apply {
            $0.rootTilingContainer.apply {
                TestWindow.new(id: 1, parent: $0)
                TestWindow.new(id: 2, parent: $0).lifeStatus = .invisible // background tab of window 1
                TestWindow.new(id: 3, parent: $0)
            }
        }
        assertEquals(workspace.focusWorkspace(), true)
        await parseCommand("grid auto").cmdOrDie.run(.defaultEnv, .emptyStdin)
        let w1 = workspace.allLeafWindowsRecursive.first { $0.windowId == OpaqueWindowId(1) }!
        let w2 = workspace.allLeafWindowsRecursive.first { $0.windowId == OpaqueWindowId(2) }!
        // Switch tabs
        w1.lifeStatus = .invisible
        w2.lifeStatus = .alive
        assertEquals(workspace.reapplyStickyGridIfWindowsChanged(), true)
        workspace.normalizeContainers()
        // Window 2 is in the left slot where window 1 was, window 3 didn't move
        assertEquals(workspace.layoutDescription, .workspace([.h_tiles([.v_tiles([.window(1), .window(2)]), .window(3)])]))
        // Invisible windows coming and going without a visible change don't rebuild
        TestWindow.new(id: 4, parent: workspace.rootTilingContainer).lifeStatus = .invisible
        assertEquals(workspace.reapplyStickyGridIfWindowsChanged(), false)
    }
}
