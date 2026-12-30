import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

final class MediaKeyInterceptor: ObservableObject {
    @Published var isActive: Bool = false

    /// Updated on main thread by NotchViewModel; read on main run loop inside the event tap callback.
    var isSpotifyActive: Bool = false
    var onSpotifySkip: ((TrackChangeDirection) -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var permissionPollTimer: Timer?

    deinit {
        stop()
    }

    func start(promptIfNeeded: Bool = true) {
        if eventTap != nil { return }

        if !AXIsProcessTrusted() {
            if promptIfNeeded {
                let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            }
            if permissionPollTimer == nil {
                permissionPollTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    if AXIsProcessTrusted() {
                        self.attachTap()
                    }
                }
            }
            return
        }

        attachTap()
    }

    func stop() {
        permissionPollTimer?.invalidate()
        permissionPollTimer = nil

        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        if isActive {
            isActive = false
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func attachTap() {
        guard eventTap == nil else { return }

        // NX_SYSDEFINED = 14
        let mask = CGEventMask(1 << 14)
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo -> Unmanaged<CGEvent>? in
                guard let userInfo else {
                    return Unmanaged.passUnretained(event)
                }
                let interceptor = Unmanaged<MediaKeyInterceptor>.fromOpaque(userInfo).takeUnretainedValue()

                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let t = interceptor.eventTap {
                        CGEvent.tapEnable(tap: t, enable: true)
                    }
                    return Unmanaged.passUnretained(event)
                }

                guard type.rawValue == 14,
                      let nsEvent = NSEvent(cgEvent: event),
                      nsEvent.type == .systemDefined,
                      nsEvent.subtype.rawValue == 8 else {
                    return Unmanaged.passUnretained(event)
                }

                let keyCode = Int((nsEvent.data1 & 0xFFFF0000) >> 16)
                let keyFlags = nsEvent.data1 & 0x0000FFFF
                let keyState = (keyFlags & 0xFF00) >> 8
                let isRepeat = (keyFlags & 0x1) != 0

                // Intercept F7/F9 (17=Next, 18=Previous, 19=Fast/F9, 20=Rewind/F7) when Spotify is active
                guard interceptor.isSpotifyActive,
                      keyCode == 17 || keyCode == 18 || keyCode == 19 || keyCode == 20 else {
                    return Unmanaged.passUnretained(event)
                }

                if keyState == 0xA && !isRepeat {
                    let direction: TrackChangeDirection = (keyCode == 17 || keyCode == 19) ? .next : .previous
                    DispatchQueue.main.async { [weak interceptor] in
                        interceptor?.onSpotifySkip?(direction)
                    }
                }

                // Swallow keyDown, keyUp, and repeats so Spotify never seeks instead of skipping
                return nil
            },
            userInfo: refcon
        ) else {
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        eventTap = tap
        runLoopSource = source
        permissionPollTimer?.invalidate()
        permissionPollTimer = nil
        isActive = true
    }
}
