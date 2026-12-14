import Foundation
import AppKit
import ApplicationServices

/// Event-driven Accessibility observer for Auto-Lock Layout.
/// Watches `kAXMovedNotification`, `kAXResizedNotification`, and `kAXUIElementDestroyedNotification`
/// on tracked application PIDs, replacing background polling with ~0% idle CPU.
@MainActor
final class AutoLockObserver {
    private var observers: [AXObserver] = []
    private var pendingWorkItem: DispatchWorkItem?
    private let onEvent: @MainActor () -> Void

    init(pids: [pid_t], onEvent: @escaping @MainActor () -> Void) {
        self.onEvent = onEvent
        let uniquePids = Array(Set(pids.filter { $0 > 0 }))
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        for pid in uniquePids {
            var observer: AXObserver?
            let err = AXObserverCreate(pid, { _, _, _, refcon in
                guard let refcon else { return }
                let owner = Unmanaged<AutoLockObserver>.fromOpaque(refcon).takeUnretainedValue()
                Task { @MainActor in
                    owner.scheduleCallback()
                }
            }, &observer)

            guard err == .success, let observer else { continue }
            let appEl = AXUIElementCreateApplication(pid)
            AXObserverAddNotification(observer, appEl, kAXMovedNotification as CFString, refcon)
            AXObserverAddNotification(observer, appEl, kAXResizedNotification as CFString, refcon)
            AXObserverAddNotification(observer, appEl, kAXUIElementDestroyedNotification as CFString, refcon)
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
            observers.append(observer)
        }
    }

    private func scheduleCallback() {
        pendingWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.onEvent()
            }
        }
        pendingWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }

    func stop() {
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        for observer in observers {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observers.removeAll()
    }
}
