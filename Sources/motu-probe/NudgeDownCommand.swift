import Foundation
import MOTUProtocol

struct NudgeDownOptions {
    var baseURL = URL(string: "ws://127.0.0.1:1281")!
    var serial: String?
    var passwordHash: PasswordHash?
    var stateTimeout: Duration = .seconds(10)
    var confirmTimeout: Duration = .seconds(60)
    var echoTimeout: Duration = .seconds(2)
    /// yes の後、送信前に kMainTrim[0] の変化がないことを確かめる時間。
    var quietWindow: Duration = .milliseconds(500)
    /// 静穏確認中にフレームが途絶えた場合の上限。
    var quietWindowLimit: Duration = .seconds(2)
    var verifyTimeout: Duration = .seconds(10)
}

/// Phase 2 Write PoC: Main Out（kMainTrim[0]）を現在値から 1 dB だけ下げる。
///
/// 1. 接続・認証し、この接続で受信した値から現在値を確定する（保存値は使わない）
/// 2. 現在値・変更予定値を表示し、`yes` の入力を待つ。待機中に値が変われば中止
/// 3. yes の後も一定時間受信を続け、音量が変化しないことを確かめてから 1 回だけ送信する（再試行しない）
///    プロトコルに compare-and-set がないため、最後の受信から送信到達までの数十 ms の競合は残る
/// 4. 同じ接続での通知と、新しい接続での再取得で結果を確認する
final class NudgeDownCommand {
    private let options: NudgeDownOptions
    private let log = ElapsedLogger()

    init(options: NudgeDownOptions) {
        self.options = options
    }

    func run() async -> Int32 {
        let connection = makeConnection()
        connection.start()
        defer { connection.close() }

        // 1. 現在の状態
        let snapshot: DeviceSnapshot
        do {
            snapshot = try await readSnapshot(connection, timeout: options.stateTimeout)
        } catch {
            log("状態取得に失敗（書き込みなし）: \(error.description)")
            let exit = ProbeExit(error)
            return (exit == .finished ? ProbeExit.aborted : exit).rawValue
        }
        guard let confirmed = snapshot.mainVolume else {
            return abort("現在値が不明")
        }
        let planned: MainVolumeDownMessage
        switch WritePreflight.check(snapshot: snapshot, confirmed: confirmed) {
        case .success(let message):
            planned = message
        case .failure(let error):
            return abort("事前チェックに失敗: \(error)")
        }
        printPlan(planned, snapshot: snapshot)

        // 2. 利用者の確認
        let latest: DeviceSnapshot
        switch await waitForConfirmation(connection, snapshot: snapshot, confirmed: confirmed) {
        case .confirmed(let current):
            latest = current
        case .rejected(let reason):
            return abort(reason)
        }

        // 3. 受信バッファーに溜まった通知を読み切り、静穏を確かめてから 1 回だけ送信
        let settled: DeviceSnapshot
        switch await waitForQuiet(connection, snapshot: latest, confirmed: confirmed) {
        case .confirmed(let current):
            settled = current
        case .rejected(let reason):
            return abort(reason)
        }
        let message: MainVolumeDownMessage
        switch WritePreflight.check(snapshot: settled, confirmed: confirmed) {
        case .success(let checked) where checked == planned:
            message = checked
        case .success:
            return abort("送信直前の計算結果が確認時の計画と一致しません")
        case .failure(let error):
            return abort("送信直前のチェックに失敗: \(error)")
        }
        do {
            try await connection.sendVolumeDown(message)
            log("送信しました: \(FrameDescriber.hex(message.bytes))（1 回のみ。再試行しない）")
        } catch {
            log("送信エラー（反映されたかは不明。再試行しない）: \(error)")
            return ProbeExit.unverified.rawValue
        }

        // 4. 結果の確認
        let echoed = await waitForEcho(connection)
        connection.close()
        let reread = await rereadMainVolume()
        return report(target: message.target, echoed: echoed, reread: reread)
    }

    // MARK: - Steps

    private func makeConnection() -> ProxyConnection {
        ProxyConnection(
            url: proxyURL(base: options.baseURL, serial: options.serial),
            passwordHash: options.passwordHash,
            log: log.callAsFunction
        )
    }

    private func readSnapshot(_ connection: ProxyConnection, timeout: Duration) async throws(ProxyConnection.Failure) -> DeviceSnapshot {
        log("接続: \(connection.url.absoluteString)")
        let watchdog = connection.closeAfter(timeout)
        defer { watchdog.cancel() }
        var snapshot = DeviceSnapshot()
        while !snapshot.isComplete {
            switch try await connection.next() {
            case .device(let frame):
                snapshot = snapshot.applying(frame)
            case .proxyStatus(.deviceAvailable(let raw), _):
                log("proxyStatus: deviceAvailable(raw: \(raw))")
            case let other:
                throw .closed("状態取得中に想定外のイベント: \(other)")
            }
        }
        return snapshot
    }

    private enum Confirmation {
        case confirmed(DeviceSnapshot)
        case rejected(String)
    }

    private func waitForConfirmation(
        _ connection: ProxyConnection,
        snapshot: DeviceSnapshot,
        confirmed: MainVolume
    ) async -> Confirmation {
        guard isatty(STDIN_FILENO) == 1 else {
            return .rejected("確認入力は端末から行う必要があります（標準入力が端末ではありません）")
        }
        tcflush(STDIN_FILENO, TCIFLUSH)
        let answer = AnswerBox()
        print("実行するには yes と入力して Enter（それ以外・\(options.confirmTimeout) 経過で中止）: ", terminator: "")
        fflush(stdout)
        Task.detached { answer.set(readLine(strippingNewline: true)) }

        let watchdog = connection.closeAfter(options.confirmTimeout)
        defer { watchdog.cancel() }
        var current = snapshot
        while true {
            if let line = answer.value {
                return line == "yes" ? .confirmed(current) : .rejected("確認入力が yes ではありませんでした")
            }
            if let rejection = await receiveAndCheck(connection, &current, confirmed: confirmed, phase: "確認待ち") {
                return rejection
            }
        }
    }

    /// yes の後、quietWindow の間受信を続け、音量の変化・異常がないことを確かめる。
    /// フレームが途絶えた場合は quietWindowLimit で接続を閉じて中止する（閉じた接続では送信できない）。
    private func waitForQuiet(
        _ connection: ProxyConnection,
        snapshot: DeviceSnapshot,
        confirmed: MainVolume
    ) async -> Confirmation {
        let clock = ContinuousClock()
        let deadline = clock.now + options.quietWindow
        let watchdog = connection.closeAfter(options.quietWindowLimit)
        defer { watchdog.cancel() }
        var current = snapshot
        var framesInWindow = 0
        while clock.now < deadline || framesInWindow == 0 {
            if let rejection = await receiveAndCheck(connection, &current, confirmed: confirmed, phase: "送信前の静穏確認") {
                return rejection
            }
            framesInWindow += 1
        }
        log("送信前の静穏確認 OK（\(options.quietWindow) 間、\(framesInWindow) フレーム受信、音量変化なし）")
        return .confirmed(current)
    }

    /// 1 イベント受信して状態に反映し、中止すべき場合は理由を返す。
    private func receiveAndCheck(
        _ connection: ProxyConnection,
        _ current: inout DeviceSnapshot,
        confirmed: MainVolume,
        phase: String
    ) async -> Confirmation? {
        do {
            switch try await connection.next() {
            case .device(let frame):
                current = current.applying(frame)
            case .proxyStatus(.deviceAvailable, _):
                // 接続直後のデータの最後に届く「デバイス利用可能」通知（Phase 1 で観測）。無害なので続行する
                break
            case let other:
                return .rejected("\(phase)の間に想定外のイベントを受信しました: \(other)")
            }
        } catch {
            return .rejected("\(phase)の間に接続が終了しました: \(error.description)")
        }
        if !current.decodeErrors.isEmpty {
            return .rejected("\(phase)の間に不正な値を受信しました: \(current.decodeErrors)")
        }
        if current.mainVolume != confirmed {
            let latest = current.mainVolume?.displayText ?? "不明"
            return .rejected("\(phase)の間に音量が変化しました（\(confirmed.displayText) → \(latest)）")
        }
        return nil
    }

    /// 同じ接続で kMainTrim[0] の通知を待つ（参考情報。判定は新しい接続での再取得で行う）。
    /// 届かなくても再送しない。
    private func waitForEcho(_ connection: ProxyConnection) async -> MainVolume? {
        let watchdog = connection.closeAfter(options.echoTimeout)
        defer { watchdog.cancel() }
        do {
            while true {
                if case .device(let frame) = try await connection.next(),
                   frame.id == ParameterID.mainTrim, frame.index == 0 {
                    let value = try? MainVolume.decode(frame.value)
                    log("通知: kMainTrim[0] = \(value?.displayText ?? "解読失敗")")
                    return value
                }
            }
        } catch {
            log("\(options.echoTimeout) 以内に kMainTrim[0] の通知はありませんでした")
            return nil
        }
    }

    /// 新しい接続で現在値を取り直す（読み取りのみ）。
    private func rereadMainVolume() async -> MainVolume? {
        log("新しい接続で現在値を再取得します")
        let connection = makeConnection()
        connection.start()
        defer { connection.close() }
        do {
            let snapshot = try await readSnapshot(connection, timeout: options.verifyTimeout)
            return snapshot.decodeErrors.isEmpty ? snapshot.mainVolume : nil
        } catch {
            log("再取得に失敗: \(error.description)")
            return nil
        }
    }

    // MARK: - Output

    private func printPlan(_ message: MainVolumeDownMessage, snapshot: DeviceSnapshot) {
        print("""
            ---- 書き込み内容 ----
            対象パラメーター: kMainTrim（id 5011）index 0 = Main Out / Monitor Group 音量
            現在値: \(message.current.displayText)
            変更後: \(message.target.displayText)（1 dB 下げる）
            Mute: \(snapshot.mute.map { "\($0)" } ?? "不明")（変更しない）
            送信バイト: \(FrameDescriber.hex(message.bytes))
            ----------------------
            """)
    }

    private func report(target: MainVolume, echoed: MainVolume?, reread: MainVolume?) -> Int32 {
        print("""
            ---- 結果 ----
            期待値: \(target.displayText)
            同じ接続での通知: \(echoed?.displayText ?? "なし")
            新しい接続での再取得: \(reread?.displayText ?? "取得失敗")
            """)
        guard reread == target else {
            print("⚠️ 再取得した値が期待値と一致しません。本体表示を確認してください（再試行はしません）")
            return ProbeExit.unverified.rawValue
        }
        print("✅ 本体の値が期待値になったことを確認しました")
        return ProbeExit.finished.rawValue
    }

    private func abort(_ reason: String) -> Int32 {
        log("中止（書き込みなし）: \(reason)")
        return ProbeExit.aborted.rawValue
    }
}

/// 別スレッドで読んだ確認入力を受け渡す。
private final class AnswerBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String??

    var value: String?? {
        lock.withLock { stored }
    }

    func set(_ line: String?) {
        lock.withLock { stored = .some(line) }
    }
}
