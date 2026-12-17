public enum ValueDecodeError: Error, Equatable, Sendable {
    case wrongLength(expected: Int, actual: Int)
    case outOfRange(Int)
    case unexpectedID(UInt16)
}

/// Main Out 音量。raw 0...99 は -raw dB、raw 100 は -∞。
public enum MainVolume: Equatable, Sendable {
    case decibels(Int)
    case negativeInfinity

    static let negativeInfinityRaw = 100

    public static func decode(_ value: [UInt8]) throws(ValueDecodeError) -> MainVolume {
        let raw = try singleByte(value)
        switch raw {
        case 0..<negativeInfinityRaw: return .decibels(-raw)
        case negativeInfinityRaw: return .negativeInfinity
        default: throw .outOfRange(raw)
        }
    }

    public var displayText: String {
        switch self {
        case .decibels(let db): "\(db) dB"
        case .negativeInfinity: "-∞ dB"
        }
    }
}

/// Main Out Mute。1 = muted は CueMix のトグル表示からの推測（実機検証対象）。
public enum MuteState: Equatable, Sendable {
    case unmuted
    case muted

    public static func decode(_ value: [UInt8]) throws(ValueDecodeError) -> MuteState {
        switch try singleByte(value) {
        case 0: return .unmuted
        case 1: return .muted
        case let other: throw .outOfRange(other)
        }
    }
}

/// Monitor Group のビットマスク。ビット番号は本体のローカル出力インデックス（Main 1 = 6, Main 2 = 7）。
public struct MonitorGroup: Equatable, Sendable {
    public let mask: UInt16

    public var bits: [Int] {
        (0..<16).filter { mask & (1 << $0) != 0 }
    }

    public static func decode(_ value: [UInt8]) throws(ValueDecodeError) -> MonitorGroup {
        MonitorGroup(mask: try decodeUInt16(value))
    }
}

public func decodeUInt16(_ value: [UInt8]) throws(ValueDecodeError) -> UInt16 {
    guard value.count == 2 else {
        throw .wrongLength(expected: 2, actual: value.count)
    }
    return UInt16(value[0]) << 8 | UInt16(value[1])
}

/// NUL 終端（または末尾まで）の UTF-8 文字列。
public func decodeString(_ value: [UInt8]) -> String {
    let content = value.prefix { $0 != 0 }
    return String(decoding: content, as: UTF8.self)
}

func singleByte(_ value: [UInt8]) throws(ValueDecodeError) -> Int {
    guard value.count == 1 else {
        throw .wrongLength(expected: 1, actual: value.count)
    }
    return Int(value[0])
}
