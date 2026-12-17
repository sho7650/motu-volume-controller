import MOTUProtocol

/// 1 本の接続の受信データを、中核へ渡す出来事と、認証応答の依頼に分ける。入出力は持たない。
///
/// - 最初の機器データで `connected` を出す（認証が済んだか、認証が要らない）
/// - 認証要求への応答は 1 接続につき 1 回だけ。2 回目の要求はパスワードの不一致とみなし `authFailed`
/// - `authFailed` のあとは何も渡さない（接続は閉じられる）
public struct LinkDecoder: Sendable {
    public enum Output: Equatable, Sendable {
        case event(LinkEvent)
        /// この公開鍵でパスワードのハッシュを暗号化し、認証応答を 1 回送る。
        case authenticate(publicKeyPEM: String)
    }

    private let hasPassword: Bool
    private var publicKeyPEM: String?
    private var answeredAuth = false
    private var connected = false
    private var failed = false

    public init(hasPassword: Bool) {
        self.hasPassword = hasPassword
    }

    public mutating func receive(_ bytes: [UInt8]) -> [Output] {
        // 短すぎるデータはどのパラメーターか分からない。値として使わない。
        guard !failed, let frame = try? Frame.parse(bytes) else { return [] }
        switch frame.id {
        case ParameterID.proxyMessage:
            return proxyMessage(frame)
        case ParameterID.proxyStatus:
            return (try? ProxyStatus.decode(frame)) == .deviceGone ? [.event(.deviceGone)] : []
        default:
            if connected { return [.event(.frame(frame))] }
            connected = true
            return [.event(.connected), .event(.frame(frame))]
        }
    }

    private mutating func proxyMessage(_ frame: Frame) -> [Output] {
        if let pem = ProxyMessage.publicKeyText(frame) {
            publicKeyPEM = pem
            return []
        }
        guard case .authRequest = try? ProxyMessage.decode(frame) else { return [] }
        guard hasPassword, !answeredAuth, let pem = publicKeyPEM else {
            failed = true
            return [.event(.authFailed)]
        }
        answeredAuth = true
        return [.authenticate(publicKeyPEM: pem)]
    }
}
