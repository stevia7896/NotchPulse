import AppKit
import Combine
import SwiftUI

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panel: NotchPanel!
    private var viewModel: NotchViewModel!
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var screenObserver: Any?
    private var modeCancellable: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        viewModel = NotchViewModel()

        let frame = computeWindowFrame()
        panel = NotchPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Just above menu bar so it sits cleanly over the notch, never blocking system modals
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        // Native all-Spaces behavior: NEVER disappears when switching Desktops!
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .stationary,
            .ignoresCycle,
            .fullScreenAuxiliary
        ]
        // Default click-through so Ice.app and menu bar are 100% unaffected outside the pill!
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false

        let hostingView = NSHostingView(rootView: NotchView(viewModel: viewModel, media: viewModel.media, mediaKeys: viewModel.mediaKeys, volume: viewModel.volume, brightness: viewModel.brightness))
        hostingView.frame = NSRect(origin: .zero, size: frame.size)
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.layer?.isOpaque = false
        panel.contentView = hostingView

        panel.orderFrontRegardless()

        // Force clean backing-store flush after morphing so macOS window server never leaves trails
        modeCancellable = viewModel.$mode
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    self?.panel.invalidateShadow()
                    self?.panel.contentView?.needsDisplay = true
                    self?.panel.displayIfNeeded()
                }
            }

        installPassiveMouseMonitors()

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.repositionPanel()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        viewModel?.mediaKeys.stop()
        viewModel?.media.stopBridge()
        viewModel?.agentBridge.stop()
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m) }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m) }
        if let o = screenObserver { NotificationCenter.default.removeObserver(o) }
    }

    private func targetScreen() -> NSScreen? {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func computeWindowFrame() -> NSRect {
        guard let screen = targetScreen() else {
            return NSRect(x: 0, y: 0, width: viewModel.canvasWidth, height: viewModel.canvasHeight)
        }
        viewModel.updateNotchGeometry(for: screen)
        let w = viewModel.canvasWidth
        let h = viewModel.canvasHeight
        let x = screen.frame.midX - w / 2.0
        let y = screen.frame.maxY - h
        return NSRect(x: x, y: y, width: w, height: h)
    }

    private func repositionPanel() {
        let frame = computeWindowFrame()
        panel.setFrame(frame, display: true)
    }

    /// Passive mouse monitors (no CGEventTap!) that dynamically toggle ignoresMouseEvents
    /// ONLY when the cursor is directly over the visible black notch pill.
    private func installPassiveMouseMonitors() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            self?.updatePointerHitState()
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            self?.updatePointerHitState()
            return event
        }
    }

    private func updatePointerHitState() {
        let mouseScreen = NSEvent.mouseLocation
        let windowFrame = panel.frame

        let localPoint = NSPoint(
            x: mouseScreen.x - windowFrame.origin.x,
            y: mouseScreen.y - windowFrame.origin.y
        )

        let insidePill = viewModel.hitRectInWindow.contains(localPoint)

        // Keep capturing mouse events while scrubbing a slider even if cursor drifts outside the pill
        let shouldCapture = viewModel.isScrubbing || (insidePill && (viewModel.mode != .idle))
        if panel.ignoresMouseEvents == shouldCapture {
            panel.ignoresMouseEvents = !shouldCapture
        }

        viewModel.setHovering(insidePill)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
