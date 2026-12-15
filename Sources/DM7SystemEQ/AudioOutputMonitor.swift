import CoreAudio
import Foundation

final class AudioOutputMonitor {
    private let selectors: [AudioObjectPropertySelector] = [
        kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices
    ]
    private let listener: AudioObjectPropertyListenerBlock

    init(onChange: @escaping () -> Void) {
        listener = { _, _ in onChange() }
        for selector in selectors {
            var address = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, .main, listener
            )
        }
    }

    deinit {
        for selector in selectors {
            var address = Self.address(selector)
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, .main, listener
            )
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }
}
