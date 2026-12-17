import Foundation
import MOTUControl
import MOTUProtocol
import MOTUTransport

/// アプリと同じ部品（DeviceSession と 2 本の接続）で、状態の変化を表示する。
///
/// 既定では機器のパラメーターを送らない（送るのは認証応答だけ、接続ごとに 1 回）。
/// `muteOnce` のときだけ、準備完了を待ってミュートの依頼を 1 件出す（判定はすべて中核が行う。再送しない）。
enum SessionCommand {
    static let readyTimeout: Duration = .seconds(10)

    static func run(url: URL, passwordHash: PasswordHash?, duration: Duration, muteOnce: Bool = false) async -> Int32 {
        let log = ElapsedLogger()
        let connector: ProxyLinkConnector
        do {
            connector = try ProxyLinkConnector(url: url, passwordHash: { passwordHash })
        } catch {
            log("接続先はこの Mac のプロキシ（ws://127.0.0.1 または ws://localhost）に限ります")
            return ProbeExit.usage.rawValue
        }
        log("接続: \(url.absoluteString)（2 本。\(muteOnce ? "ミュートの依頼を 1 件だけ出す" : "読み取りだけ")）")
        let session = DeviceSession(
            connector: connector,
            cap: .default,
            onStatus: { log(describe($0)) },
            onNote: { log($0.logText) }
        )
        await session.start()
        if muteOnce {
            await requestMuteOnce(session, log: log)
        }

        let finished = AsyncStream<Void>.makeStream()
        signal(SIGINT, SIG_IGN)
        let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        interrupt.setEventHandler { finished.continuation.finish() }
        interrupt.resume()
        let timer = Task {
            try? await Task.sleep(for: duration)
            finished.continuation.finish()
        }
        for await _ in finished.stream {}
        timer.cancel()
        interrupt.cancel()

        await session.stop()
        log("終了")
        return ProbeExit.finished.rawValue
    }

    /// 準備完了を待ち、ミュートの依頼を 1 件だけ出す。待っても準備完了にならなければ出さない。
    private static func requestMuteOnce(_ session: DeviceSession, log: ElapsedLogger) async {
        let deadline = ContinuousClock.now + readyTimeout
        while await session.status.readiness != .ready {
            guard ContinuousClock.now < deadline else {
                log("【書き込み】準備完了にならなかったため、ミュートの依頼は出していません")
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        log("【書き込み】ミュートの依頼を 1 件出します")
        let outcome = await session.request(.mute)
        log("【書き込み】結果: \(outcome)")
    }

    private static func describe(_ status: ControllerStatus) -> String {
        let volume = status.volume?.displayText ?? "不明"
        let mute = status.mute.map { $0 == .muted ? "ミュート" : "ミュートなし" } ?? "不明"
        let cap = status.exceedsCap ? "（上限 \(status.cap.decibels) dB を超えている）" : ""
        return "状態: \(describe(status.readiness)) / 音量 \(volume)\(cap) / \(mute)"
    }

    private static func describe(_ readiness: Readiness) -> String {
        switch readiness {
        case .ready: "準備完了"
        case .notReady(let problem): "準備中（\(describe(problem))）"
        }
    }

    private static func describe(_ problem: ReadinessProblem) -> String {
        switch problem {
        case .asleep: "スリープ中"
        case .needsPassword: "パスワードが必要"
        case .connecting(let link): "\(link.rawValue) を接続中"
        case .stale(let link): "\(link.rawValue) の受信が途絶えた"
        case .syncing: "初期値を受信中"
        case .invalidResponse: "解読できない値を受信"
        case .incompatible(let detail): "対応外: \(detail)"
        }
    }

}
