import Foundation
import AppKit
import SwiftUI
import ApplicationServices
import os

private let storeLogger = Logger(subsystem: "com.moldovancsaba.DesktopWorkspace", category: "WorkspaceStore")

enum CaptureResult {
    case success(SavedWorkspace)
    case needsAccessibility
    case noOpenWindows
}

@MainActor
final class WorkspaceStore: ObservableObject {
    @Published var workspaces: [SavedWorkspace] = []
    @Published var selectedWorkspaceId: UUID? {
        didSet {
            if let id = selectedWorkspaceId {
                UserDefaults.standard.set(id.uuidString, forKey: "selectedWorkspaceId")
            } else {
                UserDefaults.standard.removeObject(forKey: "selectedWorkspaceId")
            }
        }
    }
    @Published var installedApps: [InstalledApp] = []
    @Published var isLoadingApps: Bool = false

    private let saveURL: URL
    private let iconCache = NSCache<NSString, NSImage>()
    private let saveQueue = DispatchQueue(label: "com.moldovancsaba.DesktopWorkspace.store", qos: .utility)
    private var pendingSaveWorkItem: DispatchWorkItem?
    private var terminateObserver: NSObjectProtocol?

    init(saveURL: URL? = nil, loadAppsOnInit: Bool = false) {
        iconCache.countLimit = 128
        if let saveURL {
            self.saveURL = saveURL
            try? FileManager.default.createDirectory(at: saveURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let folder = appSupport.appendingPathComponent("DesktopWorkspace", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            self.saveURL = folder.appendingPathComponent("workspaces.json")
        }

        loadWorkspaces()
        if loadAppsOnInit {
            loadInstalledApps()
        }

        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.flushWorkspaces()
            }
        }
    }

    func loadInstalledAppsIfNeeded() {
        guard installedApps.isEmpty, !isLoadingApps else { return }
        loadInstalledApps()
    }

    var selectedWorkspace: SavedWorkspace? {
        guard let id = selectedWorkspaceId else { return workspaces.first }
        return workspaces.first(where: { $0.id == id })
    }

    func binding(for id: UUID) -> Binding<SavedWorkspace>? {
        guard let initial = workspaces.first(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { self.workspaces.first(where: { $0.id == id }) ?? initial },
            set: { newValue in
                guard let idx = self.workspaces.firstIndex(where: { $0.id == id }) else { return }
                self.workspaces[idx] = newValue
                self.saveWorkspaces()
            }
        )
    }

    func addWorkspace() {
        let count = workspaces.count + 1
        let ws = SavedWorkspace(
            name: "Workspace \(count)",
            presetId: "3-columns"
        )
        workspaces.append(ws)
        selectedWorkspaceId = ws.id
        saveWorkspaces()
    }

    func duplicateWorkspace(_ ws: SavedWorkspace) {
        var copy = ws
        copy.id = UUID()
        copy.name = "\(ws.name) Copy"
        copy.savedFrame = nil
        workspaces.append(copy)
        selectedWorkspaceId = copy.id
        saveWorkspaces()
    }

    func deleteWorkspace(_ id: UUID) {
        workspaces.removeAll { $0.id == id }
        if selectedWorkspaceId == id {
            selectedWorkspaceId = workspaces.first?.id
        }
        saveWorkspaces()
    }

    func icon(for assignment: AppAssignment) -> NSImage {
        let cacheKey = (assignment.bundleIdentifier.isEmpty ? assignment.path : assignment.bundleIdentifier) as NSString
        if let cached = iconCache.object(forKey: cacheKey) {
            return cached
        }
        let rawIcon: NSImage
        if FileManager.default.fileExists(atPath: assignment.path) {
            rawIcon = NSWorkspace.shared.icon(forFile: assignment.path)
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: assignment.bundleIdentifier) {
            rawIcon = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            rawIcon = NSWorkspace.shared.icon(for: .applicationBundle)
        }
        let sized = Self.downsampleIcon(rawIcon, size: 32)
        iconCache.setObject(sized, forKey: cacheKey)
        return sized
    }

    private static func downsampleIcon(_ image: NSImage, size: CGFloat) -> NSImage {
        let targetSize = NSSize(width: size, height: size)
        let resized = NSImage(size: targetSize)
        resized.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: targetSize), from: .zero, operation: .copy, fraction: 1.0)
        resized.unlockFocus()
        return resized
    }

    func updateSavedFrame(_ rect: CGRect, for workspaceId: UUID) {
        guard let idx = workspaces.firstIndex(where: { $0.id == workspaceId }) else { return }
        workspaces[idx].savedFrame = CodableRect(rect)
        saveWorkspaces()
    }

    func saveWorkspaces() {
        pendingSaveWorkItem?.cancel()
        let snapshot = workspaces
        let url = saveURL
        let item = DispatchWorkItem {
            Self.writeWorkspaces(snapshot, to: url)
        }
        pendingSaveWorkItem = item
        saveQueue.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    func flushWorkspaces() {
        guard pendingSaveWorkItem != nil else { return }
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil
        Self.writeWorkspaces(workspaces, to: saveURL)
    }

    private static func writeWorkspaces(_ snapshot: [SavedWorkspace], to url: URL) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(snapshot)
            try data.write(to: url, options: .atomic)
        } catch {
            storeLogger.error("Failed to save workspaces: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func loadWorkspaces() {
        if let data = try? Data(contentsOf: saveURL),
           let decoded = try? JSONDecoder().decode([SavedWorkspace].self, from: data),
           !decoded.isEmpty {
            self.workspaces = decoded
            if let savedIdStr = UserDefaults.standard.string(forKey: "selectedWorkspaceId"),
               let savedId = UUID(uuidString: savedIdStr),
               decoded.contains(where: { $0.id == savedId }) {
                self.selectedWorkspaceId = savedId
            } else {
                self.selectedWorkspaceId = decoded.first?.id
            }
            return
        }

        // Seed starter templates on first run
        let starter1 = SavedWorkspace(
            name: "3 Columns",
            presetId: "3-columns"
        )
        let starter2 = SavedWorkspace(
            name: "2 Top + 1 Bottom",
            presetId: "2-top-1-bottom"
        )
        self.workspaces = [starter1, starter2]
        self.selectedWorkspaceId = starter1.id
        saveWorkspaces()
    }

    func loadInstalledApps() {
        isLoadingApps = true
        Task.detached(priority: .userInitiated) {
            let searchDirs = [
                "/Applications",
                "/System/Applications",
                "/System/Applications/Utilities",
                "/System/Cryptexes/App/System/Applications",
                NSHomeDirectory() + "/Applications"
            ]
            var found: [InstalledApp] = []
            var seenBundleIds = Set<String>()
            let fm = FileManager.default

            for dir in searchDirs {
                let dirURL = URL(fileURLWithPath: dir)
                guard let items = try? fm.contentsOfDirectory(
                    at: dirURL,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                ) else { continue }

                for url in items {
                    if url.pathExtension == "app" {
                        if let app = Self.makeInstalledApp(from: url, seen: &seenBundleIds) {
                            found.append(app)
                        }
                    } else {
                        // One level deeper for subfolders like /Applications/Utilities
                        var isDir: ObjCBool = false
                        if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                            if let subItems = try? fm.contentsOfDirectory(
                                at: url,
                                includingPropertiesForKeys: nil,
                                options: [.skipsHiddenFiles]
                            ) {
                                for sub in subItems where sub.pathExtension == "app" {
                                    if let app = Self.makeInstalledApp(from: sub, seen: &seenBundleIds) {
                                        found.append(app)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            let sorted = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            await MainActor.run {
                self.installedApps = sorted
                self.isLoadingApps = false
            }
        }
    }

    func loadRunningWindows() -> [RunningWindowItem] {
        let myPid = ProcessInfo.processInfo.processIdentifier
        let regularApps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular &&
            !$0.isTerminated &&
            $0.processIdentifier != myPid &&
            $0.bundleIdentifier != nil &&
            $0.bundleURL != nil
        }

        // Map CGWindow bounds for windowNumber lookup
        let cgList = (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        var cgByPid: [pid_t: [(num: Int, bounds: CGRect, layer: Int, alpha: Double, onScreen: Bool, name: String)]] = [:]
        for info in cgList {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let num = info[kCGWindowNumber as String] as? Int,
                  let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let x = boundsDict["X"] as? Double, let y = boundsDict["Y"] as? Double,
                  let w = boundsDict["Width"] as? Double, let h = boundsDict["Height"] as? Double else {
                continue
            }
            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
            let onScreen = (info[kCGWindowIsOnscreen as String] as? Bool) ?? false
            let name = (info[kCGWindowName as String] as? String) ?? ""
            cgByPid[pid, default: []].append((num, CGRect(x: x, y: y, width: w, height: h), layer, alpha, onScreen, name))
        }

        var items: [RunningWindowItem] = []

        if AXIsProcessTrusted() {
            for app in regularApps {
                guard let bundleId = app.bundleIdentifier, let bundleURL = app.bundleURL else { continue }
                let pid = app.processIdentifier
                let appName = app.localizedName ?? bundleURL.deletingPathExtension().lastPathComponent
                let icon = app.icon ?? NSWorkspace.shared.icon(forFile: bundleURL.path)
                let appEl = AXUIElementCreateApplication(pid)

                var windowsRef: CFTypeRef?
                guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &windowsRef) == .success,
                      let axWindows = windowsRef as? [AXUIElement] else {
                    continue
                }

                var winIdx = 0
                for win in axWindows {
                    guard axString(win, kAXRoleAttribute) == kAXWindowRole as String else { continue }
                    if let subrole = axString(win, kAXSubroleAttribute),
                       subrole != kAXStandardWindowSubrole as String {
                        continue
                    }

                    guard let pos = axPoint(win, kAXPositionAttribute),
                          let sz = axSize(win, kAXSizeAttribute),
                          sz.width >= 150, sz.height >= 150 else {
                        continue
                    }

                    winIdx += 1
                    let isMin = axBool(win, kAXMinimizedAttribute) ?? false
                    let rawTitle = (axString(win, kAXTitleAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let displayTitle: String
                    if !rawTitle.isEmpty {
                        displayTitle = isMin ? "\(rawTitle) (Minimized)" : rawTitle
                    } else {
                        displayTitle = "Window #\(winIdx) (\(Int(sz.width))×\(Int(sz.height)))\(isMin ? " (Minimized)" : "")"
                    }

                    // Match CGWindowNumber by closest 4D bounds (x, y, width, height)
                    let axRect = CGRect(origin: pos, size: sz)
                    let matchedCG = cgByPid[pid]?.min(by: { a, b in
                        let da = abs(a.bounds.origin.x - axRect.origin.x)
                            + abs(a.bounds.origin.y - axRect.origin.y)
                            + abs(a.bounds.width - axRect.width)
                            + abs(a.bounds.height - axRect.height)
                        let db = abs(b.bounds.origin.x - axRect.origin.x)
                            + abs(b.bounds.origin.y - axRect.origin.y)
                            + abs(b.bounds.width - axRect.width)
                            + abs(b.bounds.height - axRect.height)
                        return da < db
                    })
                    let winNum = matchedCG?.num ?? 0

                    items.append(RunningWindowItem(
                        id: "\(pid)-\(winNum)-\(winIdx)",
                        pid: pid,
                        windowNumber: winNum,
                        appName: appName,
                        bundleIdentifier: bundleId,
                        bundlePath: bundleURL.path,
                        windowTitle: displayTitle,
                        rawWindowTitle: rawTitle,
                        icon: icon
                    ))
                }
            }
        } else {
            // Fallback when Accessibility is not yet granted: visible on-screen windows of regular GUI apps only
            let regularByPid = Dictionary(uniqueKeysWithValues: regularApps.map { ($0.processIdentifier, $0) })
            for (pid, windows) in cgByPid {
                guard let app = regularByPid[pid],
                      let bundleId = app.bundleIdentifier,
                      let bundleURL = app.bundleURL else { continue }
                let appName = app.localizedName ?? bundleURL.deletingPathExtension().lastPathComponent
                let icon = app.icon ?? NSWorkspace.shared.icon(forFile: bundleURL.path)

                for (idx, wInfo) in windows.enumerated() where wInfo.onScreen && wInfo.alpha > 0 && wInfo.bounds.width >= 150 && wInfo.bounds.height >= 150 {
                    let title = wInfo.name.isEmpty
                        ? "Window #\(idx + 1) (\(Int(wInfo.bounds.width))×\(Int(wInfo.bounds.height)))"
                        : wInfo.name
                    items.append(RunningWindowItem(
                        id: "\(pid)-\(wInfo.num)",
                        pid: pid,
                        windowNumber: wInfo.num,
                        appName: appName,
                        bundleIdentifier: bundleId,
                        bundlePath: bundleURL.path,
                        windowTitle: title,
                        icon: icon
                    ))
                }
            }
        }

        return items.sorted {
            if $0.appName.localizedCaseInsensitiveCompare($1.appName) != .orderedSame {
                return $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending
            }
            return $0.windowTitle.localizedCaseInsensitiveCompare($1.windowTitle) == .orderedAscending
        }
    }

    /// Captures all currently visible standard windows on the active/most-populated screen into a new Custom workspace.
    func captureCurrentDesktop() -> CaptureResult {
        guard AXIsProcessTrusted() else { return .needsAccessibility }
        guard !NSScreen.screens.isEmpty else { return .noOpenWindows }

        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let myPid = ProcessInfo.processInfo.processIdentifier
        let regularApps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != myPid && $0.bundleIdentifier != nil && $0.bundleURL != nil
        }

        // Collect all visible standard windows across apps + CGWindow IDs
        let cgList = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        var cgByPid: [pid_t: [(num: Int, bounds: CGRect)]] = [:]
        for info in cgList {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let num = info[kCGWindowNumber as String] as? Int,
                  let b = info[kCGWindowBounds as String] as? [String: Any],
                  let x = b["X"] as? Double, let y = b["Y"] as? Double,
                  let w = b["Width"] as? Double, let h = b["Height"] as? Double else { continue }
            cgByPid[pid, default: []].append((num, CGRect(x: x, y: y, width: w, height: h)))
        }

        struct CapturedWin {
            let bundleId: String
            let appName: String
            let bundlePath: String
            let rect: CGRect
            let rawTitle: String
            let winNum: Int?
        }

        var allWindows: [CapturedWin] = []
        for app in regularApps {
            guard let bundleId = app.bundleIdentifier, let bundleURL = app.bundleURL else { continue }
            let pid = app.processIdentifier
            let appName = app.localizedName ?? bundleURL.deletingPathExtension().lastPathComponent
            let appEl = AXUIElementCreateApplication(pid)

            var windowsRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &windowsRef) == .success,
                  let axWindows = windowsRef as? [AXUIElement] else {
                continue
            }

            for win in axWindows {
                guard axString(win, kAXRoleAttribute) == kAXWindowRole as String else { continue }
                if let sub = axString(win, kAXSubroleAttribute), sub != kAXStandardWindowSubrole as String { continue }
                if axBool(win, kAXMinimizedAttribute) == true { continue }
                guard let pos = axPoint(win, kAXPositionAttribute),
                      let sz = axSize(win, kAXSizeAttribute),
                      sz.width >= 150, sz.height >= 150 else { continue }

                let winRect = CGRect(origin: pos, size: sz)
                let rawTitle = (axString(win, kAXTitleAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let matchedCG = cgByPid[pid]?.min(by: { a, b in
                    let da = abs(a.bounds.origin.x - winRect.origin.x) + abs(a.bounds.origin.y - winRect.origin.y) + abs(a.bounds.width - winRect.width) + abs(a.bounds.height - winRect.height)
                    let db = abs(b.bounds.origin.x - winRect.origin.x) + abs(b.bounds.origin.y - winRect.origin.y) + abs(b.bounds.width - winRect.width) + abs(b.bounds.height - winRect.height)
                    return da < db
                })
                allWindows.append(CapturedWin(
                    bundleId: bundleId,
                    appName: appName,
                    bundlePath: bundleURL.path,
                    rect: winRect,
                    rawTitle: rawTitle,
                    winNum: matchedCG?.num
                ))
            }
        }

        guard !allWindows.isEmpty else { return .noOpenWindows }

        // Pick the screen that contains the most visible windows (preferring NSScreen.main on ties)
        let preferredFallback = NSScreen.main ?? NSScreen.screens[0]
        let screen = NSScreen.screens.max(by: { a, b in
            let aVis = a.visibleFrame
            let aAX = CGRect(x: aVis.origin.x, y: primaryHeight - (aVis.origin.y + aVis.height), width: aVis.width, height: aVis.height)
            let bVis = b.visibleFrame
            let bAX = CGRect(x: bVis.origin.x, y: primaryHeight - (bVis.origin.y + bVis.height), width: bVis.width, height: bVis.height)
            let countA = allWindows.filter { $0.rect.intersection(aAX).width >= 100 && $0.rect.intersection(aAX).height >= 100 }.count
            let countB = allWindows.filter { $0.rect.intersection(bAX).width >= 100 && $0.rect.intersection(bAX).height >= 100 }.count
            if countA != countB { return countA < countB }
            return a != preferredFallback && b == preferredFallback
        }) ?? preferredFallback

        let visible = screen.visibleFrame
        let containerAX = CGRect(x: visible.origin.x, y: primaryHeight - (visible.origin.y + visible.height), width: visible.width, height: visible.height)

        var slots: [LayoutSlot] = []
        var slotApps: [Int: AppAssignment] = [:]
        var slotIndex = 0

        for item in allWindows {
            let clipped = item.rect.intersection(containerAX)
            guard !clipped.isNull, clipped.width >= 100, clipped.height >= 100 else { continue }

            let norm = NormalizedRect(
                x: max(0, min(1, (clipped.origin.x - containerAX.origin.x) / containerAX.width)),
                y: max(0, min(1, (clipped.origin.y - containerAX.origin.y) / containerAX.height)),
                width: max(0.1, min(1, clipped.width / containerAX.width)),
                height: max(0.1, min(1, clipped.height / containerAX.height))
            )

            slots.append(LayoutSlot(id: slotIndex, label: item.appName, rect: norm))
            slotApps[slotIndex] = AppAssignment(
                bundleIdentifier: item.bundleId,
                name: item.appName,
                path: item.bundlePath,
                preferredWindowTitle: item.rawTitle.isEmpty ? nil : item.rawTitle,
                preferredWindowNumber: item.winNum
            )
            slotIndex += 1
        }

        guard !slots.isEmpty else { return .noOpenWindows }
        let ws = SavedWorkspace(
            name: "Captured \(workspaces.count + 1)",
            presetId: "custom",
            customSlots: slots,
            slotApps: slotApps,
            spaceBehavior: .currentDesktop,
            targetDisplayName: screen.displayTag
        )
        workspaces.append(ws)
        selectedWorkspaceId = ws.id
        saveWorkspaces()
        return .success(ws)
    }

    private func axString(_ el: AXUIElement, _ attr: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success else { return nil }
        return ref as? String
    }

    private func axBool(_ el: AXUIElement, _ attr: String) -> Bool? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success else { return nil }
        return ref as? Bool
    }

    private func axPoint(_ el: AXUIElement, _ attr: String) -> CGPoint? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success, let v = ref else { return nil }
        var pt = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &pt) ? pt : nil
    }

    private func axSize(_ el: AXUIElement, _ attr: String) -> CGSize? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &ref) == .success, let v = ref else { return nil }
        var sz = CGSize.zero
        return AXValueGetValue(v as! AXValue, .cgSize, &sz) ? sz : nil
    }

    nonisolated private static func makeInstalledApp(from url: URL, seen: inout Set<String>) -> InstalledApp? {
        let resolvedURL = url.resolvingSymlinksInPath()
        guard let bundle = Bundle(url: resolvedURL),
              let bundleId = bundle.bundleIdentifier else {
            return nil
        }
        guard !seen.contains(bundleId) else { return nil }
        seen.insert(bundleId)

        let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? resolvedURL.deletingPathExtension().lastPathComponent
        let icon = NSWorkspace.shared.icon(forFile: resolvedURL.path)

        return InstalledApp(
            name: displayName,
            bundleIdentifier: bundleId,
            path: resolvedURL.path,
            icon: icon
        )
    }
}
