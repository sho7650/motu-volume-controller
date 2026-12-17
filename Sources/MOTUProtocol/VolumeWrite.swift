public enum VolumeWriteError: Error, Equatable, Sendable {
    case alreadyMinimum
    case invalidCurrent(Int)
}

extension MainVolume {
    /// 送信・受信で使う raw 値（0 = 0 dB、N = -N dB、100 = -∞）。
    /// 範囲外（0 dB より大きい・-99 dB より小さい）の値は nil。大音量側へ丸めない。
    public var raw: UInt8? {
        switch self {
        case .decibels(let db) where (-99...0).contains(db): UInt8(-db)
        case .decibels: nil
        case .negativeInfinity: UInt8(Self.negativeInfinityRaw)
        }
    }
}

/// Main Out（kMainTrim[0]）を現在値から 1 dB だけ下げる送信メッセージ。
///
/// 安全設計: 目標値は「受信した現在値の raw + 1」以外に作れない。
/// raw が大きいほど音量が小さいため、このメッセージで音量が上がることはない。
/// イニシャライザーはモジュール内部に限定し、WritePreflight（受信した状態の検証後）だけが作る。
public struct MainVolumeDownMessage: Equatable, Sendable {
    public let current: MainVolume
    public let target: MainVolume
    public let bytes: [UInt8]

    static let valueLength: UInt16 = 1

    init(current: MainVolume) throws(VolumeWriteError) {
        guard case .decibels(let db) = current else {
            throw .alreadyMinimum
        }
        guard let currentRaw = current.raw else {
            throw .invalidCurrent(db)
        }
        let targetRaw = currentRaw + 1
        guard let target = try? MainVolume.decode([targetRaw]) else {
            throw .invalidCurrent(db)
        }
        self.current = current
        self.target = target
        let id = ParameterID.mainTrim
        let index: UInt16 = 0
        bytes = [
            UInt8(id >> 8), UInt8(id & 0xFF),
            UInt8(index >> 8), UInt8(index & 0xFF),
            UInt8(Self.valueLength >> 8), UInt8(Self.valueLength & 0xFF),
            targetRaw,
        ]
    }
}
