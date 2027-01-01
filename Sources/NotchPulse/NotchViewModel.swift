import AppKit
import Combine
import SwiftUI

enum HUDKind: Equatable {
    case volume
    case brightness
}

enum NotchMode: Equatable {
    case idle
    case compactMusic
    case expandedMusic
    case agentAlert
    case hud(HUDKind)
}

final class NotchViewModel: ObservableObject {
    @Published var mode: NotchMode = .idle
    @Published var currentAlert: AgentAlertEvent?
    @Published var isHoveringPill: Bool = false
    @Published var compactTrackPulse: CGFloat = 0
    @Published var isScrubbing: Bool = false

    let media = MediaManager()
    let mediaKeys = MediaKeyInterceptor()
    let agentBridge = AgentBridge()
    let volume = VolumeManager()
    let brightness = BrightnessManager()

    // Exact hardware notch geometry (in points)
    @Published var notchWidth: CGFloat = 186
    @Published var notchHeight: CGFloat = 32

    // Canvas size (max expanded envelope)
    let canvasWidth: CGFloat = 420
    let canvasHeight: CGFloat = 190

    private var cancellables = Set<AnyCancellable>()
    private var hoverExpandTask: DispatchWorkItem?
    private var hoverCollapseTask: DispatchWorkItem?
    private var alertDismissTask: DispatchWorkItem?
    private var volumeDismissTask: DispatchWorkItem?

    var soundEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "soundEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "soundEnabled") }
    }

    init() {
        updateNotchGeometry()

        media.$track
            .receive(on: RunLoop.main)
            .sink { [weak self] track in
                guard let self else { return }
                self.mediaKeys.isSpotifyActive = (track.bundleId == "com.spotify.client")
                self.reconcileMode()
            }
            .store(in: &cancellables)

        mediaKeys.onSpotifySkip = { [weak self] direction in
            self?.media.skipSpotifyViaAppleScript(direction)
        }
        mediaKeys.start(promptIfNeeded: true)

        media.onTrackChanged = { [weak self] in
            self?.triggerCompactTrackPulse()
        }

        agentBridge.onEvent = { [weak self] event in
            self?.presentAlert(event)
        }
        agentBridge.start()

        volume.onVolumeChanged = { [weak self] _, _ in
            self?.presentHUD(.volume)
        }

        brightness.onBrightnessChanged = { [weak self] _ in
            self?.presentHUD(.brightness)
        }
    }

    func updateNotchGeometry(for screen: NSScreen? = nil) {
        let targetScreen = screen ?? NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main
        guard let s = targetScreen else { return }

        // Menu bar height (e.g. 38pt on 1728x1117 MacBook Pro) so the bar sits flush with the menu bar bottom edge
        let menuBarHeight = s.frame.maxY - s.visibleFrame.maxY

        if s.safeAreaInsets.top > 0,
           let left = s.auxiliaryTopLeftArea,
           let right = s.auxiliaryTopRightArea {
            let physicalWidth = max(160, s.frame.width - left.width - right.width)
            let flushHeight = max(s.safeAreaInsets.top, menuBarHeight > 0 ? menuBarHeight : 38) + 1.5
            notchWidth = physicalWidth
            notchHeight = flushHeight
        } else {
            notchWidth = 186
            notchHeight = menuBarHeight > 0 ? menuBarHeight : 32
        }
    }

    /// Current visible pill size (including the top concave ears width padding)
    var currentPillSize: CGSize {
        switch mode {
        case .idle:
            return CGSize(width: notchWidth, height: notchHeight)
        case .compactMusic:
            // Left cover wing (48) + hardware notch + Right waveform wing (48) + subtle track-change breath
            return CGSize(width: notchWidth + 96 + compactTrackPulse, height: notchHeight)
        case .expandedMusic:
            return CGSize(width: 372, height: 158)
        case .agentAlert:
            return CGSize(width: 356, height: 82)
        case .hud:
            return CGSize(width: 296, height: 74)
        }
    }

    /// Hit-test rect inside the canvas (in AppKit bottom-left window coordinates).
    /// Extends past canvasHeight (+12pt) so pushing the cursor to the top screen edge always hits!
    var hitRectInWindow: CGRect {
        let size = currentPillSize
        let hitW = size.width + (mode == .idle ? 14 : 24)
        let bottomPad: CGFloat = (mode == .expandedMusic) ? 10 : 8
        let hitH = size.height + bottomPad + 12
        let x = (canvasWidth - hitW) / 2.0
        let y = canvasHeight - (size.height + bottomPad)
        return CGRect(x: x, y: y, width: hitW, height: hitH)
    }

    func reconcileMode() {
        if currentAlert != nil {
            if mode != .agentAlert {
                withAnimation(.spring(response: 0.40, dampingFraction: 0.78)) {
                    mode = .agentAlert
                }
            }
            return
        }

        if case .hud = mode {
            return
        }

        if mode == .expandedMusic {
            if !media.track.hasTrack {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                    mode = .idle
                }
            }
            return
        }

        let target: NotchMode = media.track.hasTrack ? .compactMusic : .idle
        if mode != target {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.80)) {
                mode = target
            }
        }
    }

    func setHovering(_ hovering: Bool) {
        guard hovering != isHoveringPill else { return }
        isHoveringPill = hovering

        hoverExpandTask?.cancel()
        hoverCollapseTask?.cancel()

        if hovering {
            // Pause alert/volume auto-dismiss while hovering
            alertDismissTask?.cancel()
            volumeDismissTask?.cancel()

            if mode == .compactMusic {
                let task = DispatchWorkItem { [weak self] in
                    guard let self, self.isHoveringPill, self.mode == .compactMusic else { return }
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
                        self.mode = .expandedMusic
                    }
                }
                hoverExpandTask = task
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: task)
            }
        } else {
            // Do not collapse while the user is actively scrubbing a slider
            if isScrubbing { return }

            if mode == .expandedMusic {
                let task = DispatchWorkItem { [weak self] in
                    guard let self, !self.isHoveringPill, self.mode == .expandedMusic else { return }
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                        self.mode = self.media.track.hasTrack ? .compactMusic : .idle
                    }
                }
                hoverCollapseTask = task
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: task)
            } else if mode == .agentAlert {
                scheduleAlertDismiss(after: 2.2)
            } else if case .hud = mode {
                scheduleVolumeDismiss(after: 0.9)
            }
        }
    }

    func presentHUD(_ kind: HUDKind) {
        volumeDismissTask?.cancel()
        if mode != .hud(kind) {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                mode = .hud(kind)
            }
        }
        if !isHoveringPill {
            scheduleVolumeDismiss(after: 1.45)
        }
    }

    func setScrubbing(_ scrubbing: Bool) {
        guard scrubbing != isScrubbing else { return }
        isScrubbing = scrubbing
        media.isScrubbing = scrubbing
        if scrubbing {
            hoverCollapseTask?.cancel()
            volumeDismissTask?.cancel()
        } else if !isHoveringPill {
            if mode == .expandedMusic {
                let task = DispatchWorkItem { [weak self] in
                    guard let self, !self.isHoveringPill, !self.isScrubbing, self.mode == .expandedMusic else { return }
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                        self.mode = self.media.track.hasTrack ? .compactMusic : .idle
                    }
                }
                hoverCollapseTask = task
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: task)
            } else if case .hud = mode {
                scheduleVolumeDismiss(after: 1.0)
            }
        }
    }

    func openMusicFromHUD() {
        volumeDismissTask?.cancel()
        withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
            mode = .expandedMusic
        }
    }

    /// Subtle iOS Dynamic Island outward breath when skipping tracks while collapsed
    func triggerCompactTrackPulse() {
        guard mode == .compactMusic else { return }
        withAnimation(.spring(response: 0.22, dampingFraction: 0.65)) {
            compactTrackPulse = 10
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                self?.compactTrackPulse = 0
            }
        }
    }

    private func scheduleVolumeDismiss(after seconds: Double) {
        volumeDismissTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self, case .hud = self.mode else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                if self.currentAlert != nil {
                    self.mode = .agentAlert
                } else {
                    self.mode = self.media.track.hasTrack ? .compactMusic : .idle
                }
            }
        }
        volumeDismissTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: task)
    }

    func presentAlert(_ event: AgentAlertEvent) {
        alertDismissTask?.cancel()
        currentAlert = event

        if soundEnabled {
            NSSound(named: NSSound.Name("Glass"))?.play()
        }

        withAnimation(.spring(response: 0.40, dampingFraction: 0.76)) {
            mode = .agentAlert
        }

        if !isHoveringPill {
            scheduleAlertDismiss(after: 6.5)
        }
    }

    func dismissAlertAndFocusTarget() {
        let alert = currentAlert
        dismissAlert()
        if let alert {
            AgentBridge.focusApp(for: alert)
        } else {
            AgentBridge.focusGhostty()
        }
    }

    func dismissAlert() {
        alertDismissTask?.cancel()
        currentAlert = nil
        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
            mode = media.track.hasTrack ? .compactMusic : .idle
        }
    }

    func triggerTestAlert(agent: AgentAlertEvent.AgentKind = .claude) {
        presentAlert(
            AgentAlertEvent(
                agent: agent,
                title: "\(agent.displayName) 已完成",
                subtitle: "NotchPulse",
                timestamp: Date()
            )
        )
    }

    private func scheduleAlertDismiss(after seconds: Double) {
        alertDismissTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            self?.dismissAlert()
        }
        alertDismissTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: task)
    }
}
