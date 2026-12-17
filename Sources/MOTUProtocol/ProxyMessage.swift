/// プロキシ（MOTUWebSocketProxy）からのメッセージ（id 0xFFFE）。
/// index フィールドがサブ ID を表す（CueMix 5 proxy.js / datastore.js による）。
public enum ProxyMessage: Equatable, Sendable {
    case authRequest(serial: String)
    case passwordEnabled(Bool)
    /// 公開鍵の中身はログに残さない。
    case publicKey(byteCount: Int)
    case other(sub: UInt16, byteCount: Int)

    enum Sub {
        static let authRequest: UInt16 = 0
        static let passwordEnableStatus: UInt16 = 2
        static let publicKeySetup: UInt16 = 6
    }

    static let serialLength = 10

    /// PublicKeySetup フレームの PEM 文字列。それ以外のフレームなら nil。
    public static func publicKeyText(_ frame: Frame) -> String? {
        guard frame.id == ParameterID.proxyMessage, frame.index == Sub.publicKeySetup else { return nil }
        return String(decoding: frame.value, as: UTF8.self)
    }

    public static func decode(_ frame: Frame) throws(ValueDecodeError) -> ProxyMessage {
        guard frame.id == ParameterID.proxyMessage else {
            throw .unexpectedID(frame.id)
        }
        switch frame.index {
        case Sub.authRequest:
            return .authRequest(serial: decodeString(Array(frame.value.prefix(serialLength))))
        case Sub.passwordEnableStatus:
            return .passwordEnabled(try singleByte(frame.value) != 0)
        case Sub.publicKeySetup:
            return .publicKey(byteCount: frame.value.count)
        default:
            return .other(sub: frame.index, byteCount: frame.value.count)
        }
    }
}

/// プロキシ状態（id 0xFFFF）。先頭値 0 はデバイス消失。
public enum ProxyStatus: Equatable, Sendable {
    case deviceGone
    case deviceAvailable(raw: UInt8)

    public static func decode(_ frame: Frame) throws(ValueDecodeError) -> ProxyStatus {
        guard frame.id == ParameterID.proxyStatus else {
            throw .unexpectedID(frame.id)
        }
        guard let first = frame.value.first else {
            throw .wrongLength(expected: 1, actual: 0)
        }
        return first == 0 ? .deviceGone : .deviceAvailable(raw: first)
    }
}
