import XCTest
@testable import DesktopWorkspace

final class DesktopWorkspaceTests: XCTestCase {

    // MARK: - Models & Layout Math

    func testAllPresetIdsAreUniqueAndIncludeStackedFocus() {
        let ids = LayoutPreset.allPresets.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "Preset IDs must be unique")
        XCTAssertTrue(ids.contains("stacked-focus"))
        XCTAssertEqual(LayoutPreset.allPresets.count, 10)
    }

    func testNormalizedRectAccessibilityRectWithGap() {
        let container = CGRect(x: 0, y: 25, width: 1200, height: 800)
        let left = NormalizedRect(x: 0, y: 0, width: 0.5, height: 1.0)
        let right = NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 1.0)

        let leftRect = left.accessibilityRect(inAXContainer: container, gap: 10)
        let rightRect = right.accessibilityRect(inAXContainer: container, gap: 10)

        // Outer edges inset by full gap (10), inner edge inset by halfGap (5)
        XCTAssertEqual(leftRect, CGRect(x: 10, y: 35, width: 585, height: 780))
        XCTAssertEqual(rightRect, CGRect(x: 605, y: 35, width: 585, height: 780))
    }

    func testSavedWorkspaceBackwardCompatibleDecoding() throws {
        let legacyJSON = """
        {
          "name": "Legacy",
          "presetId": "2-columns",
          "createNewDesktop": false
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(SavedWorkspace.self, from: legacyJSON)
        XCTAssertEqual(decoded.name, "Legacy")
        XCTAssertEqual(decoded.presetId, "2-columns")
        XCTAssertEqual(decoded.spaceBehavior, .currentDesktop)
        XCTAssertFalse(decoded.openNewWindowIfRunning)
        XCTAssertFalse(decoded.focusCurtainEnabled)
        XCTAssertFalse(decoded.showAssistiveHUD)
        XCTAssertTrue(decoded.resources.isEmpty)
        XCTAssertNil(decoded.customSlots)
    }

    func testSavedActiveSessionRoundTrip() throws {
        let session = SavedActiveSession(
            workspaceId: UUID(),
            displayTag: "Built-in Retina Display#1",
            trackedWindows: [
                SavedTrackedWindow(slotId: 0, bundleIdentifier: "com.apple.Safari", windowNumber: 42, windowTitle: "Start Page")
            ],
            isDockedToSidebar: true,
            isMaximized: false,
            isVirtualHidden: true
        )
        let data = try JSONEncoder().encode([session])
        let decoded = try JSONDecoder().decode([SavedActiveSession].self, from: data)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].displayTag, "Built-in Retina Display#1")
        XCTAssertEqual(decoded[0].trackedWindows.first?.windowNumber, 42)
        XCTAssertTrue(decoded[0].isDockedToSidebar)
        XCTAssertFalse(decoded[0].isMaximized)
        XCTAssertTrue(decoded[0].isVirtualHidden)
    }

    func testSavedWorkspaceEncodesAndDecodesResources() throws {
        let ws = SavedWorkspace(
            name: "Dev",
            presetId: "stacked-focus",
            resources: [
                WorkspaceResource(kind: .url, value: "https://github.com"),
                WorkspaceResource(kind: .folder, value: "~/Projects")
            ]
        )
        let data = try JSONEncoder().encode(ws)
        let decoded = try JSONDecoder().decode(SavedWorkspace.self, from: data)
        XCTAssertEqual(decoded.resources.count, 2)
        XCTAssertEqual(decoded.resources[0].kind, .url)
        XCTAssertEqual(decoded.resources[1].value, "~/Projects")
    }

    // MARK: - UpdateManager Semver

    @MainActor
    func testSemverComparisons() {
        let mgr = UpdateManager()
        XCTAssertTrue(mgr.isVersion("1.5.0", newerThan: "1.4.2"))
        XCTAssertTrue(mgr.isVersion("1.4.2", newerThan: "1.4.2-beta.1"))
        XCTAssertFalse(mgr.isVersion("1.4.2-rc.1", newerThan: "1.4.2"))
        XCTAssertFalse(mgr.isVersion("1.4.2", newerThan: "1.4.2"))
    }

    // MARK: - WorkspaceStore Safe Binding

    @MainActor
    func testWorkspaceStoreBindingSafeAfterDeletion() {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("dw-test-\(UUID().uuidString)")
            .appendingPathComponent("workspaces.json")
        defer { try? FileManager.default.removeItem(at: tempURL.deletingLastPathComponent()) }

        let store = WorkspaceStore(saveURL: tempURL, loadAppsOnInit: false)
        let initialCount = store.workspaces.count
        store.addWorkspace()
        XCTAssertEqual(store.workspaces.count, initialCount + 1)

        guard let added = store.workspaces.last,
              let binding = store.binding(for: added.id) else {
            XCTFail("Expected binding for newly added workspace")
            return
        }

        // Delete the workspace while a binding reference still exists; reading/writing must not crash
        store.deleteWorkspace(added.id)
        XCTAssertEqual(store.workspaces.count, initialCount)
        XCTAssertEqual(binding.wrappedValue.id, added.id)
        binding.wrappedValue.name = "ShouldNotCrash"
    }

    func testRunningWindowItemDoesNotLeakDisplaySuffixes() {
        let item = RunningWindowItem(
            id: "123-0-1",
            pid: 123,
            windowNumber: 0,
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            bundlePath: "/Applications/Safari.app",
            windowTitle: "Window #1 (1200×800) (Minimized)",
            rawWindowTitle: "",
            icon: NSImage()
        )
        let assignment = item.toAssignment()
        XCTAssertNil(assignment.preferredWindowTitle)
        XCTAssertNil(assignment.preferredWindowNumber)
    }
}
