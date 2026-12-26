import CoreAudio
import Foundation

extension AudioRoute {
    /// The system's default output device.
    static var current: AudioRoute {
        let device: AudioDeviceID = read(kAudioHardwarePropertyDefaultOutputDevice, of: AudioObjectID(kAudioObjectSystemObject), or: 0)
        let transport: UInt32 = read(kAudioDevicePropertyTransportType, of: device, or: 0)
        let name = (read(kAudioObjectPropertyName, of: device, or: nil) as Unmanaged<CFString>?)?.takeRetainedValue() as String?
        let lowered = name?.lowercased() ?? ""
        let symbol: String
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            return AudioRoute(name: nil, symbol: "airplay.audio")
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            symbol = if lowered.contains("airpods max") { "airpods.max" }
                else if lowered.contains("airpods pro") { "airpods.pro" }
                else if lowered.contains("airpods") { "airpods" }
                else if lowered.contains("beats") { "beats.headphones" }
                else { "headphones" }
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            symbol = "tv"
        default:
            symbol = "hifispeaker"
        }
        return AudioRoute(name: name, symbol: symbol)
    }

    /// Calls `handler` each time the default output device changes.
    static func onChange(_ handler: @escaping @MainActor () -> Void) {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { _, _ in
            MainActor.assumeIsolated { handler() }
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, of object: AudioObjectID, or fallback: T) -> T {
        var address = address(selector)
        var value = fallback
        var size = UInt32(MemoryLayout<T>.size)
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        return value
    }
}
