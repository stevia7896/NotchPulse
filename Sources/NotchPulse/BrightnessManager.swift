import CoreGraphics
import Foundation

final class BrightnessManager: ObservableObject {
    @Published var brightness: Float = 0.5

    var onBrightnessChanged: ((Float) -> Void)?

    private typealias GetBrightnessFunc = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFunc = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private var getBrightnessFn: GetBrightnessFunc?
    private var setBrightnessFn: SetBrightnessFunc?
    private var pollTimer: Timer?
    private var isSettingLocally = false

    init() {
        if let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY) {
            if let sym = dlsym(handle, "DisplayServicesGetBrightness") {
                getBrightnessFn = unsafeBitCast(sym, to: GetBrightnessFunc.self)
            }
            if let sym = dlsym(handle, "DisplayServicesSetBrightness") {
                setBrightnessFn = unsafeBitCast(sym, to: SetBrightnessFunc.self)
            }
        }

        if let initial = readBrightness() {
            brightness = initial
        }

        // Ultra-lightweight 120ms check (DisplayServicesGetBrightness takes <0.02ms, ~0% CPU, zero permissions)
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            self?.checkBrightness()
        }
    }

    deinit {
        pollTimer?.invalidate()
    }

    private func readBrightness() -> Float? {
        guard let fn = getBrightnessFn else { return nil }
        var value: Float = 0
        let status = fn(CGMainDisplayID(), &value)
        guard status == 0 else { return nil }
        return min(max(value, 0), 1)
    }

    private func checkBrightness() {
        guard !isSettingLocally, let current = readBrightness() else { return }
        let delta = abs(current - brightness)
        // Always update baseline each tick so slow ambient auto-brightness ramps never accumulate.
        // Standard macOS F1/F2 step is 1/16 (0.0625); 0.025 catches user key/slider changes while ignoring auto-brightness.
        brightness = current
        if delta >= 0.025 {
            onBrightnessChanged?(current)
        }
    }

    func setBrightness(_ newValue: Float) {
        let clamped = min(max(newValue, 0.01), 1.0)
        isSettingLocally = true
        brightness = clamped
        _ = setBrightnessFn?(CGMainDisplayID(), clamped)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.isSettingLocally = false
        }
    }
}
