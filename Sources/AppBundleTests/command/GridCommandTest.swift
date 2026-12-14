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
    }

    @Test func testDistribute() {
        assertEquals(distributeGridCells(windowCount: 4, cells: [2, 2]), [2, 2])
        assertEquals(distributeGridCells(windowCount: 1, cells: [2, 2]), [1])
        assertEquals(distributeGridCells(windowCount: 7, cells: [3, 2]), [3, 4])
        assertEquals(distributeGridCells(windowCount: 0, cells: [3, 2]), [])
    }
}
