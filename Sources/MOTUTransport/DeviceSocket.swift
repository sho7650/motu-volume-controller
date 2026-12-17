import Foundation
import MOTUProtocol

/// アプリ側で WebSocket を唯一保持する型。MOTUTransport から本体へ送れるのはこのファイルだけ。
///
/// `task` は private なので、他のファイルからは送信できない（コンパイラーで強制）。
/// 送れるのは型で限定した 2 種類だけ:
/// - AuthResponseMessage: Device Password の認証応答（機器のパラメーターは変えない）
/// - DeviceWriteMessage: 音量・ミュートの 1 段階の変更（MOTUProtocol の WritePlanner だけが作れる。上限・ミュートの規則を通ったもの）
final class DeviceSocket: Sendable {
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

    func respond(_ message: AuthResponseMessage) async throws {
        try await task.send(.data(Data(message.bytes)))
    }

    func transmit(_ message: DeviceWriteMessage) async throws {
        try await task.send(.data(Data(message.bytes)))
    }
}
