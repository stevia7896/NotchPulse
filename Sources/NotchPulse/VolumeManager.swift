import AudioToolbox
import CoreAudio
import Foundation

final class VolumeManager: ObservableObject {
    @Published var volume: Float = 0.5
    @Published var isMuted: Bool = false

    var onVolumeChanged: ((Float, Bool) -> Void)?

    private var currentDeviceID: AudioDeviceID = kAudioObjectUnknown
    private let queue = DispatchQueue(label: "com.notchpulse.volume", qos: .userInteractive)
    private var defaultDeviceListenerBlock: AudioObjectPropertyListenerBlock?
    private var volumeListenerBlock: AudioObjectPropertyListenerBlock?
    private var muteListenerBlock: AudioObjectPropertyListenerBlock?
    private var hasInitialized = false

    init() {
        setupDefaultDeviceListener()
        attachToDefaultOutputDevice()
        hasInitialized = true
    }

    deinit {
        detachFromCurrentDevice()
        if let block = defaultDeviceListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, queue, block)
        }
    }

    private func setupDefaultDeviceListener() {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.attachToDefaultOutputDevice()
        }
        defaultDeviceListenerBlock = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, queue, block)
    }

    private func getDefaultOutputDevice() -> AudioDeviceID {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID)
        return status == noErr ? deviceID : kAudioObjectUnknown
    }

    private func attachToDefaultOutputDevice() {
        detachFromCurrentDevice()
        let dev = getDefaultOutputDevice()
        guard dev != kAudioObjectUnknown else { return }
        currentDeviceID = dev

        let (v, m) = readVolumeAndMute(device: dev)
        DispatchQueue.main.async {
            self.volume = v
            self.isMuted = m
        }

        // Listen for VirtualMainVolume changes
        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let volBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.handleAudioChange()
        }
        volumeListenerBlock = volBlock
        if AudioObjectHasProperty(dev, &volAddr) {
            AudioObjectAddPropertyListenerBlock(dev, &volAddr, queue, volBlock)
        }

        // Also listen for channel 1 & 2 volume scalar as fallback for devices without VirtualMainVolume
        for ch: UInt32 in [0, 1] {
            var chAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectHasProperty(dev, &chAddr) {
                AudioObjectAddPropertyListenerBlock(dev, &chAddr, queue, volBlock)
            }
        }

        // Listen for Mute changes
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let muteBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.handleAudioChange()
        }
        muteListenerBlock = muteBlock
        if AudioObjectHasProperty(dev, &muteAddr) {
            AudioObjectAddPropertyListenerBlock(dev, &muteAddr, queue, muteBlock)
        }
    }

    private func detachFromCurrentDevice() {
        guard currentDeviceID != kAudioObjectUnknown else { return }
        if let volBlock = volumeListenerBlock {
            var volAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(currentDeviceID, &volAddr, queue, volBlock)
            for ch: UInt32 in [0, 1] {
                var chAddr = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyVolumeScalar,
                    mScope: kAudioDevicePropertyScopeOutput,
                    mElement: ch
                )
                AudioObjectRemovePropertyListenerBlock(currentDeviceID, &chAddr, queue, volBlock)
            }
        }
        if let muteBlock = muteListenerBlock {
            var muteAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(currentDeviceID, &muteAddr, queue, muteBlock)
        }
        currentDeviceID = kAudioObjectUnknown
    }

    private func handleAudioChange() {
        guard currentDeviceID != kAudioObjectUnknown else { return }
        let (v, m) = readVolumeAndMute(device: currentDeviceID)
        DispatchQueue.main.async {
            let changed = abs(v - self.volume) > 0.002 || m != self.isMuted
            self.volume = v
            self.isMuted = m
            if self.hasInitialized && changed {
                self.onVolumeChanged?(v, m)
            }
        }
    }

    private func readVolumeAndMute(device: AudioDeviceID) -> (Float, Bool) {
        var vol: Float32 = volume
        var size = UInt32(MemoryLayout<Float32>.size)

        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(device, &volAddr),
           AudioObjectGetPropertyData(device, &volAddr, 0, nil, &size, &vol) == noErr {
            // ok
        } else {
            for ch: UInt32 in [0, 1] {
                var chAddr = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyVolumeScalar,
                    mScope: kAudioDevicePropertyScopeOutput,
                    mElement: ch
                )
                if AudioObjectHasProperty(device, &chAddr),
                   AudioObjectGetPropertyData(device, &chAddr, 0, nil, &size, &vol) == noErr {
                    break
                }
            }
        }

        var muted: UInt32 = 0
        var mSize = UInt32(MemoryLayout<UInt32>.size)
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var isMuted = false
        if AudioObjectHasProperty(device, &muteAddr),
           AudioObjectGetPropertyData(device, &muteAddr, 0, nil, &mSize, &muted) == noErr {
            isMuted = (muted != 0)
        }

        return (min(max(vol, 0), 1), isMuted || vol <= 0.001)
    }

    func setVolume(_ newVolume: Float) {
        let clamped = min(max(newVolume, 0), 1)
        volume = clamped
        isMuted = clamped <= 0.001

        queue.async { [weak self] in
            guard let self, self.currentDeviceID != kAudioObjectUnknown else { return }
            var v = Float32(clamped)
            let size = UInt32(MemoryLayout<Float32>.size)
            var volAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectHasProperty(self.currentDeviceID, &volAddr) {
                AudioObjectSetPropertyData(self.currentDeviceID, &volAddr, 0, nil, size, &v)
            }
            var muteVal: UInt32 = clamped <= 0.001 ? 1 : 0
            var muteAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectHasProperty(self.currentDeviceID, &muteAddr) {
                AudioObjectSetPropertyData(self.currentDeviceID, &muteAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &muteVal)
            }
        }
    }
}
