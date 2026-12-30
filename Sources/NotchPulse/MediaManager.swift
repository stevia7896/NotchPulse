import AppKit
import Combine
import CoreImage
import SwiftUI

struct MediaTrack: Equatable {
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var duration: Double = 0
    var position: Double = 0
    var isPlaying: Bool = false
    var bundleId: String = ""
    var appName: String = ""

    var hasTrack: Bool {
        !title.isEmpty
    }

    var displaySubtitle: String {
        if !artist.isEmpty { return artist }
        if !album.isEmpty { return album }
        if !appName.isEmpty { return appName }
        return ""
    }
}

enum TrackChangeDirection {
    case next
    case previous
}

final class MediaManager: ObservableObject {
    @Published var track = MediaTrack()
    @Published var artwork: NSImage?
    @Published var accentColor: Color = Color(red: 0.90, green: 0.28, blue: 0.31)
    @Published var trackGeneration: Int = 0
    @Published var artworkGeneration: Int = 0
    @Published var lastChangeDirection: TrackChangeDirection = .next

    var onTrackChanged: (() -> Void)?

    private var helperProcess: Process?
    private var stdinPipe: Pipe?
    private var stdoutPipe: Pipe?
    private var lineBuffer = Data()
    private var positionTimer: Timer?
    private var optimisticLockUntil: Date = .distantPast
    private var optimisticIsPlaying: Bool = false
    private var seekLockUntil: Date = .distantPast
    private var optimisticSeekPosition: Double = 0
    private var lastBundleIdForFallbackIcon: String = ""
    private var fallbackIconTask: DispatchWorkItem?
    private var emptyTrackTask: DispatchWorkItem?
    private var isStopping = false
    private let spotifyScriptQueue = DispatchQueue(label: "com.notchpulse.spotify.control", qos: .userInitiated)
    var isScrubbing: Bool = false

    init() {
        startBridge()

        // Smooth 0.1s progress interpolation while playing (paused during manual scrubbing)
        positionTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.track.isPlaying && !self.isScrubbing && self.track.duration > 0 {
                let next = min(self.track.position + 0.1, self.track.duration)
                if next != self.track.position {
                    self.track.position = next
                }
            }
        }
    }

    deinit {
        stopBridge()
        positionTimer?.invalidate()
    }

    func stopBridge() {
        isStopping = true
        stdinPipe?.fileHandleForWriting.closeFile()
        helperProcess?.terminate()
        helperProcess = nil
    }

    private func startBridge() {
        guard !isStopping else { return }
        guard let dylibPath = locateBridgeDylib() else {
            return
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        proc.arguments = [
            "-MDynaLoader",
            "-e",
            "my $lib = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error(); my $sym = DynaLoader::dl_find_symbol($lib, 'run_media_bridge') or die 'no sym'; DynaLoader::dl_install_xsub('main::run_media_bridge', $sym); run_media_bridge();",
            dylibPath
        ]

        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self?.consumeStdoutData(data)
        }

        proc.terminationHandler = { [weak self] _ in
            guard let self, !self.isStopping else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                self.startBridge()
            }
        }

        do {
            try proc.run()
            self.helperProcess = proc
            self.stdinPipe = inPipe
            self.stdoutPipe = outPipe
        } catch {
            // Ignore launch failure
        }
    }

    private func locateBridgeDylib() -> String? {
        if let resPath = Bundle.main.resourcePath {
            let candidate = (resPath as NSString).appendingPathComponent("libMediaBridge.dylib")
            if FileManager.default.fileExists(atPath: candidate) {
                return candidate
            }
        }
        let fallback = "/Applications/NotchPulse.app/Contents/Resources/libMediaBridge.dylib"
        if FileManager.default.fileExists(atPath: fallback) {
            return fallback
        }
        return nil
    }

    private func consumeStdoutData(_ data: Data) {
        lineBuffer.append(data)
        while let newlineRange = lineBuffer.firstRange(of: Data([0x0A])) {
            let lineData = lineBuffer.subdata(in: 0..<newlineRange.lowerBound)
            lineBuffer.removeSubrange(0..<newlineRange.upperBound)
            if !lineData.isEmpty {
                parseSnapshotLine(lineData)
            }
        }
    }

    private func parseSnapshotLine(_ data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

        let title = (obj["title"] as? String) ?? ""
        let artist = (obj["artist"] as? String) ?? ""
        let album = (obj["album"] as? String) ?? ""
        let duration = (obj["duration"] as? Double) ?? 0
        let elapsed = (obj["elapsedTime"] as? Double) ?? 0
        let isPlaying = (obj["isPlaying"] as? Bool) ?? false
        let bundleId = (obj["bundleId"] as? String) ?? ""
        let appName = (obj["appName"] as? String) ?? ""
        let artworkBase64 = obj["artworkBase64"] as? String
        let artworkCleared = (obj["artworkCleared"] as? Bool) ?? false

        var decodedArt: NSImage?
        var extractedColor: Color?
        if let b64 = artworkBase64, let imgData = Data(base64Encoded: b64), let img = NSImage(data: imgData) {
            decodedArt = img
            extractedColor = Self.extractVibrantColor(from: img)
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }

            // Guard against brief empty-title glitches when skipping tracks in Spotify/Music/browsers
            if title.isEmpty {
                self.fallbackIconTask?.cancel()
                self.emptyTrackTask?.cancel()
                let clearTask = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.track = MediaTrack()
                    self.artwork = nil
                    self.lastBundleIdForFallbackIcon = ""
                }
                self.emptyTrackTask = clearTask
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: clearTask)
                return
            }

            self.emptyTrackTask?.cancel()

            let locked = Date() < self.optimisticLockUntil
            let resolvedPlaying = locked ? self.optimisticIsPlaying : isPlaying
            if locked && isPlaying == self.optimisticIsPlaying {
                self.optimisticLockUntil = .distantPast
            }

            let previousTitle = self.track.title
            let previousBundle = self.track.bundleId
            let isTrackChange = !previousTitle.isEmpty && (title != previousTitle || bundleId != previousBundle)

            let seekLocked = !isTrackChange && (self.isScrubbing || Date() < self.seekLockUntil)
            let resolvedPosition: Double
            if seekLocked {
                // Release early once MediaRemote confirms the seek target
                if !self.isScrubbing && abs(elapsed - self.optimisticSeekPosition) < 1.5 {
                    self.seekLockUntil = .distantPast
                    resolvedPosition = elapsed
                } else {
                    resolvedPosition = self.isScrubbing ? self.track.position : self.optimisticSeekPosition
                }
            } else {
                resolvedPosition = elapsed
            }

            let nextTrack = MediaTrack(
                title: title,
                artist: artist,
                album: album,
                duration: duration,
                position: resolvedPosition,
                isPlaying: resolvedPlaying,
                bundleId: bundleId,
                appName: appName
            )

            if isTrackChange {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                    self.track = nextTrack
                    self.trackGeneration += 1
                }
                self.onTrackChanged?()
            } else {
                self.track = nextTrack
            }

            if let img = decodedArt {
                self.fallbackIconTask?.cancel()
                self.lastBundleIdForFallbackIcon = ""
                withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                    self.artwork = img
                    self.artworkGeneration += 1
                    if let c = extractedColor {
                        self.accentColor = c
                    }
                }
            } else if artworkCleared {
                // Delay app-icon fallback by 0.85s so Spotify/Apple Music/browsers have time
                // to deliver the new track's real artwork without flashing the app icon.
                self.fallbackIconTask?.cancel()
                let targetBundle = bundleId
                let task = DispatchWorkItem { [weak self] in
                    guard let self,
                          self.track.bundleId == targetBundle,
                          !targetBundle.isEmpty,
                          targetBundle != self.lastBundleIdForFallbackIcon,
                          let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: targetBundle) else { return }
                    self.lastBundleIdForFallbackIcon = targetBundle
                    let icon = NSWorkspace.shared.icon(forFile: appURL.path)
                    let c = Self.extractVibrantColor(from: icon) ?? Color.white
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                        self.artwork = icon
                        self.artworkGeneration += 1
                        self.accentColor = c
                    }
                }
                self.fallbackIconTask = task
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.85, execute: task)
            }
        }
    }

    func togglePlayPause() {
        let nextPlaying = !track.isPlaying
        optimisticIsPlaying = nextPlaying
        optimisticLockUntil = Date().addingTimeInterval(0.9)
        track.isPlaying = nextPlaying
        sendCommand("playpause")
    }

    func skipSpotifyViaAppleScript(_ direction: TrackChangeDirection) {
        let cmd = (direction == .next) ? "next track" : "previous track"
        DispatchQueue.main.async { [weak self] in
            self?.lastChangeDirection = direction
        }
        spotifyScriptQueue.async {
            let src = "tell application \"Spotify\" to \(cmd)"
            var err: NSDictionary?
            NSAppleScript(source: src)?.executeAndReturnError(&err)
        }
    }

    func nextTrack() {
        if track.bundleId == "com.spotify.client" {
            skipSpotifyViaAppleScript(.next)
            return
        }
        lastChangeDirection = .next
        sendCommand("next")
    }

    func previousTrack() {
        if track.bundleId == "com.spotify.client" {
            skipSpotifyViaAppleScript(.previous)
            return
        }
        lastChangeDirection = .previous
        sendCommand("prev")
    }

    func seek(to seconds: Double) {
        let clamped = min(max(seconds, 0), max(track.duration, 0))
        optimisticSeekPosition = clamped
        seekLockUntil = Date().addingTimeInterval(0.85)
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            track.position = clamped
        }
        sendCommand("seek \(clamped)")
    }

    func openPlayingApp() {
        if !track.bundleId.isEmpty,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: track.bundleId) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return
        }
        // Fallback to Spotify or Music
        for bid in ["com.spotify.client", "com.apple.Music"] {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                return
            }
        }
    }

    private func sendCommand(_ cmd: String) {
        guard let data = (cmd + "\n").data(using: .utf8) else { return }
        stdinPipe?.fileHandleForWriting.write(data)
    }

    private static func extractVibrantColor(from image: NSImage) -> Color? {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let ciImage = CIImage(bitmapImageRep: bitmap) else { return nil }

        let extent = ciImage.extent
        let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: ciImage,
            kCIInputExtentKey: CIVector(cgRect: extent)
        ])
        guard let outputImage = filter?.outputImage else { return nil }

        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CIContext(options: [.workingColorSpace: kCFNull as Any])
        context.render(
            outputImage,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: nil
        )

        let r = CGFloat(pixel[0]) / 255.0
        let g = CGFloat(pixel[1]) / 255.0
        let b = CGFloat(pixel[2]) / 255.0

        let nsColor = NSColor(red: r, green: g, blue: b, alpha: 1.0)
            .usingColorSpace(.sRGB) ?? .systemPink
        var h: CGFloat = 0, s: CGFloat = 0, br: CGFloat = 0, a: CGFloat = 0
        nsColor.getHue(&h, saturation: &s, brightness: &br, alpha: &a)

        let boostedSat = max(s, 0.55)
        let boostedBri = max(br, 0.78)
        let finalColor = NSColor(hue: h, saturation: boostedSat, brightness: boostedBri, alpha: 1.0)
        return Color(red: finalColor.redComponent, green: finalColor.greenComponent, blue: finalColor.blueComponent)
    }
}
