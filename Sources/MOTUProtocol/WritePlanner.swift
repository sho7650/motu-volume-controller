public enum VolumeCapError: Error, Equatable, Sendable {
    case outOfRange(Int)
}

/// 最大音量の上限。上げる操作とミュート解除は、この値を渡さないと計画できない。
public struct VolumeCap: Equatable, Sendable {
    public static let range = -99...0
    public static let `default` = VolumeCap(validated: -40)

    public let decibels: Int

    public init(decibels: Int) throws(VolumeCapError) {
        guard Self.range.contains(decibels) else { throw .outOfRange(decibels) }
        self.decibels = decibels
    }

    private init(validated decibels: Int) {
        self.decibels = decibels
    }

    /// 音量がこの上限以下（同じか小さい）か。-∞ は常に上限以下。
    public func allows(_ volume: MainVolume) -> Bool {
        switch volume {
        case .decibels(let db): db <= decibels
        case .negativeInfinity: true
        }
    }
}

/// 1 回の依頼で行う操作。音量は常に 1 dB 単位の相対操作だけで、絶対値の指定はない。
public enum VolumeCommand: String, Equatable, Sendable, CaseIterable {
    case up
    case down
    case mute
    case unmute
    case toggleMute
}

public enum PlanRefusal: Error, Equatable, Sendable {
    case alreadyMinimum
    case alreadyMaximum
    case invalidCurrent
    case noChange
    case wouldExceedCap(target: MainVolume, cap: VolumeCap)
    case volumeAboveCap(current: MainVolume, cap: VolumeCap)
}

/// 本体へ送る書き込み 1 件。イニシャライザーはモジュール内部に限定し、WritePlanner だけが作る。
public struct DeviceWriteMessage: Equatable, Sendable {
    public enum Change: Equatable, Sendable {
        case mainVolume(from: MainVolume, to: MainVolume)
        case mute(from: MuteState, to: MuteState)
    }

    public let change: Change
    public let bytes: [UInt8]

    init(change: Change, id: UInt16, value: UInt8) {
        self.change = change
        let index: UInt16 = 0
        let length: UInt16 = 1
        bytes = [
            UInt8(id >> 8), UInt8(id & 0xFF),
            UInt8(index >> 8), UInt8(index & 0xFF),
            UInt8(length >> 8), UInt8(length & 0xFF),
            value,
        ]
    }
}

/// 受信した現在値と上限から、書き込み 1 件を計画する。音量を上げる方向の判定はすべてここに集める。
public enum WritePlanner {
    public static func plan(
        _ command: VolumeCommand,
        volume: MainVolume,
        mute: MuteState,
        cap: VolumeCap
    ) -> Result<DeviceWriteMessage, PlanRefusal> {
        switch command {
        case .down: stepDown(from: volume)
        case .up: stepUp(from: volume, cap: cap)
        case .mute: setMute(.muted, current: mute, volume: volume, cap: cap)
        case .unmute: setMute(.unmuted, current: mute, volume: volume, cap: cap)
        case .toggleMute: setMute(mute == .muted ? .unmuted : .muted, current: mute, volume: volume, cap: cap)
        }
    }

    private static func stepDown(from volume: MainVolume) -> Result<DeviceWriteMessage, PlanRefusal> {
        guard let currentRaw = volume.raw else { return .failure(.invalidCurrent) }
        guard Int(currentRaw) < MainVolume.negativeInfinityRaw else { return .failure(.alreadyMinimum) }
        return volumeMessage(from: volume, targetRaw: currentRaw + 1)
    }

    private static func stepUp(from volume: MainVolume, cap: VolumeCap) -> Result<DeviceWriteMessage, PlanRefusal> {
        guard let currentRaw = volume.raw else { return .failure(.invalidCurrent) }
        guard currentRaw > 0 else { return .failure(.alreadyMaximum) }
        let result = volumeMessage(from: volume, targetRaw: currentRaw - 1)
        if case .success(let message) = result, case .mainVolume(_, let target) = message.change, !cap.allows(target) {
            return .failure(.wouldExceedCap(target: target, cap: cap))
        }
        return result
    }

    /// raw が大きいほど小さい音（0 = 0 dB、100 = -∞）。
    private static func volumeMessage(from volume: MainVolume, targetRaw: UInt8) -> Result<DeviceWriteMessage, PlanRefusal> {
        guard let target = try? MainVolume.decode([targetRaw]) else { return .failure(.invalidCurrent) }
        return .success(DeviceWriteMessage(
            change: .mainVolume(from: volume, to: target),
            id: ParameterID.mainTrim,
            value: targetRaw
        ))
    }

    private static func setMute(
        _ target: MuteState,
        current: MuteState,
        volume: MainVolume,
        cap: VolumeCap
    ) -> Result<DeviceWriteMessage, PlanRefusal> {
        guard target != current else { return .failure(.noChange) }
        guard volume.raw != nil else { return .failure(.invalidCurrent) }
        if target == .unmuted, !cap.allows(volume) {
            return .failure(.volumeAboveCap(current: volume, cap: cap))
        }
        return .success(DeviceWriteMessage(
            change: .mute(from: current, to: target),
            id: ParameterID.muteEnable,
            value: target == .muted ? 1 : 0
        ))
    }
}
