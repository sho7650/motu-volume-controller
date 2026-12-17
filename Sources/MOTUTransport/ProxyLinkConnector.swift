import Foundation
import MOTUControl
import MOTUProtocol

/// MOTUWebSocketProxy（127.0.0.1 だけ）への接続を開く。受信の解読は LinkDecoder、判断は中核が行う。
public struct ProxyLinkConnector: LinkConnector {
    public enum URLError: Error, Equatable {
        /// 認証情報を送る相手を、この Mac のプロキシに限る。
        case notLocalProxy
    }

    private let url: URL
    private let passwordHash: @Sendable () -> PasswordHash?

    /// - Parameter passwordHash: 接続を開くたびに読む。Keychain などから取り出す。ログに出さない。
    public init(url: URL, passwordHash: @escaping @Sendable () -> PasswordHash?) throws(URLError) {
        guard url.scheme == "ws", let host = url.host(), ["127.0.0.1", "localhost"].contains(host) else {
            throw .notLocalProxy
        }
        self.url = url
        self.passwordHash = passwordHash
    }

    public func open(_ link: Link) -> LinkConnection {
        let deviceSocket = DeviceSocket(url: url)
        let hash = passwordHash()
        let (events, continuation) = AsyncStream.makeStream(of: LinkEvent.self)
        let reader = Task {
            await Self.run(deviceSocket, hash: hash, yield: { continuation.yield($0) })
            continuation.yield(.disconnected)
            continuation.finish()
        }
        continuation.onTermination = { _ in
            reader.cancel()
            deviceSocket.close()
        }
        return LinkConnection(
            events: events,
            transmit: { message in
                Task {
                    // 送れなかったら閉じる。受信が終わって .disconnected になり、中核が状態を読み直す。再送しない
                    do {
                        try await deviceSocket.transmit(message)
                    } catch {
                        deviceSocket.close()
                    }
                }
            },
            close: {
                deviceSocket.close()
                reader.cancel()
            }
        )
    }

    /// 受信を続け、出来事を渡す。接続が終わるか、認証に失敗すると戻る。
    private static func run(_ deviceSocket: DeviceSocket, hash: PasswordHash?, yield: (LinkEvent) -> Void) async {
        var decoder = LinkDecoder(hasPassword: hash != nil)
        deviceSocket.start()
        while !Task.isCancelled {
            let message: URLSessionWebSocketTask.Message
            do {
                message = try await deviceSocket.receive()
            } catch {
                return  // 切断・閉じた
            }
            // 文字列のメッセージは使わない
            guard case .data(let data) = message else { continue }
            for output in decoder.receive([UInt8](data)) {
                switch output {
                case .event(let event):
                    yield(event)
                    if event == .authFailed {
                        deviceSocket.close()
                        return
                    }
                case .authenticate(let pem):
                    guard let hash, await respond(deviceSocket, pem: pem, hash: hash) else {
                        deviceSocket.close()
                        return
                    }
                }
            }
        }
    }

    private static func respond(_ deviceSocket: DeviceSocket, pem: String, hash: PasswordHash) async -> Bool {
        do {
            let encryptor = try AuthEncryptor(pkcs1PublicKey: RSAPublicKeyPEM.pkcs1(fromPEM: pem))
            try await deviceSocket.respond(AuthResponseMessage(ciphertext: encryptor.encrypt(hash)))
            return true
        } catch {
            return false
        }
    }
}
