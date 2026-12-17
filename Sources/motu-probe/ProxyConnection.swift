import Foundation
import MOTUProtocol

/// MOTUWebSocketProxy への 1 本の接続。受信フレームの分解と Device Password 認証を担当する。
///
/// 認証応答は 1 接続につき 1 回だけ送る。再度の認証要求はパスワード不一致とみなし、再試行しない。
final class ProxyConnection {
    enum Event {
        case device(Frame)
        case proxyStatus(ProxyStatus?, raw: [UInt8])
        case malformed([UInt8], FrameParseError)
        case text(String)
    }

    enum Failure: Error, CustomStringConvertible {
        case connectFailed(status: Int?, message: String)
        case timedOut
        case authRequired(publicKeyUsable: Bool)
        case authFailed(String)
        case closed(String)

        var description: String {
            switch self {
            case let .connectFailed(status, message):
                "接続失敗: \(message) HTTP status: \(status.map(String.init) ?? "n/a")"
            case let .authRequired(usable):
                "認証要求を受信（パスワード未指定のため応答せず）。公開鍵の取り込み: \(usable ? "OK" : "NG")"
            case let .authFailed(reason):
                "認証失敗: \(reason)"
            case .timedOut:
                "タイムアウトにより接続を閉じました"
            case let .closed(message):
                "受信終了: \(message)"
            }
        }
    }

    let url: URL
    private let socket: ProxySocket
    private let watchdogFired = WatchdogFlag()
    private let passwordHash: PasswordHash?
    private let log: (String) -> Void
    private var publicKeyPEM: String?
    private var authResponsesSent = 0
    private(set) var receivedAny = false
    private(set) var receivingDeviceData = false

    init(url: URL, passwordHash: PasswordHash?, log: @escaping (String) -> Void) {
        self.url = url
        self.socket = ProxySocket(url: url)
        self.passwordHash = passwordHash
        self.log = log
    }

    func start() {
        socket.start()
    }

    func close() {
        socket.close()
    }

    /// 別スレッド（シグナルハンドラーなど）から接続を閉じるためのクロージャ。
    var closeHandler: @Sendable () -> Void {
        let socket = self.socket
        return { socket.close() }
    }

    /// 指定時間後に接続を閉じる見張り。閉じると待機中の `next()` は `.timedOut` で終わる。
    /// 閉じた接続では送信できないため、見張りが発火すると以後の書き込みは行われない。
    func closeAfter(_ duration: Duration) -> Task<Void, Never> {
        let socket = self.socket
        let flag = watchdogFired
        return Task {
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            flag.set()
            socket.close()
        }
    }

    /// 1 dB 下げるメッセージを 1 回送る。
    func sendVolumeDown(_ message: MainVolumeDownMessage) async throws {
        try await socket.sendVolumeDown(message)
    }

    /// 次のイベントを返す。プロキシメッセージ（認証）は内部で処理して読み進める。
    func next() async throws(Failure) -> Event {
        while true {
            let message: URLSessionWebSocketTask.Message
            do {
                message = try await socket.receive()
            } catch {
                if watchdogFired.isSet {
                    throw .timedOut
                }
                if !receivedAny {
                    throw .connectFailed(status: socket.httpStatus, message: error.localizedDescription)
                }
                throw .closed(error.localizedDescription)
            }
            receivedAny = true

            let bytes: [UInt8]
            switch message {
            case .data(let data):
                bytes = [UInt8](data)
            case .string(let text):
                return .text(text)
            @unknown default:
                continue
            }

            let frame: Frame
            do {
                frame = try Frame.parse(bytes)
            } catch {
                return .malformed(bytes, error)
            }

            switch frame.id {
            case ParameterID.proxyMessage:
                try await handleProxyMessage(frame)
            case ParameterID.proxyStatus:
                return .proxyStatus(try? ProxyStatus.decode(frame), raw: frame.value)
            default:
                if !receivingDeviceData {
                    receivingDeviceData = true
                    log("機器データの受信を開始（認証済みまたは認証不要）")
                }
                return .device(frame)
            }
        }
    }

    private func handleProxyMessage(_ frame: Frame) async throws(Failure) {
        if let pem = ProxyMessage.publicKeyText(frame) {
            publicKeyPEM = pem
        }
        let message: ProxyMessage
        do {
            message = try ProxyMessage.decode(frame)
        } catch {
            log("proxyMessage 解読失敗: \(error)")
            return
        }
        log("proxyMessage: \(message)")
        if case .authRequest = message {
            try await respondToAuth()
        }
    }

    private func respondToAuth() async throws(Failure) {
        guard let hash = passwordHash else {
            throw .authRequired(publicKeyUsable: (try? makeEncryptor()) != nil)
        }
        guard authResponsesSent == 0 else {
            throw .authFailed("再度の認証要求。パスワードが一致しない可能性があるため再試行しない")
        }
        do {
            let ciphertext = try makeEncryptor().encrypt(hash)
            authResponsesSent += 1
            try await socket.respond(AuthResponseMessage(ciphertext: ciphertext))
            log("認証応答を送信しました（この接続で 1 回のみ）")
        } catch {
            throw .authFailed("認証応答の作成・送信に失敗: \(error)")
        }
    }

    private func makeEncryptor() throws -> AuthEncryptor {
        guard let pem = publicKeyPEM else {
            throw AuthError.invalidPEM
        }
        return try AuthEncryptor(pkcs1PublicKey: RSAPublicKeyPEM.pkcs1(fromPEM: pem))
    }
}

/// 見張りが接続を閉じたかどうか。
final class WatchdogFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false

    var isSet: Bool { lock.withLock { fired } }

    func set() { lock.withLock { fired = true } }
}

/// 経過時間付きでログを出す。
final class ElapsedLogger: Sendable {
    private let start = ContinuousClock.now

    var elapsedSeconds: Double {
        let parts = (ContinuousClock.now - start).components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }

    func callAsFunction(_ message: String) {
        print(String(format: "[%8.3f] ", elapsedSeconds) + message)
    }
}

/// シリアル番号付きの接続先（プロキシはパスなしで 404 を返す）。
func proxyURL(base: URL, serial: String?) -> URL {
    guard let serial else { return base }
    return base.appendingPathComponent(serial)
}
