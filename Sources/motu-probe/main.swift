import Foundation
import MOTUProtocol
import MOTUTransport

let usage = """
    motu-probe — MOTU UltraLite-mk5 検証用プローブ（PoC）

    使い方:
      motu-probe listen [--url ws://127.0.0.1:1281] [--serial auto|none|<SERIAL>] [--duration 秒] [--all] [--auth]
          プロキシに接続し、受信したパラメーターを表示する。機器パラメーターは一切送信しない（--auth 時の認証応答 1 回のみ送信）。
          --serial auto（既定）: Core Audio UID 由来のシリアルを URL パスに使う（パスなしは 404）
          --all: 監視対象外のパラメーターも変化を表示する
          --auth: 起動時に Device Password を入力し、認証要求に 1 回だけ応答する（再試行なし）

      motu-probe nudge-down [--url ws://127.0.0.1:1281] [--serial auto|<SERIAL>]
          【書き込み】Main Out（kMainTrim[0]）を現在値から 1 dB だけ下げる。
          起動時に Device Password を入力。現在値・変更後を表示し、yes の入力で 1 回だけ送信する。
          送信後は通知と新しい接続での再取得で結果を確認する。再試行はしない。

      motu-probe session [--url ws://127.0.0.1:1281] [--serial auto|<SERIAL>] [--duration 秒] [--auth] [--mute-once]
          アプリと同じ部品（2 本の接続・制御の中核）で状態の変化を表示する。既定では機器パラメーターを送信しない
          （--auth 時の認証応答を接続ごとに 1 回のみ送信）。切断時は 1→30 秒の間隔でつなぎ直す。
          --mute-once:【書き込み】準備完了を待って、ミュートの依頼を 1 件だけ出す（再送しない）

      motu-probe hal [--watch]
          Core Audio HAL の出力チャンネル音量・Mute を読み取る（書き込みなし）
    """

struct CommonOptions {
    var baseURL = URL(string: "ws://127.0.0.1:1281")!
    var serial: String?
    var duration: Duration = .seconds(120)
    var showAll = false
    var authenticate = false
}

func parseCommonOptions(_ args: ArraySlice<String>, allowed: Set<String>) -> CommonOptions? {
    var options = CommonOptions()
    var serialMode = "auto"
    var iterator = args.makeIterator()
    while let arg = iterator.next() {
        guard allowed.contains(arg) else { return nil }
        switch arg {
        case "--url":
            // 認証情報を送る相手をローカルのプロキシに限定する
            guard let value = iterator.next(), let url = URL(string: value), url.scheme == "ws",
                  let host = url.host(), ["127.0.0.1", "localhost"].contains(host) else {
                print("--url は ws://127.0.0.1 または ws://localhost のみ指定できます")
                return nil
            }
            options.baseURL = url
        case "--serial":
            guard let value = iterator.next() else { return nil }
            serialMode = value
        case "--duration":
            guard let value = iterator.next(), let seconds = Int(value), seconds > 0 else { return nil }
            options.duration = .seconds(seconds)
        case "--all":
            options.showAll = true
        case "--auth":
            options.authenticate = true
        default:
            return nil
        }
    }
    switch serialMode {
    case "none": options.serial = nil
    case "auto": options.serial = DeviceLocator.findUltraLite()?.serial
    default: options.serial = serialMode
    }
    return options
}

func readPasswordHash() -> PasswordHash? {
    let hash = PasswordPrompt.readHash()
    if hash == nil {
        print("パスワードを読み取れませんでした（端末から実行してください）")
    }
    return hash
}

func runListen(_ args: ArraySlice<String>) async -> Int32 {
    let allowed: Set = ["--url", "--serial", "--duration", "--all", "--auth"]
    guard let common = parseCommonOptions(args, allowed: allowed) else {
        print(usage)
        return ProbeExit.usage.rawValue
    }
    var options = ListenOptions(baseURL: common.baseURL, serial: common.serial, duration: common.duration, showAll: common.showAll)
    if common.authenticate {
        guard let hash = readPasswordHash() else { return ProbeExit.usage.rawValue }
        options.passwordHash = hash
    }
    return await ListenCommand(options: options).run()
}

func runNudgeDown(_ args: ArraySlice<String>) async -> Int32 {
    guard let common = parseCommonOptions(args, allowed: ["--url", "--serial"]) else {
        print(usage)
        return ProbeExit.usage.rawValue
    }
    guard common.serial != nil else {
        print("シリアル番号を特定できません（--serial で指定してください）")
        return ProbeExit.usage.rawValue
    }
    guard let hash = readPasswordHash() else { return ProbeExit.usage.rawValue }
    let options = NudgeDownOptions(baseURL: common.baseURL, serial: common.serial, passwordHash: hash)
    return await NudgeDownCommand(options: options).run()
}

func runSession(_ args: ArraySlice<String>) async -> Int32 {
    let muteOnce = args.contains("--mute-once")
    let rest = args.filter { $0 != "--mute-once" }
    guard let common = parseCommonOptions(rest[...], allowed: ["--url", "--serial", "--duration", "--auth"]) else {
        print(usage)
        return ProbeExit.usage.rawValue
    }
    guard common.serial != nil else {
        print("シリアル番号を特定できません（--serial で指定してください）")
        return ProbeExit.usage.rawValue
    }
    var hash: PasswordHash?
    if common.authenticate {
        guard let read = readPasswordHash() else { return ProbeExit.usage.rawValue }
        hash = read
    }
    let url = proxyURL(base: common.baseURL, serial: common.serial)
    return await SessionCommand.run(url: url, passwordHash: hash, duration: common.duration, muteOnce: muteOnce)
}

// パイプ（tee など）経由でも 1 行ずつ出力し、Ctrl-C で途中のログが失われないようにする
setvbuf(stdout, nil, _IOLBF, 0)

let arguments = CommandLine.arguments.dropFirst()
let exitCode: Int32
switch arguments.first {
case "listen":
    exitCode = await runListen(arguments.dropFirst())
case "nudge-down":
    exitCode = await runNudgeDown(arguments.dropFirst())
case "session":
    exitCode = await runSession(arguments.dropFirst())
case "hal":
    exitCode = await HALCommand.run(watch: arguments.contains("--watch"))
default:
    print(usage)
    exitCode = ProbeExit.usage.rawValue
}
exit(exitCode)
