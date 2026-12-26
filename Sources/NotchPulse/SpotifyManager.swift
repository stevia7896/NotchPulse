import AppKit
import Combine
import CoreImage
import SwiftUI

struct SpotifyTrack: Equatable {
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var duration: Double = 0
    var position: Double = 0
    var artworkURL: String = ""
    var isPlaying: Bool = false
    var isRunning: Bool = false

    var hasTrack: Bool {
        isRunning && !title.isEmpty
    }
}

final class SpotifyManager: ObservableObject {
    @Published var track = SpotifyTrack()
    @Published var artwork: NSImage?
    @Published var accentColor: Color = Color(red: 0.11, green: 0.73, blue: 0.33) // Spotify green fallback

    private let scriptQueue = DispatchQueue(label: "com.notchpulse.spotify", qos: .userInitiated)
    private var lastArtworkURL: String = ""
    private var positionTimer: Timer?
    private var pollTimer: Timer?
    private var optimisticLockUntil: Date = .distantPast
    private var optimisticIsPlaying: Bool = false

    init() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handlePlaybackChanged(_:)),
            name: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil
        )

        refreshState()

        // Smooth 0.5s progress bar interpolation only when playing
        positionTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.track.isPlaying && self.track.duration > 0 {
                let next = min(self.track.position + 0.5, self.track.duration)
                if next != self.track.position {
                    self.track.position = next
                }
            }
        }

        // Gentle 4s sync to catch Spotify quit or external seek
        pollTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            self?.refreshState()
        }
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
        positionTimer?.invalidate()
        pollTimer?.invalidate()
    }

    @objc private func handlePlaybackChanged(_ notification: Notification) {
        if let info = notification.userInfo {
            let state = (info["Player State"] as? String) ?? ""
            let isPlaying = (state == "Playing")
            let name = (info["Name"] as? String) ?? ""
            let artist = (info["Artist"] as? String) ?? ""
            let album = (info["Album"] as? String) ?? ""
            let durationMs = (info["Duration"] as? Double) ?? 0

            DispatchQueue.main.async {
                let locked = Date() < self.optimisticLockUntil
                if state == "Stopped" {
                    if !locked { self.track.isPlaying = false }
                } else {
                    self.track.isRunning = true
                    if !locked || isPlaying == self.optimisticIsPlaying {
                        self.track.isPlaying = isPlaying
                        if locked && isPlaying == self.optimisticIsPlaying {
                            self.optimisticLockUntil = .distantPast
                        }
                    }
                    if !name.isEmpty { self.track.title = name }
                    if !artist.isEmpty { self.track.artist = artist }
                    if !album.isEmpty { self.track.album = album }
                    if durationMs > 0 { self.track.duration = durationMs / 1000.0 }
                }
            }
        }
        // Fetch artwork URL & exact player position asynchronously
        refreshState()
    }

    func refreshState() {
        scriptQueue.async { [weak self] in
            guard let self else { return }
            let running = NSWorkspace.shared.runningApplications.contains {
                $0.bundleIdentifier == "com.spotify.client"
            }
            guard running else {
                DispatchQueue.main.async {
                    if self.track.isRunning || self.track.isPlaying {
                        self.track = SpotifyTrack()
                        self.artwork = nil
                        self.lastArtworkURL = ""
                    }
                }
                return
            }

            let source = """
            tell application "Spotify"
                if it is running then
                    set pState to player state as string
                    set tName to name of current track
                    set tArtist to artist of current track
                    set tAlbum to album of current track
                    set tDur to duration of current track
                    set tPos to player position
                    set tArt to artwork url of current track
                    return pState & "|||" & tName & "|||" & tArtist & "|||" & tAlbum & "|||" & (tDur as string) & "|||" & (tPos as string) & "|||" & tArt
                end if
            end tell
            """

            var error: NSDictionary?
            guard let script = NSAppleScript(source: source),
                  let output = script.executeAndReturnError(&error).stringValue else {
                return
            }

            let parts = output.components(separatedBy: "|||")
            guard parts.count >= 7 else { return }

            let isPlaying = (parts[0] == "playing")
            let title = parts[1]
            let artist = parts[2]
            let album = parts[3]
            let durationSec = (Double(parts[4].replacingOccurrences(of: ",", with: ".")) ?? 0) / 1000.0
            let positionSec = Double(parts[5].replacingOccurrences(of: ",", with: ".")) ?? 0
            let artURL = parts[6]

            DispatchQueue.main.async {
                let locked = Date() < self.optimisticLockUntil
                let resolvedPlaying = locked ? self.optimisticIsPlaying : isPlaying
                if locked && isPlaying == self.optimisticIsPlaying {
                    self.optimisticLockUntil = .distantPast
                }
                self.track = SpotifyTrack(
                    title: title,
                    artist: artist,
                    album: album,
                    duration: durationSec,
                    position: positionSec,
                    artworkURL: artURL,
                    isPlaying: resolvedPlaying,
                    isRunning: true
                )
            }

            if !artURL.isEmpty && artURL != self.lastArtworkURL {
                self.lastArtworkURL = artURL
                self.loadArtwork(from: artURL)
            }
        }
    }

    private func loadArtwork(from urlString: String) {
        guard let url = URL(string: urlString) else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self, let data, let image = NSImage(data: data) else { return }
            let dominant = Self.extractVibrantColor(from: image) ?? Color(red: 0.11, green: 0.73, blue: 0.33)
            DispatchQueue.main.async {
                withAnimation(.easeInOut(duration: 0.35)) {
                    self.artwork = image
                    self.accentColor = dominant
                }
            }
        }.resume()
    }

    func togglePlayPause() {
        let nextPlaying = !track.isPlaying
        optimisticIsPlaying = nextPlaying
        optimisticLockUntil = Date().addingTimeInterval(0.9)
        track.isPlaying = nextPlaying
        runSpotifyCommand("playpause", shouldRefresh: false)
    }

    func nextTrack() {
        runSpotifyCommand("next track", shouldRefresh: true)
    }

    func previousTrack() {
        runSpotifyCommand("previous track", shouldRefresh: true)
    }

    func seek(to seconds: Double) {
        track.position = seconds
        runSpotifyCommand("set player position to \(seconds)", shouldRefresh: false)
    }

    func openSpotify() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private func runSpotifyCommand(_ cmd: String, shouldRefresh: Bool = true) {
        scriptQueue.async { [weak self] in
            let src = "tell application \"Spotify\" to \(cmd)"
            var err: NSDictionary?
            NSAppleScript(source: src)?.executeAndReturnError(&err)
            if shouldRefresh {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    self?.refreshState()
                }
            }
        }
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

        var r = CGFloat(pixel[0]) / 255.0
        var g = CGFloat(pixel[1]) / 255.0
        var b = CGFloat(pixel[2]) / 255.0

        // Boost saturation & brightness so it looks vibrant against pure black notch
        let nsColor = NSColor(red: r, green: g, blue: b, alpha: 1.0)
            .usingColorSpace(.sRGB) ?? .systemGreen
        var h: CGFloat = 0, s: CGFloat = 0, br: CGFloat = 0, a: CGFloat = 0
        nsColor.getHue(&h, saturation: &s, brightness: &br, alpha: &a)

        let boostedSat = max(s, 0.55)
        let boostedBri = max(br, 0.78)
        let finalColor = NSColor(hue: h, saturation: boostedSat, brightness: boostedBri, alpha: 1.0)
        r = finalColor.redComponent
        g = finalColor.greenComponent
        b = finalColor.blueComponent
        return Color(red: r, green: g, blue: b)
    }
}
