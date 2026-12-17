/// MOTU Gen5 WebSocket プロキシから受信する 1 パラメーター分のフレーム。
///
/// 受信形式（CueMix 5 v2.0.4 datastore.js の recv/UnpackDeviceMessage による）:
/// `id(UInt16 BE) | index(UInt16 BE) | value(残り全部)`。長さフィールドはない。
public struct Frame: Equatable, Sendable {
    public let id: UInt16
    public let index: UInt16
    public let value: [UInt8]

    public init(id: UInt16, index: UInt16, value: [UInt8]) {
        self.id = id
        self.index = index
        self.value = value
    }

    static let headerLength = 4

    public static func parse(_ bytes: [UInt8]) throws(FrameParseError) -> Frame {
        guard bytes.count >= headerLength else {
            throw .tooShort(bytes.count)
        }
        return Frame(
            id: UInt16(bytes[0]) << 8 | UInt16(bytes[1]),
            index: UInt16(bytes[2]) << 8 | UInt16(bytes[3]),
            value: Array(bytes[headerLength...])
        )
    }
}

public enum FrameParseError: Error, Equatable, Sendable {
    case tooShort(Int)
}
