import Foundation
import MOTUProtocol

/// WebSocket を唯一保持する型。PoC で WebSocket へ送信できるのはこのファイルだけ。
///
/// `task` は private なので、他のファイルからは送信できない（コンパイラーで強制）。
/// 送れるのは型で限定した 2 種類だけ:
/// - AuthResponseMessage: Device Password 認証応答（機器パラメーターは変更しない）
/// - MainVolumeDownMessage: Main Out を現在値から 1 dB 下げる（MOTUProtocol の WritePreflight だけが作れる）
final class ProxySocket: Sendable {
    private let task: URLSessionWebSocketTask

    init(url: URL) {
        task = URLSession.shared.webSocketTask(with: url)
        task.maximumMessageSize = 1 << 20
    }

    func start() {
        task.resume()
    }

    func close() {
        task.cancel(with: .normalClosure, reason: nil)
    }

    func receive() async throws -> URLSessionWebSocketTask.Message {
        try await task.receive()
    }

    var httpStatus: Int? {
        (task.response as? HTTPURLResponse)?.statusCode
    }

    func respond(_ message: AuthResponseMessage) async throws {
        try await task.send(.data(Data(message.bytes)))
    }

    func sendVolumeDown(_ message: MainVolumeDownMessage) async throws {
        try await task.send(.data(Data(message.bytes)))
    }
}
