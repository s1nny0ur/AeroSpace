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
