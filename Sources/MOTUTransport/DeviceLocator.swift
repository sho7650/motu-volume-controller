import CoreAudio
import Foundation

/// Core Audio から UltraLite-mk5 を探し、プロキシの URL に使うシリアル番号を求める（読み取りだけ）。
public enum DeviceLocator {
    public struct Device: Sendable {
        public let id: AudioObjectID
        public let name: String
        public let uid: String

        /// デバイス UID の末尾（例: `...:ul5xxxxxxx`）から推定したシリアル番号。
        public var serial: String? {
            guard let suffix = uid.split(separator: ":").last, suffix.count == 10,
                  suffix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
            else { return nil }
            return suffix.uppercased()
        }
    }

    public static func findUltraLite() -> Device? {
        for id in deviceIDs() {
            let name = stringProperty(id, kAudioObjectPropertyName) ?? ""
            guard name.localizedCaseInsensitiveContains("UltraLite") else { continue }
            return Device(id: id, name: name, uid: stringProperty(id, kAudioDevicePropertyDeviceUID) ?? "")
        }
        return nil
    }

    /// プロキシの URL（シリアルのパスつき。パスなしは 404）。
    public static func proxyURL(serial: String, base: URL = URL(string: "ws://127.0.0.1:1281")!) -> URL {
        base.appendingPathComponent(serial)
    }

    private static func deviceIDs() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func stringProperty(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
