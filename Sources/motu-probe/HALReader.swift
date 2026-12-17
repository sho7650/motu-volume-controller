import CoreAudio
import Foundation
import MOTUTransport

/// Core Audio HAL から UltraLite-mk5 の出力チャンネル音量・Mute を読み取る（読み取り専用）。
struct HALReader {
    struct ChannelState: Equatable {
        let element: UInt32
        let decibels: Float32?
        let muted: Bool?
    }

    let deviceID: AudioObjectID
    let name: String
    let uid: String

    static func findUltraLite() -> HALReader? {
        DeviceLocator.findUltraLite().map { HALReader(deviceID: $0.id, name: $0.name, uid: $0.uid) }
    }

    func outputChannels() -> [ChannelState] {
        (1...outputChannelCount()).map { element in
            ChannelState(
                element: element,
                decibels: float32Property(kAudioDevicePropertyVolumeDecibels, element: element),
                muted: uint32Property(kAudioDevicePropertyMute, element: element).map { $0 != 0 }
            )
        }
    }

    private func outputChannelCount() -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + $1.mNumberChannels }
    }

    private func float32Property(_ selector: AudioObjectPropertySelector, element: UInt32) -> Float32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeOutput, mElement: element)
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private func uint32Property(_ selector: AudioObjectPropertySelector, element: UInt32) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeOutput, mElement: element)
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr ? value : nil
    }
}

enum HALCommand {
    static func run(watch: Bool) async -> Int32 {
        guard let hal = HALReader.findUltraLite() else {
            print("UltraLite-mk5 が Core Audio に見つかりません")
            return 1
        }
        print("device: \(hal.name)  uid: \(hal.uid)")
        var previous = hal.outputChannels()
        printChannels(previous)
        guard watch else { return 0 }
        print("1 秒ごとに再読み取りし、変化だけを表示します（Ctrl-C で終了）")
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            let current = hal.outputChannels()
            for (old, new) in zip(previous, current) where old != new {
                print("\(timestamp()) CH\(new.element): \(format(old)) -> \(format(new))")
            }
            previous = current
        }
        return 0
    }

    private static func printChannels(_ channels: [HALReader.ChannelState]) {
        for channel in channels {
            print("  out CH\(channel.element): \(format(channel))")
        }
    }

    private static func format(_ channel: HALReader.ChannelState) -> String {
        let db = channel.decibels.map { $0.isInfinite ? "-∞ dB" : String(format: "%.1f dB", $0) } ?? "n/a"
        let mute = channel.muted.map { $0 ? "muted" : "unmuted" } ?? "n/a"
        return "\(db), \(mute)"
    }
}

func timestamp() -> String {
    Date().formatted(.iso8601.time(includingFractionalSeconds: true))
}
