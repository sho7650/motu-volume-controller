import Foundation
import MOTUProtocol

struct ListenOptions {
    var baseURL = URL(string: "ws://127.0.0.1:1281")!
    var serial: String?
    var duration: Duration = .seconds(120)
    var showAll = false
    /// 認証要求に応答するためのパスワードハッシュ。nil なら認証要求で終了する。
    var passwordHash: PasswordHash?
}

enum ProbeExit: Int32 {
    case finished = 0
    case connectFailed = 2
    case authRequired = 3
    case authFailed = 4
    case aborted = 5
    case unverified = 6
    case usage = 64

    init(_ failure: ProxyConnection.Failure) {
        switch failure {
        case .connectFailed: self = .connectFailed
        case .authRequired: self = .authRequired
        case .authFailed: self = .authFailed
        case .closed, .timedOut: self = .finished
        }
    }
}

/// 受信だけを行い、パラメーターの初回値と変化を表示する。機器パラメーターは送信しない。
final class ListenCommand {
    private let options: ListenOptions
    private let log = ElapsedLogger()
    private var lastValues: [String: [UInt8]] = [:]
    private var frameCount = 0
    private var meterFrameCount = 0
    private var meterBytes = 0
    private var malformedCount = 0

    init(options: ListenOptions) {
        self.options = options
    }

    func run() async -> Int32 {
        let connection = ProxyConnection(
            url: proxyURL(base: options.baseURL, serial: options.serial),
            passwordHash: options.passwordHash,
            log: log.callAsFunction
        )
        log("接続: \(connection.url.absoluteString)")
        connection.start()
        let stopper = connection.closeAfter(options.duration)
        let interrupt = installInterruptHandler(connection.closeHandler)
        defer {
            stopper.cancel()
            interrupt.cancel()
            connection.close()
        }

        let exit: ProbeExit
        do {
            while true {
                handle(try await connection.next())
            }
        } catch {
            log(error.description)
            exit = ProbeExit(error)
        }
        printSummary()
        return exit.rawValue
    }

    private func handle(_ event: ProxyConnection.Event) {
        frameCount += 1
        switch event {
        case .device(let frame) where frame.id == ParameterID.meters:
            meterFrameCount += 1
            meterBytes += frame.value.count + 4
        case .device(let frame):
            reportIfChanged(frame)
        case let .proxyStatus(status, raw):
            log("proxyStatus: \(status.map { "\($0)" } ?? "解読失敗") (raw \(FrameDescriber.hex(raw)))")
        case let .malformed(bytes, error):
            malformedCount += 1
            log("⚠️ フレーム分解失敗 \(error): \(FrameDescriber.hex(bytes))")
        case .text(let text):
            log("想定外のテキストメッセージ: \(text.prefix(80))")
        }
    }

    private func reportIfChanged(_ frame: Frame) {
        let key = "\(frame.id):\(frame.index)"
        let previous = lastValues[key]
        guard previous != frame.value else { return }
        lastValues[key] = frame.value
        guard ParameterID.watched.contains(frame.id) || options.showAll else { return }
        let marker = previous == nil ? "初回" : "変化"
        log("[\(marker)] \(FrameDescriber.describe(frame))")
    }

    private func printSummary() {
        let seconds = log.elapsedSeconds
        let usage = cpuSeconds()
        print("""
            ---- summary ----
            経過時間: \(String(format: "%.1f", seconds)) s
            受信フレーム: \(frameCount)（meters \(meterFrameCount), \(String(format: "%.1f", Double(meterFrameCount) / max(seconds, 0.001))) frames/s, \(meterBytes) bytes）
            パラメーター種別数（id:index）: \(lastValues.count)
            分解失敗: \(malformedCount)
            CPU 時間: user \(String(format: "%.2f", usage.user)) s / sys \(String(format: "%.2f", usage.system)) s
            """)
        if let volume = lastValues["\(ParameterID.mainTrim):0"] {
            print("最終 kMainTrim[0]: \((try? MainVolume.decode(volume).displayText) ?? "解読失敗")")
        }
    }
}

private func cpuSeconds() -> (user: Double, system: Double) {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
    return (seconds(usage.ru_utime), seconds(usage.ru_stime))
}

/// Ctrl-C で受信を止め、サマリーを表示させる。
private func installInterruptHandler(_ handler: @escaping @Sendable () -> Void) -> DispatchSourceSignal {
    signal(SIGINT, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
    source.setEventHandler(handler: handler)
    source.resume()
    return source
}
