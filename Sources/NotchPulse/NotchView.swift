import AppKit
import SwiftUI

/// Authentic MacBook Notch shape with concave top-left & top-right ears
struct NotchShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let tr = topCornerRadius
        let br = bottomCornerRadius

        // Start at top-left outer ear
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        // Concave top-left ear curving inward & down
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + tr, y: rect.minY + tr),
            control: CGPoint(x: rect.minX + tr, y: rect.minY)
        )
        // Left vertical edge
        path.addLine(to: CGPoint(x: rect.minX + tr, y: rect.maxY - br))
        // Bottom-left rounded corner
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + tr + br, y: rect.maxY),
            control: CGPoint(x: rect.minX + tr, y: rect.maxY)
        )
        // Bottom horizontal edge
        path.addLine(to: CGPoint(x: rect.maxX - tr - br, y: rect.maxY))
        // Bottom-right rounded corner
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - tr, y: rect.maxY - br),
            control: CGPoint(x: rect.maxX - tr, y: rect.maxY)
        )
        // Right vertical edge
        path.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY + tr))
        // Concave top-right ear curving outward & up
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - tr, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

/// Smooth 60fps Apple Dynamic Island audio equalizer bars
struct AudioWaveformView: View {
    let isPlaying: Bool
    let color: Color
    var barCount: Int = 4
    var maxHeight: CGFloat = 14
    var barWidth: CGFloat = 2.6
    var spacing: CGFloat = 2.2

    private let speeds: [Double] = [5.4, 7.1, 6.2, 8.3, 4.9]
    private let phases: [Double] = [0.0, 1.3, 2.7, 0.8, 3.5]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isPlaying)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: spacing) {
                ForEach(0..<barCount, id: \.self) { i in
                    let h = barHeight(index: i, time: t)
                    Capsule(style: .continuous)
                        .fill(color)
                        .frame(width: barWidth, height: h)
                        .animation(.easeOut(duration: 0.18), value: isPlaying)
                }
            }
            .frame(height: maxHeight)
        }
    }

    private func barHeight(index: Int, time: Double) -> CGFloat {
        guard isPlaying else { return barWidth + 0.6 }
        let speed = speeds[index % speeds.count]
        let phase = phases[index % phases.count]
        let wave1 = sin(time * speed + phase)
        let wave2 = sin(time * (speed * 0.57) + phase * 1.9)
        let normalized = (wave1 * 0.65 + wave2 * 0.35 + 1.0) / 2.0 // 0...1
        let minH: CGFloat = 3.2
        return minH + CGFloat(normalized) * (maxHeight - minH)
    }
}

struct NotchView: View {
    @ObservedObject var viewModel: NotchViewModel
    @ObservedObject var media: MediaManager
    @ObservedObject var mediaKeys: MediaKeyInterceptor
    @ObservedObject var volume: VolumeManager
    @ObservedObject var brightness: BrightnessManager

    @State private var isHoveringProgress = false
    @State private var isDraggingProgress = false
    @State private var dragProgress: Double?
    @State private var isDraggingHUD = false

    private var topEarRadius: CGFloat {
        10
    }

    private var bottomCornerRadius: CGFloat {
        switch viewModel.mode {
        case .idle, .compactMusic: return 11
        case .expandedMusic: return 24
        case .agentAlert: return 20
        case .hud: return 18
        }
    }

    private var hasBorderHighlight: Bool {
        switch viewModel.mode {
        case .expandedMusic, .agentAlert, .hud: return true
        case .idle, .compactMusic: return false
        }
    }

    var body: some View {
        let pillSize = viewModel.currentPillSize
        let totalWidth = pillSize.width + topEarRadius * 2

        ZStack(alignment: .top) {
            Color.clear

            ZStack {
                // Pure black notch shell (no outer blur shadow -> zero transparent-window ghosting)
                NotchShape(
                    topCornerRadius: topEarRadius,
                    bottomCornerRadius: bottomCornerRadius
                )
                .fill(Color.black)

                // Dynamic content cleanly clipped inside the morphing shell
                contentLayer
                    .padding(.horizontal, topEarRadius)
            }
            .frame(width: totalWidth, height: pillSize.height)
            .clipShape(
                NotchShape(
                    topCornerRadius: topEarRadius,
                    bottomCornerRadius: bottomCornerRadius
                )
            )
            .overlay(
                NotchShape(
                    topCornerRadius: topEarRadius,
                    bottomCornerRadius: bottomCornerRadius
                )
                .stroke(
                    Color.white.opacity(hasBorderHighlight ? 0.10 : 0.0),
                    lineWidth: 0.5
                )
            )
            .contentShape(Rectangle())
            .onTapGesture {
                handleTap()
            }
            .contextMenu {
                Button(media.track.appName.isEmpty ? "打开播放应用" : "打开 \(media.track.appName)") {
                    media.openPlayingApp()
                }
                Button("打开 Ghostty") {
                    AgentBridge.focusGhostty()
                }
                Divider()
                Button("测试 Claude 完成提醒") {
                    viewModel.triggerTestAlert(agent: .claude)
                }
                Button("测试 Codex 完成提醒") {
                    viewModel.triggerTestAlert(agent: .codex)
                }
                Button("测试 Grok Build 完成提醒") {
                    viewModel.triggerTestAlert(agent: .grok)
                }
                Button("测试 Antigravity 完成提醒") {
                    viewModel.triggerTestAlert(agent: .antigravity)
                }
                Divider()
                if mediaKeys.isActive {
                    Button("Spotify 键盘切歌修复：已启用") {}
                        .disabled(true)
                } else {
                    Button("开启 Spotify 键盘切歌修复（需辅助功能权限）") {
                        mediaKeys.openAccessibilitySettings()
                    }
                }
                Button(viewModel.soundEnabled ? "提示音：开（点击关闭）" : "提示音：关（点击开启）") {
                    viewModel.soundEnabled.toggle()
                }
                Divider()
                Button("退出 NotchPulse") {
                    NSApp.terminate(nil)
                }
            }
        }
        .frame(width: viewModel.canvasWidth, height: viewModel.canvasHeight, alignment: .top)
    }

    @ViewBuilder
    private var contentLayer: some View {
        switch viewModel.mode {
        case .idle:
            Color.clear

        case .compactMusic:
            compactMusicView
                .transition(
                    .asymmetric(
                        insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.06)),
                        removal: .opacity.animation(.easeIn(duration: 0.08))
                    )
                )

        case .expandedMusic:
            expandedMusicView
                .transition(
                    .asymmetric(
                        insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.06)),
                        removal: .opacity.animation(.easeIn(duration: 0.08))
                    )
                )

        case .agentAlert:
            if let alert = viewModel.currentAlert {
                agentAlertView(alert)
                    .transition(
                        .asymmetric(
                            insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.05)),
                            removal: .opacity.animation(.easeIn(duration: 0.08))
                        )
                    )
            }

        case .hud(let kind):
            systemHUDView(kind: kind)
                .transition(
                    .asymmetric(
                        insertion: .opacity.animation(.easeOut(duration: 0.14).delay(0.03)),
                        removal: .opacity.animation(.easeIn(duration: 0.08))
                    )
                )
        }
    }

    // MARK: - Compact Spotify Pill (Left Cover + Hardware Notch + Right Audio Bars)
    private var compactMusicView: some View {
        HStack(spacing: 0) {
            // Left wing: Spotify album cover
            HStack {
                albumArtworkView(size: 22, radius: 5.5)
            }
            .frame(width: 48, height: viewModel.notchHeight)

            // Center spacer matching the physical camera notch
            Spacer()
                .frame(width: viewModel.notchWidth)

            // Right wing: Animated audio waveform bars
            HStack {
                AudioWaveformView(
                    isPlaying: media.track.isPlaying,
                    color: media.accentColor,
                    barCount: 4,
                    maxHeight: 15,
                    barWidth: 2.6,
                    spacing: 2.3
                )
            }
            .frame(width: 48, height: viewModel.notchHeight)
        }
    }

    // MARK: - Expanded Universal Media Player
    private var expandedMusicView: some View {
        VStack(spacing: 12) {
            // Top safe space under physical notch
            Spacer().frame(height: max(18, viewModel.notchHeight - 10))

            HStack(spacing: 13) {
                albumArtworkView(size: 56, radius: 12)
                    .onTapGesture { media.openPlayingApp() }

                VStack(alignment: .leading, spacing: 3) {
                    Text(media.track.title.isEmpty ? "Now Playing" : media.track.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    if !media.track.displaySubtitle.isEmpty {
                        Text(media.track.displaySubtitle)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundColor(.white.opacity(0.65))
                            .lineLimit(1)
                    }
                }
                .id(media.trackGeneration)
                .transition(trackTextTransition)
                .clipped()

                Spacer(minLength: 8)

                AudioWaveformView(
                    isPlaying: media.track.isPlaying,
                    color: media.accentColor,
                    barCount: 4,
                    maxHeight: 16,
                    barWidth: 2.8,
                    spacing: 2.4
                )
            }

            // Progress bar
            progressBarView

            // Transport controls
            HStack(spacing: 32) {
                controlButton(systemName: "backward.fill", size: 15) {
                    media.previousTrack()
                }
                controlButton(
                    systemName: media.track.isPlaying ? "pause.fill" : "play.fill",
                    size: 20
                ) {
                    media.togglePlayPause()
                }
                controlButton(systemName: "forward.fill", size: 15) {
                    media.nextTrack()
                }
            }
            .padding(.bottom, 2)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
    }

    private var progressBarView: some View {
        let duration = max(media.track.duration, 1)
        let displayedProgress = dragProgress ?? min(max(media.track.position / duration, 0), 1)
        let displayedSeconds = displayedProgress * duration
        let barHeight: CGFloat = isDraggingProgress ? 7.5 : (isHoveringProgress ? 5.8 : 4.0)
        let showThumb = isHoveringProgress || isDraggingProgress

        return HStack(spacing: 8) {
            Text(formatTime(displayedSeconds))
                .font(.system(size: 10, weight: isDraggingProgress ? .semibold : .medium).monospacedDigit())
                .foregroundColor(isDraggingProgress ? .white : .white.opacity(0.5))
                .frame(width: 32, alignment: .trailing)
                .scaleEffect(isDraggingProgress ? 1.05 : 1.0)
                .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isDraggingProgress)

            GeometryReader { geo in
                let totalW = max(geo.size.width, 1)
                let fillW = max(barHeight, totalW * CGFloat(displayedProgress))

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(isDraggingProgress ? 0.24 : 0.16))
                        .frame(height: barHeight)

                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    media.accentColor.opacity(isDraggingProgress ? 1.0 : 0.85),
                                    isDraggingProgress ? Color.white.opacity(0.95) : media.accentColor
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: fillW, height: barHeight)

                    // Sleek tactile thumb dot that pops in smoothly on hover / scrub
                    Circle()
                        .fill(Color.white)
                        .frame(width: isDraggingProgress ? 11.5 : 9.5, height: isDraggingProgress ? 11.5 : 9.5)
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                        .scaleEffect(showThumb ? 1.0 : 0.2)
                        .opacity(showThumb ? 1.0 : 0.0)
                        .offset(x: min(max(fillW - (isDraggingProgress ? 5.75 : 4.75), 0), max(totalW - 11.5, 0)))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onHover { hovering in
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                        isHoveringProgress = hovering
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let ratio = min(max(value.location.x / totalW, 0), 1)
                            if !isDraggingProgress {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                                    isDraggingProgress = true
                                }
                                viewModel.setScrubbing(true)
                            }
                            withAnimation(.interactiveSpring(response: 0.12, dampingFraction: 0.88)) {
                                dragProgress = ratio
                            }
                        }
                        .onEnded { value in
                            let ratio = min(max(value.location.x / totalW, 0), 1)
                            media.seek(to: ratio * duration)
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                dragProgress = nil
                                isDraggingProgress = false
                            }
                            viewModel.setScrubbing(false)
                        }
                )
                .animation(
                    isDraggingProgress
                        ? .interactiveSpring(response: 0.12, dampingFraction: 0.88)
                        : .linear(duration: 0.12),
                    value: displayedProgress
                )
            }
            .frame(height: 16)
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isHoveringProgress)
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isDraggingProgress)

            Text(formatTime(media.track.duration))
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundColor(.white.opacity(0.5))
                .frame(width: 32, alignment: .leading)
        }
    }

    // MARK: - Claude Code / Codex / Antigravity Task Complete Alert
    private static let antigravityLogoImage: NSImage? = {
        if let resPath = Bundle.main.resourcePath {
            let p = (resPath as NSString).appendingPathComponent("antigravity-logo.png")
            if let img = NSImage(contentsOfFile: p) { return img }
        }
        if FileManager.default.fileExists(atPath: "/Applications/Antigravity.app") {
            return NSWorkspace.shared.icon(forFile: "/Applications/Antigravity.app")
        }
        return nil
    }()

    private func agentAlertView(_ alert: AgentAlertEvent) -> some View {
        let tint: Color = {
            switch alert.agent {
            case .claude: return Color(red: 0.85, green: 0.47, blue: 0.34)      // Official Claude #D97757
            case .codex: return Color(red: 0.06, green: 0.64, blue: 0.50)       // Official OpenAI #10A37F
            case .grok: return Color(red: 0.90, green: 0.92, blue: 0.96)        // Grok crisp monochrome silver-white
            case .antigravity: return Color(red: 0.35, green: 0.62, blue: 0.98) // Antigravity Sky Blue #599EFA
            case .generic: return Color.accentColor
            }
        }()

        return VStack(spacing: 0) {
            Spacer().frame(height: max(24, viewModel.notchHeight - 4))

            HStack(spacing: 12) {
                ZStack {
                    if alert.agent == .antigravity, let agyImg = Self.antigravityLogoImage {
                        Image(nsImage: agyImg)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 34, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        Circle()
                            .fill(tint.opacity(0.18))
                            .frame(width: 34, height: 34)

                        switch alert.agent {
                        case .claude:
                            ClaudeLogoShape()
                                .fill(tint)
                                .frame(width: 19, height: 19)
                        case .codex:
                            OpenAILogoShape()
                                .fill(Color.white, style: FillStyle(eoFill: true))
                                .frame(width: 19, height: 19)
                        case .grok:
                            GrokLogoShape()
                                .fill(Color.white, style: FillStyle(eoFill: true))
                                .frame(width: 19, height: 19)
                        case .antigravity, .generic:
                            Image(systemName: "terminal.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(tint)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(alert.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    if !alert.subtitle.isEmpty {
                        Text(alert.subtitle)
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundColor(.white.opacity(0.62))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                Text("打开")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(tint))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    // MARK: - Dynamic Volume & Brightness HUD
    private func systemHUDView(kind: HUDKind) -> some View {
        let isVolume = (kind == .volume)
        let isMuted = isVolume && volume.isMuted
        let level = isVolume ? (isMuted ? 0.0 : Double(volume.volume)) : Double(brightness.brightness)
        let pct = Int((level * 100.0).rounded())

        let iconName: String = {
            if isVolume {
                if isMuted || level <= 0.001 { return "speaker.slash.fill" }
                if level < 0.34 { return "speaker.wave.1.fill" }
                if level < 0.67 { return "speaker.wave.2.fill" }
                return "speaker.wave.3.fill"
            } else {
                return level < 0.45 ? "sun.min.fill" : "sun.max.fill"
            }
        }()

        let accentColor: Color = {
            if isMuted { return Color(red: 0.94, green: 0.38, blue: 0.36) }
            if !isVolume { return Color(red: 1.0, green: 0.86, blue: 0.44) } // Warm sun gold
            return .white
        }()

        return VStack(spacing: 0) {
            Spacer().frame(height: max(28, viewModel.notchHeight - 6))

            HStack(spacing: 12) {
                Image(systemName: iconName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(accentColor)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 22, alignment: .center)

                GeometryReader { geo in
                    let hudBarH: CGFloat = isDraggingHUD ? 8.5 : 6.0
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(isDraggingHUD ? 0.24 : 0.18))
                            .frame(height: hudBarH)

                        Capsule()
                            .fill(accentColor)
                            .frame(width: max(level > 0 ? hudBarH : 0, geo.size.width * CGFloat(level)), height: hudBarH)
                            .animation(
                                isDraggingHUD
                                    ? .interactiveSpring(response: 0.12, dampingFraction: 0.88)
                                    : .spring(response: 0.22, dampingFraction: 0.82),
                                value: level
                            )
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if !isDraggingHUD {
                                    withAnimation(.spring(response: 0.22, dampingFraction: 0.78)) {
                                        isDraggingHUD = true
                                    }
                                    viewModel.setScrubbing(true)
                                }
                                let ratio = Float(min(max(value.location.x / max(geo.size.width, 1), 0), 1))
                                if isVolume {
                                    volume.setVolume(ratio)
                                    viewModel.presentHUD(.volume)
                                } else {
                                    brightness.setBrightness(ratio)
                                    viewModel.presentHUD(.brightness)
                                }
                            }
                            .onEnded { _ in
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                                    isDraggingHUD = false
                                }
                                viewModel.setScrubbing(false)
                            }
                    )
                    .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isDraggingHUD)
                }
                .frame(height: 18)

                Text(isMuted ? "Mute" : "\(pct)%")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundColor(isMuted ? accentColor : .white.opacity(0.75))
                    .frame(width: 34, alignment: .trailing)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
        }
    }

    private var trackTextTransition: AnyTransition {
        let isNext = (media.lastChangeDirection == .next)
        let inOffset: CGFloat = isNext ? 14 : -14
        let outOffset: CGFloat = isNext ? -10 : 10
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(x: inOffset)),
            removal: .opacity.combined(with: .offset(x: outOffset))
        )
    }

    // MARK: - Helpers
    @ViewBuilder
    private func albumArtworkView(size: CGFloat, radius: CGFloat) -> some View {
        ZStack {
            if let nsImage = media.artwork {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .id(media.artworkGeneration)
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.90)),
                            removal: .opacity
                        )
                    )
            } else {
                ZStack {
                    Color.white.opacity(0.12)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.45, weight: .semibold))
                        .foregroundColor(media.accentColor)
                }
                .frame(width: size, height: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    private func controlButton(systemName: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundColor(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 34, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(TactileButtonStyle())
    }

    private func handleTap() {
        switch viewModel.mode {
        case .agentAlert:
            viewModel.dismissAlertAndFocusTarget()
        case .compactMusic:
            withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
                viewModel.mode = .expandedMusic
            }
        case .hud:
            if media.track.hasTrack {
                viewModel.openMusicFromHUD()
            }
        case .idle, .expandedMusic:
            break
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }
}

private struct TactileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.82 : 1.0)
            .opacity(configuration.isPressed ? 0.75 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
