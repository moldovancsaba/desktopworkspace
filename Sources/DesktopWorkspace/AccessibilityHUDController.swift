import AppKit
import SwiftUI

/// Large-target, high-contrast Assistive Control HUD for motor-impaired and VoiceOver users.
/// Allows one-click workspace focus, re-alignment, Focus Curtain toggling, and safe detachment
/// without fine-motor window dragging or small toolbar targets.
@MainActor
final class AccessibilityHUDController: ObservableObject {
    @Published var workspaceName: String
    @Published var isCurtainEnabled: Bool

    private var panel: NSPanel?

    var onFocus: (() -> Void)?
    var onRealign: (() -> Void)?
    var onToggleCurtain: (() -> Void)?
    var onStopTracking: (() -> Void)?
    var onDismissHUD: (() -> Void)?

    init(workspaceName: String, isCurtainEnabled: Bool) {
        self.workspaceName = workspaceName
        self.isCurtainEnabled = isCurtainEnabled
    }

    func show(on screen: NSScreen) {
        let width: CGFloat = 560
        let height: CGFloat = 68
        let visible = screen.visibleFrame
        let rect = CGRect(
            x: round(visible.midX - width / 2),
            y: visible.minY + 18,
            width: width,
            height: height
        )

        if let existing = panel {
            existing.setFrame(rect, display: true)
            existing.orderFrontRegardless()
            return
        }

        let p = NSPanel(
            contentRect: rect,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.fullScreenNone, .canJoinAllSpaces]
        p.isReleasedWhenClosed = false

        let root = AssistiveHUDView(
            controller: self,
            onFocus: { [weak self] in self?.onFocus?() },
            onRealign: { [weak self] in self?.onRealign?() },
            onToggleCurtain: { [weak self] in self?.onToggleCurtain?() },
            onStopTracking: { [weak self] in self?.onStopTracking?() },
            onDismissHUD: { [weak self] in self?.onDismissHUD?() }
        )
        p.contentView = NSHostingView(rootView: root)
        p.orderFrontRegardless()
        self.panel = p
    }

    func close() {
        panel?.close()
        panel = nil
    }
}

private struct AssistiveHUDView: View {
    @ObservedObject var controller: AccessibilityHUDController
    let onFocus: () -> Void
    let onRealign: () -> Void
    let onToggleCurtain: () -> Void
    let onStopTracking: () -> Void
    let onDismissHUD: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "accessibility")
                    .font(.title3)
                    .foregroundStyle(.white)
                Text(controller.workspaceName)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Assistive HUD for workspace \(controller.workspaceName)")

            Spacer(minLength: 4)

            Button(action: onFocus) {
                Label("Focus", systemImage: "macwindow.on.rectangle")
                    .frame(minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel("Focus workspace windows")
            .accessibilityHint("Brings all windows in \(controller.workspaceName) to the front")

            Button(action: onRealign) {
                Label("Re-Align", systemImage: "arrow.triangle.2.circlepath")
                    .frame(minHeight: 36)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Re-align workspace windows")
            .accessibilityHint("Snaps all windows in \(controller.workspaceName) back to their layout")

            Button(action: onToggleCurtain) {
                Label(controller.isCurtainEnabled ? "Curtain On" : "Curtain Off",
                      systemImage: controller.isCurtainEnabled ? "eye.slash.fill" : "eye")
                    .frame(minHeight: 36)
            }
            .buttonStyle(.bordered)
            .tint(controller.isCurtainEnabled ? .accentColor : .secondary)
            .accessibilityLabel(controller.isCurtainEnabled ? "Disable Focus Curtain" : "Enable Focus Curtain")
            .accessibilityHint("Dims background desktop clutter behind the active workspace")

            Button(action: onStopTracking) {
                Image(systemName: "stop.circle")
                    .frame(minWidth: 36, minHeight: 36)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Stop tracking workspace")

            Button(action: onDismissHUD) {
                Image(systemName: "xmark")
                    .frame(minWidth: 32, minHeight: 36)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.8))
            .accessibilityLabel("Hide Assistive HUD")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.black.opacity(0.86))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.white.opacity(0.28), lineWidth: 1.5)
        )
    }
}
