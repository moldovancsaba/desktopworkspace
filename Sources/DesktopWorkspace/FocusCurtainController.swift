import AppKit
import SwiftUI

/// Assistive Focus Curtain (Screen Dimmer) that dims background clutter behind an active workspace
/// to reduce visual distractions and cognitive overload without intercepting mouse events.
@MainActor
final class FocusCurtainController {
    private var window: NSWindow?

    func show(on screen: NSScreen) {
        let frame = screen.visibleFrame
        if let existing = window {
            existing.setFrame(frame, display: true)
            existing.orderBack(nil)
            return
        }

        let win = NSWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isOpaque = false
        win.backgroundColor = NSColor.black.withAlphaComponent(0.48)
        win.ignoresMouseEvents = true
        win.hasShadow = false
        win.level = .normal
        win.collectionBehavior = [.fullScreenNone, .ignoresCycle]
        win.isReleasedWhenClosed = false
        win.orderBack(nil)
        self.window = win
    }

    func close() {
        window?.close()
        window = nil
    }
}
